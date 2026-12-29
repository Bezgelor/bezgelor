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
  on a `%{material_id => amount}` map, `save/2` writes the slots that changed.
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
  queued (`save/4` with `write_behind: true`), as that save left it.
  """
  @spec load(integer()) :: t()
  def load(character_id) do
    case WriteBehind.overlay(character_id, :satchel) do
      {:ok, satchel} -> satchel
      :error -> Db.satchel(character_id)
    end
  end

  @doc """
  The satchel as its rows are, for a transaction that drained the character's writer (`:satchel`) before it locked the
  character. It does not wait for the writer again: what was queued since then may need that lock.
  """
  @spec stored(integer()) :: t()
  def stored(character_id), do: Db.satchel(character_id, flush_pending: false)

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
  Write the changed slots and return their ServerSupplySatchelUpdate packets.
  With `write_behind: true` (loot), outside a transaction, the packets come
  back at once and the write is queued (`BezgelorDb.WriteBehind`, tag
  `:satchel`); `load/1` returns `now` until it is written.
  `flush_pending: false` goes with `stored/1`.
  """
  @spec save(integer(), t(), t(), keyword()) :: [struct()]
  def save(character_id, before, now, opts \\ []) do
    changed = changes(before, now)

    cond do
      changed == %{} ->
        :ok

      Keyword.get(opts, :write_behind, false) and WriteBehind.enabled?() and not BezgelorDb.Repo.in_transaction?() ->
        token = WriteBehind.put_overlay(character_id, :satchel, now)

        WriteBehind.enqueue(character_id, :satchel, fn -> Db.put_satchel(character_id, changed) end,
          what: "supply satchel",
          after: fn _ -> WriteBehind.clear_overlay(character_id, :satchel, token) end
        )

      true ->
        Db.put_satchel(character_id, changed, Keyword.take(opts, [:flush_pending]))
    end

    packets(changed)
  end

  @doc "ServerSupplySatchelUpdate for each changed slot."
  @spec packets(t()) :: [struct()]
  def packets(changed), do: for({id, amount} <- Enum.sort(changed), do: %ServerSupplySatchelUpdate{material_id: id, stack_count: amount})
end
