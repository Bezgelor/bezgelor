defmodule BezgelorWorld.Zone.SettlerDepotScanTest do
  @moduledoc """
  A Settler's resource nodes are placed without grouping every creature of the zone by creature id,
  once for each hub.

  `PathHooks.spawn_hub_nodes/3` found a hub's depots with `depot_positions/1`, which grouped all the
  zone's creatures by creature id (28,000 in zone 51) for each hub, again for each project and again at
  each pulse of a standing improvement: 11 to 74 ms each on a development host, and about 100 ms for each
  hub in production, where a Settler's first enter or path change in a zone put three hubs' worth in one
  message (zone 51/1 `cast path` 299 ms, zone 22/1 292 ms, `Settler hub` lines 100 ms apart,
  2026-12-09 11:14 and 11:48 UTC; the enter of 1,020 ms at 07:52:59 placed two hubs). Only the depots of
  the hub (a handful of creature ids) are wanted.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  # Everstar Grove (Settler episode 235, world 990, 1,283 creatures): the Mystwood depot and the entry.
  @depot {-484.3, -990.5, -2709.3}
  @entry {-771.8, -904.3, -2269.6}
  @node_creature 25_492

  # The calls of Enum.group_by/3 on a list of this many elements or more, made by `pid` while `fun` runs.
  defp big_groupings(pid, fun) do
    parent = self()

    collector =
      spawn_link(fn ->
        receive do
          :stop -> send(parent, {:groupings, collect([])})
        end
      end)

    :erlang.trace_pattern({Enum, :group_by, 3}, true, [:global])
    :erlang.trace(pid, true, [:call, {:tracer, collector}])

    try do
      fun.()
    after
      :erlang.trace(pid, false, [:call])
      :erlang.trace_pattern({Enum, :group_by, 3}, false, [:global])
    end

    send(collector, :stop)
    assert_receive {:groupings, sizes}, 5_000
    sizes
  end

  defp collect(acc) do
    receive do
      {:trace, _pid, :call, {Enum, :group_by, [list | _]}} when is_list(list) ->
        collect([length(list) | acc])

      {:trace, _pid, :call, {Enum, :group_by, _}} ->
        collect(acc)
    after
      200 -> acc
    end
  end

  @tag skip: @needs_client_data
  test "a Settler's first enter places the depot's nodes without grouping the whole zone" do
    {world, instance} =
      zone = start_zone(world_id: 990, instance_id: 870_000 + System.unique_integer([:positive]))

    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    sizes =
      big_groupings(pid, fn ->
        enter(zone, connection(),
          id: 93_000 + System.unique_integer([:positive]),
          position: @entry,
          character: [level: 5, active_path: 1, world_zone_id: 1417, faction_id: 167]
        )

        assert eventually(
                 fn -> length(creatures_of(zone, @node_creature, @depot, 80.0)) >= 6 end,
                 3_000
               ),
               "no resource nodes at the depot"
      end)

    assert Enum.filter(sizes, &(&1 >= 1_000)) == [],
           "grouped the zone's creatures: #{inspect(sizes)}"
  end
end
