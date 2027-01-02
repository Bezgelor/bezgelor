defmodule BezgelorWorld.RandomStatTable do
  @moduledoc """
  The client's `ItemRandomStat` table for tests: tables that were extracted before the server read it
  lack it. Its 52 rows are written out here, so that the tests of random stats run the same with and
  without it. `BezgelorWorld.RandomStatsTest` compares them with an extracted table where there is one.
  """

  alias BezgelorData.Store

  @table :bezgelor_data_item_random_stats

  # The stats of each group, in the table's order.
  @groups [
    {1, [34, 47, 32]},
    {2, [34, 47, 32]},
    {3, [34, 47, 5]},
    {4, [33, 58, 32]},
    {5, [34, 47, 32]},
    {6, [34, 47, 5]},
    {7, [33, 58, 32]},
    {8, [34, 47, 32, 29]},
    {9, [34, 47, 5, 29]},
    {10, [33, 58, 32, 29]},
    {11, [34, 47, 32, 29, 57]},
    {12, [34, 47, 5, 29, 56]},
    {13, [33, 58, 32, 29, 37]},
    {14, [41, 175, 176, 178]}
  ]

  @doc "The table's rows, as `BezgelorData.Store` keeps them."
  def rows do
    for({group, stats} <- @groups, stat <- stats, do: {group, stat})
    |> Enum.with_index(1)
    |> Enum.map(fn {{group, stat}, id} ->
      %{
        id: id,
        itemRandomStatGroupId: group,
        weight: 1.0,
        itemStatTypeEnum: 1,
        itemStatData: stat
      }
    end)
  end

  @doc "The table is there until the test ends (one that was extracted stays as it is)."
  def put do
    if Store.list(:item_random_stats) == [] do
      :ets.insert(@table, Enum.map(rows(), &{&1.id, &1}))
      ExUnit.Callbacks.on_exit(fn -> :ets.delete_all_objects(@table) end)
    end

    :ok
  end

  @doc "The table is not there until the test ends."
  def take_away do
    kept = :ets.tab2list(@table)
    :ets.delete_all_objects(@table)
    ExUnit.Callbacks.on_exit(fn -> :ets.insert(@table, kept) end)
    :ok
  end
end
