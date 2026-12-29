defmodule BezgelorWorld.SupplySatchel do
  @moduledoc """
  The supply satchel: crafting materials kept outside the bags, one slot per
  TradeskillMaterial (512 slots in ServerPlayerCreate's `TradeskillMaterials`).
  Ported from NexusForever `SupplySatchelManager`: a material goes in when its
  item is the row's `item2IdStatRevolution`; each slot holds up to the
  account's TradeskillMatStackLimit (RewardProperty 25: 250 for every
  account, RewardPropertyPremiumModifier 85); ServerSupplySatchelUpdate
  tells the client a slot's new count.

  Unlike NexusForever, which keeps the satchel in memory and saves it
  periodically, the database is the source of truth: the pure functions work
  on a `%{material_id => amount}` map, `save/4` writes what was added to or
  taken from each slot.
  Harvested and looted materials go to the satchel first when it has room
  (retail: gathering fills the satchel), crafting takes from it first.
  """

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorDb.WriteBehind
  alias BezgelorProtocol.Packets.World.Tradeskills.ServerSupplySatchelUpdate
  alias BezgelorWorld.Account.Rewards

  @stack_limit_property 25
  @default_limit 250
  @slots 512

  @type t :: %{non_neg_integer() => non_neg_integer()}

  @doc "The most a slot holds: RewardProperty TradeskillMatStackLimit for the free tier (250)."
  @spec limit() :: pos_integer()
  def limit do
    Rewards.value(0, %{account: %{}, character: %{}}, @stack_limit_property, @default_limit) |> trunc() |> max(1)
  rescue
    _ -> @default_limit
  end

  @doc """
  A character's satchel: from the database, or, while a write-behind save is
  queued (`save/4` with `write_behind: true`), as that save left it. Inside a
  transaction (flush first, `BezgelorDb.WriteBehind.transaction/3`) always from
  the database: only what is stored can be taken.
  """
  @spec load(integer()) :: t()
  def load(character_id) do
    with false <- BezgelorDb.Repo.in_transaction?(),
         {:ok, satchel} <- WriteBehind.overlay(character_id, :satchel) do
      satchel
    else
      true -> Db.stored_satchel(character_id)
      :error -> Db.satchel(character_id)
    end
  end

  @doc """
  The satchel as its rows are, for a transaction that drained the character's writer (`:satchel`) before it locked the
  character. It does not wait for the writer again: what was queued since then may need that lock.
  """
  @spec stored(integer()) :: t()
  def stored(character_id), do: Db.stored_satchel(character_id)

  @doc "The 512 slot counts ServerPlayerCreate carries (index = material id)."
  @spec slots(t()) :: [non_neg_integer()]
  def slots(satchel), do: for(i <- 0..(@slots - 1), do: Map.get(satchel, i, 0))

  @doc "The satchel material id of an item, or nil."
  @spec material_id(non_neg_integer()) :: non_neg_integer() | nil
  def material_id(item_id) do
    case Data.material_for_item(item_id) do
      %{id: id} -> id
      nil -> nil
    end
  end

  @doc "How many of an item the satchel holds."
  @spec count(t(), non_neg_integer()) :: non_neg_integer()
  def count(satchel, item_id) do
    case material_id(item_id) do
      nil -> 0
      id -> Map.get(satchel, id, 0)
    end
  end

  @doc """
  Add `count` of an item: `{satchel, added, remainder}`. Items that are no
  satchel material are all remainder.
  """
  @spec add(t(), non_neg_integer(), non_neg_integer(), pos_integer()) :: {t(), non_neg_integer(), non_neg_integer()}
  def add(satchel, item_id, count, limit \\ limit()) do
    case material_id(item_id) do
      nil ->
        {satchel, 0, count}

      id ->
        have = Map.get(satchel, id, 0)
        added = min(count, max(limit - have, 0))
        {if(added > 0, do: Map.put(satchel, id, have + added), else: satchel), added, count - added}
    end
  end

  @doc "Take `count` from a material slot: `{:ok, satchel}` or `{:error, :not_enough}`."
  @spec take(t(), non_neg_integer(), non_neg_integer()) :: {:ok, t()} | {:error, :not_enough}
  def take(satchel, material_id, count) do
    have = Map.get(satchel, material_id, 0)
    if count <= have, do: {:ok, Map.put(satchel, material_id, have - count)}, else: {:error, :not_enough}
  end

  @doc "The slots whose count differs between two satchels: `%{material_id => new_amount}`."
  @spec changes(t(), t()) :: t()
  def changes(before, now) do
    (Map.keys(before) ++ Map.keys(now))
    |> Enum.uniq()
    |> Enum.reduce(%{}, fn id, acc ->
      new = Map.get(now, id, 0)
      if Map.get(before, id, 0) == new, do: acc, else: Map.put(acc, id, new)
    end)
  end

  @doc """
  Write what changed in each slot and return the ServerSupplySatchelUpdate packets.
  With `write_behind: true` (loot), outside a transaction, the packets come
  back at once and the write is queued (`BezgelorDb.WriteBehind`, tag
  `:satchel`); `load/1` returns `now` until it is written.

  The difference is written, not `now`: loot and a craft that both planned from `before` both
  count. The packets carry the stored amounts; when a queued write ends at another amount than
  the client was told, the writer sends the stored one.

  Two that each fill a slot to its limit from the same `before` leave it above the limit. The
  surplus stays in the slot: all of it can be taken, and nothing more goes in until there is room
  (`add/4`). Each side adds at most the limit, so the amount stays far below the 16 bits it has on
  the wire.
  """
  @spec save(integer(), t(), t(), keyword()) :: [struct()]
  def save(character_id, before, now, opts \\ []) do
    changed = changes(before, now)

    write = fn ->
      Db.change_satchel(
        character_id,
        Map.new(changed, fn {id, n} -> {id, n - Map.get(before, id, 0)} end)
      )
    end

    cond do
      changed == %{} ->
        []

      Keyword.get(opts, :write_behind, false) and WriteBehind.enabled?() and not BezgelorDb.Repo.in_transaction?() ->
        token = WriteBehind.put_overlay(character_id, :satchel, now)

        WriteBehind.enqueue(
          character_id,
          :satchel,
          fn ->
            # Who takes a slot holds the character's row: the slots of two then have no order to keep.
            BezgelorDb.Characters.lock_for_write(character_id)
            if write.() != changed, do: tell_stored(character_id, changed)
          end,
          what: "supply satchel",
          after: fn _ -> WriteBehind.clear_overlay(character_id, :satchel, token) end
        )

        packets(changed)

      true ->
        packets(write.())
    end
  end

  # Once the writer has committed.
  defp tell_stored(character_id, changed) do
    BezgelorDb.Repo.after_transaction(fn ->
      stored = Db.stored_satchel(character_id)
      amounts = Map.new(changed, fn {id, _} -> {id, Map.get(stored, id, 0)} end)
      for packet <- packets(amounts), do: BezgelorWorld.Social.send_to(character_id, packet)
    end)
  end

  @doc "ServerSupplySatchelUpdate for each changed slot."
  @spec packets(t()) :: [struct()]
  def packets(changed), do: for({id, amount} <- Enum.sort(changed), do: %ServerSupplySatchelUpdate{material_id: id, stack_count: amount})
end
