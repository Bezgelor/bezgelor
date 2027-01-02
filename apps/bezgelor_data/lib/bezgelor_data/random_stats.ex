defmodule BezgelorData.RandomStats do
  @moduledoc """
  The random stats of an item (pure, from the client's tables).

  An `ItemStat` slot of type 2 names a group of `ItemRandomStat`: the stats that slot may have
  (reference: 52 rows in 14 groups, each of weight 1.0). Only which stat it is differs from item to
  item; how strong it is follows from the slot's share of the item's budget, as for a fixed stat
  (`BezgelorWorld.ItemProperties`).

  **The roll** is a calculation on the item's number (`BezgelorDb.ItemNumber`): the same item
  and number give the same stats for good, so nothing about it has to be stored and it cannot be
  made twice. Each stat of the group is as likely as another, and two slots may get the same one
  (`@same_stat_twice`, docs/design/designed-values.md). **Never change the calculation, or the order
  or the length of a group's list**: every such item players own would change its stats.

  **The number** is drawn when an item is made (`new_item/2`), wherever that is: every place that
  makes a new item with random slots calls it.

  **Shields** (group 14) are left as they are: without a roll the client and the server give each of
  the four shield values the middle of its range, and a roll would lower one of them.

  A server whose tables were extracted without `ItemRandomStat` rolls nothing.
  """

  import Bitwise

  alias BezgelorData.Store

  # ItemStat's slot type of a random stat.
  @random 2
  # The client's message has a byte for each of five slots.
  @slots 5
  # The four shield values: the client sets them from a slot instead of adding them up (0x40dc90).
  @shield_values [41, 175, 176, 178]
  # May two slots of an item get the same stat, which then counts twice? This line alone decides it
  # (no source shows what dropped items had). Once released it stays as it is: with the other answer
  # an item with two or more random slots may have other stats.
  @same_stat_twice true

  @doc "The random slots of an item, `[{slot index, [the properties it may have]}]`, or []."
  @spec slots(non_neg_integer()) :: [{0..4, [pos_integer(), ...]}]
  def slots(item_id) do
    with {:ok, %{stat_id: stat_id}} <- Store.get(:items, item_id),
         {:ok, %{types: types, data: data}} <- Store.get(:item_stats, stat_id),
         [_ | _] = random <- random_slots(types, data),
         groups = groups(),
         slots = for({i, group} <- random, do: {i, Map.get(groups, group, [])}),
         true <-
           Enum.all?(slots, fn {_i, stats} -> stats != [] and stats -- @shield_values == stats end) do
      slots
    else
      _ -> []
    end
  end

  @doc """
  Whether the client gives the item a random slot: a new one gets a number (`new_item/2`). Shields
  have such slots too, and so has every item of a server without `ItemRandomStat`.
  """
  @spec random?(non_neg_integer()) :: boolean()
  def random?(item_id) do
    with {:ok, %{stat_id: stat_id}} <- Store.get(:items, item_id),
         {:ok, %{types: types, data: data}} <- Store.get(:item_stats, stat_id) do
      random_slots(types, data) != []
    else
      _ -> false
    end
  end

  @doc """
  The state of a new item of this kind: `state` with a `random_seed` of its own when the item has
  random slots and `state` brings none.
  """
  @spec new_item(non_neg_integer(), map()) :: map()
  def new_item(item_id, state \\ %{}) do
    if is_integer(Map.get(state, :random_seed)) or not random?(item_id) do
      state
    else
      # (`BezgelorDb.ItemNumber.seeds/0`: what a 4-byte integer of the database holds from 0 up)
      <<number::31, _::1>> = :crypto.strong_rand_bytes(4)
      Map.put(state, :random_seed, number)
    end
  end

  defp random_slots(types, data) do
    for {{@random, group}, i} <- types |> Enum.zip(data) |> Enum.take(@slots) |> Enum.with_index(),
        do: {i, group}
  end

  # Each group's stats in table order: the client looks a slot's byte up in that list
  # (filled row by row at 0x442850-0x442952).
  defp groups do
    :item_random_stats
    |> Store.list()
    |> Enum.sort_by(& &1.id)
    |> Enum.group_by(& &1.itemRandomStatGroupId, & &1.itemStatData)
  end

  @doc """
  The stats of the item with this number, `[{slot index, place in the group's list from 1, property}]`;
  [] for an item without random slots and for no number.
  """
  @spec roll(non_neg_integer(), non_neg_integer() | nil, boolean()) ::
          [{0..4, pos_integer(), pos_integer()}]
  def roll(item_id, seed, same_stat_twice? \\ @same_stat_twice)

  def roll(_item_id, nil, _same_stat_twice?), do: []

  def roll(item_id, seed, same_stat_twice?) when is_integer(seed) do
    {rolled, _taken} =
      Enum.map_reduce(slots(item_id), [], fn {i, stats}, taken ->
        # a slot whose stats are all taken draws from all of them
        left = if same_stat_twice? or stats -- taken == [], do: stats, else: stats -- taken
        # (phash2 gives the same value in every version of the runtime)
        stat = Enum.at(left, :erlang.phash2({seed, item_id, i}, length(left)))
        {{i, Enum.find_index(stats, &(&1 == stat)) + 1, stat}, [stat | taken]}
      end)

    rolled
  end

  @doc "Whether two slots of an item may get the same stat."
  @spec same_stat_twice?() :: boolean()
  def same_stat_twice?, do: @same_stat_twice

  @doc """
  The bytes of the item message's RandomCircuitData for those stats: the place of slot `i`'s stat in
  byte `i` (the client reads them back at 0x40e790-0x40e831). 0 for an item that has none.
  """
  @spec circuit_data(non_neg_integer(), non_neg_integer() | nil) :: non_neg_integer()
  def circuit_data(item_id, seed) do
    Enum.reduce(roll(item_id, seed), 0, fn {i, place, _property}, data ->
      data ||| place <<< (8 * i)
    end)
  end
end
