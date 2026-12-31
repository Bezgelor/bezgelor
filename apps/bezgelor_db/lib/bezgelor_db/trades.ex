defmodule BezgelorDb.Trades do
  @moduledoc """
  The atomic exchange of a player-to-player trade.

  `execute/3` moves the items and the credits both players offered in **one
  database transaction**: either everything moves or nothing does. The trade
  window itself (offers, locks, accepts) lives in memory in
  `BezgelorWorld.Trade`; this module is only the commit, and it trusts nothing
  the window said:

    * the offered items are locked (`FOR UPDATE`, in id order, with both
      characters' currency rows in character id order, so two trades touching
      the same rows can't deadlock) and **re-verified**: each must still exist,
      belong to the character that offered it, and sit in the main bags (not
      equipped, banked or already traded away);
    * the caller's `:validate_item` rule runs on every locked item (soulbound
      and quest items are refused by `BezgelorWorld.Trade.Rules`);
    * each credit amount is taken with a guarded `UPDATE ... WHERE gold >= amount`
      in the same transaction, so a player who spent the money since offering
      it can't be overdrawn;
    * each player must have room for what they receive. The slots their own
      outgoing items free count, so a swap works with full bags; otherwise the
      whole trade is refused (`{:error, {:inventory_full, character_id}}`).

  Items change owner in place (`character_id`, `slot` of the same row): the
  item keeps its id, which is the guid the clients know it by, and its
  durability, enchantment and other state. Received items go to the first free
  slots and are never merged into stacks (as mail attachments aren't).

  Nothing is created or destroyed: the set of item rows and the sum of both
  players' credits are the same before and after (the property test in
  `BezgelorWorld.TradeConservationTest`).
  """

  import Ecto.Query

  alias BezgelorDb.{Inventory, Repo}
  alias BezgelorDb.Schema.{CharacterCurrency, InventoryItem}

  @typedoc "One player's offer: the inventory item ids (guids) and the credits."
  @type side :: %{
          required(:character_id) => integer(),
          optional(:item_ids) => [integer()],
          optional(:credits) => non_neg_integer()
        }

  @type reason ::
          :same_character
          | :nothing_to_trade
          | :duplicate_item
          | :conflict
          | :timeout
          | {:item_missing, integer(), integer()}
          | {:item_refused, integer(), integer(), term()}
          | {:inventory_full, integer()}
          | {:insufficient_funds, integer()}

  @type summary :: %{
          character_id: integer(),
          gave: [InventoryItem.t()],
          received: [InventoryItem.t()],
          credits_out: non_neg_integer(),
          credits_in: non_neg_integer(),
          balance: integer()
        }

  @doc """
  Exchange the two offers atomically. Options:

    * `:validate_item` - `fn %InventoryItem{} -> :ok | {:error, reason} end`,
      run on every offered item after it is locked.

  Returns `{:ok, %{a: summary, b: summary}}`, where `received` holds the items
  at their new slots, or `{:error, reason}` with the database untouched.
  """
  @spec execute(side(), side(), keyword()) :: {:ok, %{a: summary(), b: summary()}} | {:error, reason()}
  def execute(a, b, opts \\ []) do
    a = normalise(a)
    b = normalise(b)

    cond do
      a.character_id == b.character_id -> {:error, :same_character}
      nothing?(a) and nothing?(b) -> {:error, :nothing_to_trade}
      duplicates?(a, b) -> {:error, :duplicate_item}
      true -> transact(a, b, Keyword.get(opts, :validate_item, fn _ -> :ok end))
    end
  end

  defp normalise(side) do
    %{
      character_id: side.character_id,
      item_ids: Map.get(side, :item_ids, []),
      credits: Map.get(side, :credits, 0)
    }
  end

  defp nothing?(%{item_ids: ids, credits: credits}), do: ids == [] and credits == 0

  defp duplicates?(a, b) do
    all = a.item_ids ++ b.item_ids
    length(all) != length(Enum.uniq(all))
  end

  defp transact(a, b, validate) do
    # Both characters' queued loot and credits are written first: the trade
    # locks and re-reads their rows (BezgelorDb.WriteBehind).
    result =
      try do
        BezgelorDb.WriteBehind.transaction([a.character_id, b.character_id], fn -> run(a, b, validate) end)
      rescue
        # A concurrent write took a slot we picked (loot arriving mid-trade).
        e in [Ecto.ConstraintError, Postgrex.Error] ->
          if conflict?(e), do: {:error, :conflict}, else: reraise(e, __STACKTRACE__)
      end

    # The items changed owner and slot behind the session caches (BezgelorDb.WriteBehind). While queued writes
    # wait, the cache is what the player was told and the rows are older: it stays.
    if result != {:error, :timeout}, do: Inventory.items_changed([a.character_id, b.character_id])

    result
  end

  defp conflict?(%Ecto.ConstraintError{}), do: true
  defp conflict?(%Postgrex.Error{postgres: %{code: code}}), do: code in [:unique_violation, :deadlock_detected, :serialization_failure]
  defp conflict?(_), do: false

  defp run(a, b, validate) do
    lock_currencies([a.character_id, b.character_id])
    items = lock_items(a.item_ids ++ b.item_ids)

    a_items = fetch_items!(a, items, validate)
    b_items = fetch_items!(b, items, validate)

    placements_a = placements!(a.character_id, a_items, b_items)
    placements_b = placements!(b.character_id, b_items, a_items)

    park!(a_items ++ b_items)
    land!(a_items, b.character_id, placements_b)
    land!(b_items, a.character_id, placements_a)

    transfer_credits!(a, b)

    %{
      a: summary(a, a_items, b_items, b, items),
      b: summary(b, b_items, a_items, a, items)
    }
  end

  # -- locking -----------------------------------------------------------------------

  defp lock_currencies(character_ids) do
    for id <- Enum.sort(character_ids), do: Inventory.get_or_create_currency(id)

    CharacterCurrency
    |> where([c], c.character_id in ^character_ids)
    |> order_by([c], c.character_id)
    |> lock("FOR UPDATE")
    |> Repo.all()
  end

  defp lock_items([]), do: %{}

  defp lock_items(ids) do
    InventoryItem
    |> where([i], i.id in ^ids)
    |> order_by([i], i.id)
    |> lock("FOR UPDATE")
    |> Repo.all()
    |> Map.new(&{&1.id, &1})
  end

  # -- verification ------------------------------------------------------------------

  defp fetch_items!(%{character_id: cid, item_ids: ids}, locked, validate) do
    Enum.map(ids, fn id ->
      case Map.get(locked, id) do
        %InventoryItem{character_id: ^cid, container_type: :bag} = item ->
          case validate.(item) do
            :ok -> item
            {:error, why} -> Repo.rollback({:item_refused, cid, id, why})
          end

        _ ->
          Repo.rollback({:item_missing, cid, id})
      end
    end)
  end

  # The free bag slots `character_id` receives into: the slots not taken by
  # items that stay, in order. `outgoing` are the character's items leaving.
  defp placements!(character_id, outgoing, incoming) do
    if incoming == [] do
      []
    else
      leaving = MapSet.new(outgoing, & &1.id)

      occupied =
        InventoryItem
        |> where([i], i.character_id == ^character_id and i.container_type == :bag)
        |> select([i], {i.id, i.slot})
        |> Repo.all()
        |> Enum.reject(fn {id, _} -> MapSet.member?(leaving, id) end)
        |> MapSet.new(fn {_, slot} -> slot end)

      free =
        0..(Inventory.capacity(character_id, :bag) - 1)//1
        |> Stream.reject(&MapSet.member?(occupied, &1))
        |> Enum.take(length(incoming))

      if length(free) < length(incoming),
        do: Repo.rollback({:inventory_full, character_id}),
        else: free
    end
  end
  # -- moving ------------------------------------------------------------------------

  # Every moving item (both sides) is parked at its own negative slot first, so
  # the unique location index never sees a transient duplicate, then each lands
  # on the slot chosen for it in its new owner's bags.
  defp park!([]), do: :ok

  defp park!(items) do
    ids = Enum.map(items, & &1.id)

    {n, _} =
      InventoryItem
      |> where([i], i.id in ^ids)
      |> update([i], set: [slot: fragment("-?", i.id), bag_index: 0])
      |> Repo.update_all([])

    if n != length(ids), do: Repo.rollback(:conflict), else: :ok
  end

  # `items` go to `to_character_id`, one per slot of `slots` (in order).
  defp land!(items, to_character_id, slots) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    for {item, slot} <- Enum.zip(items, slots) do
      {1, _} =
        InventoryItem
        |> where([i], i.id == ^item.id)
        |> Repo.update_all(
          set: [character_id: to_character_id, container_type: :bag, bag_index: 0, slot: slot, updated_at: now]
        )
    end

    :ok
  end


  # -- credits -----------------------------------------------------------------------

  defp transfer_credits!(a, b) do
    take!(a.character_id, a.credits, b.credits)
    take!(b.character_id, b.credits, a.credits)
  end

  # `out` leaves the character, `in` arrives; the change is one guarded update.
  defp take!(_character_id, 0, 0), do: :ok

  defp take!(character_id, out, incoming) do
    {n, _} =
      CharacterCurrency
      |> where([c], c.character_id == ^character_id and c.gold >= ^out)
      |> Repo.update_all(inc: [gold: incoming - out])

    if n != 1, do: Repo.rollback({:insufficient_funds, character_id}), else: :ok
  end

  # -- result ------------------------------------------------------------------------

  defp summary(side, gave, received_before, other, _locked) do
    received_ids = Enum.map(received_before, & &1.id)

    received =
      if received_ids == [],
        do: [],
        else: InventoryItem |> where([i], i.id in ^received_ids) |> order_by([i], i.slot) |> Repo.all()

    balance = Repo.one(from c in CharacterCurrency, where: c.character_id == ^side.character_id, select: c.gold)

    %{
      character_id: side.character_id,
      gave: gave,
      received: received,
      credits_out: side.credits,
      credits_in: other.credits,
      balance: balance
    }
  end
end
