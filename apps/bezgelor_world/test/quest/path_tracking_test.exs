defmodule BezgelorWorld.Path.TrackingTest do
  @moduledoc """
  The Explorer's TRACKING missions (`BezgelorWorld.Scripts.PathTracking`), on "The Flow of Primal Air" (1173,
  Deradune, GitHub #3842 and #3870): Start at its place, the traveler on the client's Spline2, the clouds, the wait at
  the end, and a failed run. What the client does with each message: `BezgelorWorld.Path.Tracking`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.{MemoryStore, Tracking}

  @mission 1173
  # Its PathExplorerPowerMap row (objectId): what the messages of a run name, both ways.
  @power_map 9
  @world 22
  # The WorldZone of Deradune's Explorer episode (12).
  @episode_zone 483
  @traveler 24_996
  @cloud 25_015
  @cloud_spell 74_854

  @entered :server_path_explorer_power_map_entered
  @exited :server_path_explorer_power_map_exited
  @started :server_path_explorer_power_map_started
  @waiting :server_path_explorer_power_map_waiting
  @failed :server_path_explorer_power_map_failed
  @advanced :server_path_mission_advanced

  setup do
    id = 76_000 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    {:ok, plan} = Tracking.plan(@mission)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [@world], BezgelorWorld.Scripts.PathTracking,
           %{world_id: @world, slug: {:path_tracking, @world}}}
        ]
      )

    # The run's own timers (all over a second) are fired by hand: no test races the flight.
    hold_timers(zone, script(zone, "PathTracking").id, 1_001)
    {:ok, id: id, zone: zone, plan: plan}
  end

  describe "the plan" do
    test "of 1173 is the client's: its place, its way, two clouds before the two leaps", %{
      plan: plan
    } do
      assert %{threshold: 100, needed: 0, pause_ms: 10_000, power_map_id: @power_map} = plan
      assert distance(plan.start, plan.place) < 2.5
      assert [%{node: 11}, %{node: 24}] = plan.clouds

      {:ok, %{nodes: nodes}} = Store.get_spline(9754)
      last = Enum.at(nodes, -2)
      assert [%{ms: 0} = leg] = plan.legs

      assert distance(List.last(leg.points), {last.position0, last.position1, last.position2}) <
               0.1

      # 344.9 m of the table at 9 m/s.
      assert_in_delta plan.fly_ms, 38_300, 100
      assert_in_delta way([plan.start | leg.points]) / leg.speed, 38.3, 0.2
    end

    test "every row has a plan whose way begins at the mission's place" do
      for %{"mission_id" => id} <- Tracking.records() do
        assert {:ok, plan} = Tracking.plan(id)
        assert distance(plan.start, plan.place) <= plan.start_range, "#{id}"
        assert length(plan.clouds) >= plan.needed, "#{id}: fewer clouds than it needs"
      end
    end

    # Measured in recordings (path_tracking.json): from setting off to the end, with the pauses.
    test "a way takes as long as in the recordings" do
      for {id, seconds} <- [{1977, 111.9}, {1097, 47.5}, {1856, 60.5}, {1317, 59.8}] do
        {:ok, plan} = Tracking.plan(id)
        assert_in_delta plan.fly_ms / 1000, seconds, 1.5, "#{id}"
      end
    end

    test "1977 pauses at the nodes the table says" do
      {:ok, plan} = Tracking.plan(1977)
      # Four pauses, so five flights.
      assert length(plan.legs) == 5
      assert [first, second | _] = plan.legs
      flight = way([plan.start | first.points]) / first.speed * 1000
      assert_in_delta second.ms - flight, 5_000, 50
    end

    test "1317 ends with the butterfly's ride back to its place, 1097 begins with Flint's call" do
      {:ok, plan} = Tracking.plan(1317)
      assert BezgelorWorld.VehicleRoutes.taken_in_air(51, plan.ride_back)
      assert {:ok, %{at: from, destination: to}} = Store.get_vehicle_route(plan.ride_back)
      assert distance(List.to_tuple(from), finish(plan)) < 1.0
      assert distance(List.to_tuple(to), plan.place) < 3.0
      assert {:ok, %{call: {568_443, 46_050}, ride_back: nil}} = Tracking.plan(1097)
    end

    test "the Fluttersprite stands at 1317's place, and is no vehicle to board" do
      assert [%{entity_type: 10, position: at}] =
               for(
                 s <- BezgelorWorld.DesignedSpawns.for_world(51),
                 s.creature_id == 26_513,
                 do: s
               )

      {:ok, plan} = Tracking.plan(1317)
      assert distance(List.to_tuple(Enum.to_list(at)), plan.place) < 1.0
    end

    test "a mission without a row has none" do
      assert Tracking.plan(1124) == :error
    end

    test "every world with a mission has the script" do
      for world <- Tracking.worlds() do
        assert Enum.any?(BezgelorWorld.Script.Registry.lookup(:map, world), fn {module, args} ->
                 # (the slug is part of the key by which Start finds the script)
                 module == BezgelorWorld.Scripts.PathTracking and
                   args.slug == {:path_tracking, world}
               end)
      end
    end
  end

  describe "the start" do
    test "an Explorer at the place can start, and no longer after leaving it", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      guid = join(zone, id, plan.place)
      assert power_map(await_packet(@entered)) == @power_map
      refute_packet(@entered, 1_500)
      assert travelers(zone) == [], "nothing comes before Start is pressed"

      Instance.player_moved(zone, guid, away(plan.place, 40.0), nil)
      assert power_map(await_packet(@exited)) == @power_map

      Instance.path_mission(zone, guid, {:start_tracking, @power_map})

      assert script_state(zone, "PathTracking").runs == %{},
             "Start away from the place does nothing"
    end

    test "nobody else is told", %{id: id, zone: zone, plan: plan} do
      guid = join(zone, id, plan.place, 0)
      refute_packet(@entered, 1_500)
      Instance.path_mission(zone, guid, {:start_tracking, @power_map})
      assert script_state(zone, "PathTracking").runs == %{}
    end

    test "Start brings the traveler, its player's alone, and then names it", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      guid = start(zone, id, plan)
      assert [unit] = travelers(zone)
      assert unit.spawn_def.only_for == guid
      assert distance(unit.entity.position, plan.start) < 0.1

      # A second press changes nothing.
      Instance.path_mission(zone, guid, {:start_tracking, @power_map})
      assert length(travelers(zone)) == 1
      refute_packet(@exited, 1_200)

      timer(zone, {:leg, guid, 1, 0})
      assert [{points, speed}] = for({_, {:move_path, _, p, v}} <- actions(zone), do: {p, v})
      assert_in_delta way([plan.start | points]) / speed, 38.3, 0.2
    end

    # The client looks a mission up by its type and objectId (0x1404804a0): the mission's own id starts nothing.
    test "Start names the power map row, not the mission", %{id: id, zone: zone, plan: plan} do
      guid = join(zone, id, plan.place)
      await_packet(@entered)
      Instance.path_mission(zone, guid, {:start_tracking, @mission})
      assert script_state(zone, "PathTracking").runs == %{}
      assert %{objectId: @power_map} = BezgelorData.Paths.mission(@mission)

      for %{"mission_id" => id} <- Tracking.records() do
        {:ok, plan} = Tracking.plan(id)
        assert plan.power_map_id == BezgelorData.Paths.mission(id).objectId
        assert plan.power_map_id != id
      end
    end

    test "two Explorers follow one each", %{id: id, zone: zone, plan: plan} do
      one = start(zone, id, plan)
      two = start(zone, id + 1, plan)

      assert zone |> travelers() |> Enum.map(& &1.spawn_def.only_for) |> Enum.sort() ==
               Enum.sort([one, two])

      Instance.leave(zone, two)
      assert eventually(fn -> length(travelers(zone)) == 1 end, 2_000)
    end
  end

  describe "the run" do
    test "a cloud gives its spell and one on the counter, once", %{id: id, zone: zone, plan: plan} do
      guid = start(zone, id, plan)
      [cloud | _] = plan.clouds
      timer(zone, {:cloud, guid, 1, cloud.node})
      # (the start is some 10 m from it)
      Instance.player_moved(zone, guid, cloud.at, nil)

      assert power_map(await_packet(@advanced)) == @power_map
      assert eventually(fn -> has?(zone, guid, @cloud_spell) end, 2_000)
      assert eventually(fn -> units(zone, @cloud) == [] end, 2_000)
      refute_packet(@advanced, 700)
      assert %{completed: false} = progress(id)
    end

    test "done at once with the player there as it arrives, clouds or not", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      guid = start(zone, id, plan)
      hold_look(zone)
      at_end(zone, guid, plan)
      timer(zone, {:arrived, guid, 1})
      assert eventually(fn -> progress(id).completed end, 3_000)
      refute_packet(@waiting, 500)
      assert travelers(zone) == []

      # Done is done: no Start at the place again.
      Instance.player_moved(zone, guid, plan.place, nil)
      timer(zone, :look)
      refute_packet(@entered, 500)
    end

    # The distance is measured on the map: 1856 was done at 15 m in the client's window, 14.6 m of them height, and
    # 1097 still waited at 8 m, 2.9 m of them height.
    test "it waits for a player who is behind, who then does it", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      guid = start(zone, id, plan)
      hold_look(zone)
      Instance.player_moved(zone, guid, away(finish(plan), 8.0), nil)
      timer(zone, {:leg, guid, 1, 0})
      timer(zone, {:arrived, guid, 1})
      assert power_map(await_packet(@waiting)) == @power_map
      refute progress(id).completed

      Instance.player_moved(zone, guid, under(away(finish(plan), 6.0), 14.0), nil)
      timer(zone, :look)
      assert eventually(fn -> progress(id).completed end, 3_000)
    end

    test "the wait over: failed, and it can be started again", %{id: id, zone: zone, plan: plan} do
      guid = start(zone, id, plan)
      hold_look(zone)
      Instance.player_moved(zone, guid, away(finish(plan), 8.0), nil)
      timer(zone, {:arrived, guid, 1})
      await_packet(@waiting)
      timer(zone, {:over, guid, 1})
      assert power_map(await_packet(@failed)) == @power_map
      assert eventually(fn -> travelers(zone) == [] end, 2_000)

      Instance.player_moved(zone, guid, plan.place, nil)
      timer(zone, :look)
      await_packet(@entered)
      Instance.path_mission(zone, guid, {:start_tracking, @power_map})
      await_packet(@started, 5_000)

      # A timer of the first run does nothing to the second.
      timer(zone, {:over, guid, 1})
      assert length(travelers(zone)) == 1
    end

    test "farther behind than the bar is long: failed", %{id: id, zone: zone, plan: plan} do
      guid = start(zone, id, plan)
      Instance.player_moved(zone, guid, away(plan.start, 95.0), nil)
      refute_packet(@failed, 1_500)
      Instance.player_moved(zone, guid, away(plan.start, 105.0), nil)
      assert power_map(await_packet(@failed)) == @power_map
      refute progress(id).completed
    end

    test "dead beside the traveler: failed", %{id: id, zone: zone, plan: plan} do
      guid = start(zone, id, plan)
      Instance.death_admin(zone, guid, :kill)
      assert power_map(await_packet(@failed)) == @power_map
      assert eventually(fn -> travelers(zone) == [] end, 2_000)
    end

    test "leaving the zone ends it without a trace", %{id: id, zone: zone, plan: plan} do
      guid = start(zone, id, plan)
      timer(zone, {:cloud, guid, 1, hd(plan.clouds).node})
      pid = zone_pid(zone)
      Instance.leave(zone, guid)
      assert eventually(fn -> travelers(zone) == [] and units(zone, @cloud) == [] end, 2_000)
      assert %{runs: runs} = script_state(zone, "PathTracking")
      assert runs == %{}

      start(zone, id, plan)
      assert length(travelers(zone)) == 1
      assert zone_pid(zone) == pid and script_errors(zone) == []
    end

    # The server once counted each press as a cloud, and saved it.
    test "a log with presses counted before can still be done", %{id: id, zone: zone, plan: plan} do
      row = BezgelorData.Paths.mission(@mission)
      MemoryStore.save_mission(id, %{BezgelorWorld.Path.Missions.new(row) | objective_flags: 3})
      guid = start(zone, id, plan)
      hold_look(zone)
      at_end(zone, guid, plan)
      timer(zone, {:arrived, guid, 1})
      assert eventually(fn -> progress(id).completed end, 3_000)
    end
  end

  describe "the other missions" do
    setup %{id: id} do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: [
            {:map, [51], BezgelorWorld.Scripts.PathTracking,
             %{world_id: 51, slug: {:path_tracking, 51}}}
          ]
        )

      hold_timers(zone, script(zone, "PathTracking").id, 1_001)
      {:ok, id: id, zone: zone}
    end

    test "1097: the unit at the start is out of the runner's view until the run ends", %{
      id: id,
      zone: zone
    } do
      {:ok, plan} = Tracking.plan(1097)
      assert [standing] = creatures_of(zone, plan.stands_in, plan.place, 30.0)
      guid = run(zone, id, plan, 137)
      hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), standing.entity.guid) end
      assert eventually(hidden?, 2_000)
      timer(zone, {:over, guid, 1})
      await_packet(@failed)
      assert eventually(fn -> not hidden?.() end, 2_000)
    end

    test "1317: done, then the butterfly takes the player back", %{id: id, zone: zone} do
      {:ok, plan} = Tracking.plan(1317)
      guid = run(zone, id, plan, 137)
      hold_timers(zone, script(zone, "PathTracking").id, 0)
      Instance.player_moved(zone, guid, finish(plan), nil)
      release_timers(zone, script(zone, "PathTracking").id)
      timer(zone, {:arrived, guid, 1})

      assert_receive {:connection_message, {:vehicle_route, %{vehicle: %{creature_id: 26_513}}}},
                     4_000
    end
  end

  # A client can send Start in any world: the map scripts of a dungeon do not hear of it.
  test "Start sent in a dungeon leaves its script alone", %{id: id} do
    zone = start_zone(scripts: [{:map, :all, BezgelorWorld.Scripts.Skullcano, nil}])
    guid = enter(zone, connection(), id: id, health: 1_000)
    for _ <- 1..6, do: Instance.path_mission(zone, guid, {:start_tracking, 1097})
    _ = Instance.info(zone)
    assert script_errors(zone) == []
    assert [%{disabled: false}] = script_list(zone)

    # (sent to every map script of the zone, it is an error there)
    Instance.scripts(zone, {:signal_maps, {:path_tracking, :start}, {guid, 1097}})
    assert eventually(fn -> script_errors(zone) != [] end, 1_000)
  end

  # -- helpers ------------------------------------------------------------------------------------

  defp join(zone, id, position, path \\ 3) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [
        level: 13,
        faction_id: 166,
        race: 13,
        active_path: path,
        world_zone_id: @episode_zone
      ],
      health: 100_000
    )
  end

  defp start(zone, id, plan) do
    guid = join(zone, id, plan.place)
    await_packet(@entered)
    Instance.path_mission(zone, guid, {:start_tracking, @power_map})
    reader = PacketReader.new(await_packet(@started, 5_000))
    {:ok, @power_map, reader} = PacketReader.read_bits(reader, 14)
    {:ok, unit, _reader} = PacketReader.read_bits(reader, 32)
    assert Enum.any?(travelers(zone), &(&1.entity.guid == unit)), "Started names the traveler"
    guid
  end

  # The look at runs and starts is fired by hand from here on; timers under a second still run.
  defp hold_look(zone) do
    id = script(zone, "PathTracking").id
    hold_timers(zone, id, 0)
    hold_timers(zone, id, 1_000)
  end

  defp run(zone, id, plan, episode_zone) do
    guid =
      enter(zone, connection(),
        id: id,
        position: plan.place,
        character: [level: 30, faction_id: 167, active_path: 3, world_zone_id: episode_zone],
        health: 100_000
      )

    await_packet(@entered, 5_000)
    Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
    await_packet(@started, 5_000)
    guid
  end

  defp power_map(payload),
    do: payload |> PacketReader.new() |> PacketReader.read_bits(14) |> elem(1)

  defp at_end(zone, guid, plan), do: Instance.player_moved(zone, guid, finish(plan), nil)
  defp finish(plan), do: List.last(List.last(plan.legs).points)

  defp progress(id),
    do:
      Map.get(MemoryStore.dump(id).missions, @mission) ||
        BezgelorWorld.Path.Missions.new(BezgelorData.Paths.mission(@mission))

  defp timer(zone, name), do: trigger(zone, "PathTracking", :on_timer, [name, nil])
  defp travelers(zone), do: units(zone, @traveler)

  defp units(zone, creature_id),
    do: creatures_of(zone, creature_id, {-4_490.0, -800.0, -1_765.0}, 400.0)

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp has?(zone, guid, spell),
    do: Enum.any?(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == spell))

  defp way(points),
    do: points |> Enum.chunk_every(2, 1, :discard) |> Enum.sum_by(fn [a, b] -> distance(a, b) end)

  defp under({x, y, z}, metres), do: {x, y - metres, z}
  defp away({x, y, z}, metres), do: {x + metres, y, z}
  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
