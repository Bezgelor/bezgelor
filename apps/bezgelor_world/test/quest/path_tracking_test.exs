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
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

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
      for %{"mission_id" => id} = row <- Tracking.records() do
        assert {:ok, plan} = Tracking.plan(id)

        {:ok, place} =
          Store.get(:world_locations, BezgelorData.Paths.mission(id).worldLocation2Id00)

        assert place.worldId == row["world_id"], "#{id}: another world"

        for creature <- [plan.creature_id | Enum.map(plan.clouds, & &1.creature_id)],
            do:
              assert({:ok, _} = Store.get_creature_full(creature), "#{id}: creature #{creature}")

        for cloud <- plan.clouds,
            do:
              assert(
                Store.get_spell4_effects(cloud.spell_id) != [],
                "#{id}: spell #{cloud.spell_id}"
              )

        assert distance(plan.start, plan.place) <= plan.start_range, "#{id}"
        assert length(plan.clouds) >= plan.needed, "#{id}: fewer clouds than it needs"
      end
    end

    # Measured in recordings (path_tracking.json): from setting off to the end, with the pauses.
    test "a way takes as long as in the recordings" do
      recorded = [
        {1977, 111.9},
        {1097, 47.5},
        {1856, 60.5},
        {1317, 59.8},
        {1332, 147.7},
        {1690, 90.0},
        {3145, 121.6}
      ]

      for {id, seconds} <- recorded do
        {:ok, plan} = Tracking.plan(id)
        assert_in_delta plan.fly_ms / 1000, seconds, 1.5, "#{id}"
      end
    end

    # The Spline2 that begins at the place of each TRACKING mission, with a row or without. A metre counts as a second
    # in their nodes' times, but in one.
    test "only the way of 1124 is timed by its length" do
      ways = [
        6899,
        6906,
        6923,
        9754,
        7400,
        11_925,
        9882,
        7877,
        15_184,
        8083,
        8426,
        9033,
        13_868,
        10_669,
        11_003,
        11_111,
        13_402,
        15_589,
        11_913,
        11_916,
        13_584,
        11_924,
        16_774,
        18_949,
        19_300
      ]

      caught =
        for id <- ways do
          assert {:ok, by_table} = BezgelorWorld.Taxi.spline(id, -1)
          assert {:ok, by_length} = BezgelorWorld.Taxi.spline(id, 1.0)
          unless Tracking.metres?(by_table, by_length), do: id
        end

      assert Enum.reject(caught, &is_nil/1) == [6906]
    end

    test "1124 flies its 414 m at 9 m/s, its clouds one after the other" do
      {:ok, plan} = Tracking.plan(1124)
      assert_in_delta plan.fly_ms / 1000, 46.0, 0.5
      times = Enum.map(plan.clouds, & &1.ms)
      assert length(times) == 8
      assert times == Enum.sort(times) and hd(times) > 1_000 and List.last(times) < plan.fly_ms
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
      assert Tracking.plan(2269) == :error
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
      MemoryStore.save_mission(id, %{BezgelorWorld.Path.Missions.new(row) | objective_flags: 3, state_flags: 1})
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
      assert [standing] = creatures_of(zone, 60_217, plan.place, 30.0)
      guid = run(zone, id, plan, 137)
      hidden? = fn -> gated?(zone, guid, standing) end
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

  # Creature2's visibility prerequisites on the mission's state: 2 open, 3 running, 4 done.
  describe "the units at the start and the end" do
    test "1690: a fish at the start until the run, two and a light at the end during a run and once done",
         %{
           id: id,
           zone: zone
         } do
      {:ok, plan} = Tracking.plan(1690)
      [start_fish] = creatures_of(zone, 46_973, plan.place, 30.0)
      ending = Enum.flat_map([47_010, 47_023], &creatures_of(zone, &1, finish(plan), 30.0))
      assert length(ending) == 3

      seen = fn guid ->
        {seen?(zone, guid, start_fish), Enum.map(ending, &seen?(zone, guid, &1))}
      end

      guid = join(zone, id, plan.place, 3, 37)
      await_packet(@entered, 5_000)
      assert seen.(guid) == {true, [false, false, false]}

      Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
      await_packet(@started, 5_000)
      assert eventually(fn -> seen.(guid) == {false, [true, true, true]} end, 2_000)

      timer(zone, {:over, guid, 1})
      await_packet(@failed)
      assert eventually(fn -> seen.(guid) == {true, [false, false, false]} end, 2_000)

      hold_look(zone)
      Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
      await_packet(@started, 5_000)

      for cloud <- Enum.take(plan.clouds, plan.needed) do
        Instance.player_moved(zone, guid, cloud.at, nil)
        timer(zone, {:cloud, guid, 2, cloud.node})
        trigger(zone, "PathTracking", :on_timer, [:tick, nil])
      end

      at_end(zone, guid, plan)
      timer(zone, {:arrived, guid, 2})
      assert eventually(fn -> seen.(guid) == {false, [true, true, true]} end, 2_000)
      refute Map.has_key?(info(zone, guid), :power_map_running)
    end

    # A unit placed later that reads such a mission's state must be added here, so none comes and goes unnoticed.
    test "the units of the world's spawns that come and go by the state of a TRACKING mission" do
      captured =
        for {:ok, zone} <- Enum.map([22, 51, 1061], &Store.get_creature_spawns/1),
            spawn <- zone.creature_spawns,
            do: spawn.creature_id

      designed =
        for world <- [22, 51, 1061],
            spawn <- BezgelorWorld.DesignedSpawns.for_world(world),
            do: spawn.creature_id

      by_state = fn ids ->
        creatures =
          for {id, n} <- Enum.with_index(ids), into: %{}, do: {n, %{entity: %{creature_id: id}}}

        gates = BezgelorWorld.Zone.VisibilityGates.path_index(%{creatures: creatures})

        for n <- Map.keys(gates),
            tracking_state?(elem(gates[n], 0)),
            do: creatures[n].entity.creature_id
      end

      # The starts of 1963, 2099, 3163, 3255, 1124 and 1097.
      assert Enum.sort(by_state.(captured)) == [35_383, 36_955, 56_290, 56_754, 60_207, 60_217]

      assert Enum.sort(by_state.(designed)) ==
               [
                 41_065,
                 42_900,
                 43_605,
                 46_973,
                 47_010,
                 47_023,
                 47_023,
                 49_420,
                 52_537,
                 52_605,
                 56_306,
                 56_375
               ]
    end

    # A unit of entity type 10 stands still whatever way it is given.
    test "those with a way of their own go along it", %{zone: zone} do
      malgrave =
        start_zone(world_id: 1061, instance_id: 880_000 + System.unique_integer([:positive]))

      for {place, zone, id, count} <- [
            {place(1690), zone, 46_973, 1},
            {finish(1690), zone, 47_023, 2},
            {finish(3163), malgrave, 56_306, 1},
            {finish(3163), malgrave, 56_375, 1}
          ] do
        units = creatures_of(zone, id, place, 30.0)
        assert length(units) == count, "#{id}"

        for unit <- units,
            do: assert(unit.ai.patrol_enabled and unit.ai.patrol_spline != nil, "#{id}")
      end
    end

    test "3163, once done: the scanbot of the player's own side" do
      zone = start_zone(world_id: 1061, instance_id: 880_000 + System.unique_integer([:positive]))
      row = BezgelorData.Paths.mission(3163)

      for {faction, race, seen, other} <- [{166, 13, 56_306, 56_375}, {167, 1, 56_375, 56_306}] do
        id = 78_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        MemoryStore.save_mission(id, %{BezgelorWorld.Path.Missions.new(row) | completed: true})

        guid =
          enter(zone, connection(),
            id: id,
            position: finish(3163),
            character: [
              level: 45,
              faction_id: faction,
              race: race,
              active_path: 3,
              world_zone_id: 2227
            ]
          )

        [mine] = creatures_of(zone, seen, finish(3163), 30.0)
        [theirs] = creatures_of(zone, other, finish(3163), 30.0)

        assert eventually(
                 fn -> {seen?(zone, guid, mine), seen?(zone, guid, theirs)} == {true, false} end,
                 2_000
               )
      end
    end

    test "a zone without an Explorer has no timer; one who becomes one there can start", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      timers = fn -> script(zone, "PathTracking").timers end
      assert timers.() == []
      guid = join(zone, id, plan.place, 0)
      _ = Instance.info(zone)
      assert timers.() == []

      Instance.path(zone, guid, {:force_change, 3})
      assert eventually(fn -> :look in timers.() end, 2_000)
      await_packet(@entered, 5_000)
    end

    test "the timer runs with an Explorer from their entry until the last one has left", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      timers = fn -> script(zone, "PathTracking").timers end
      first = join(zone, id, plan.place)
      await_packet(@entered)
      second = join(zone, id + 1, plan.place)
      assert :look in timers.()

      Instance.leave(zone, first)
      # (longer than a look: it must go on for the one who is left)
      Process.sleep(1_500)
      assert :look in timers.()

      Instance.leave(zone, second)
      assert eventually(fn -> timers.() == [] end, 3_000)
    end

    # Seen in the client: told after the other episode, it ignores the message and the run's window stays.
    test "another episode or path in the middle of a run: the client hears of the failure first",
         %{
           id: id,
           zone: zone,
           plan: plan
         } do
      guid = start(zone, id, plan)
      info = info(zone, guid)

      for {name, change} <- [
            episode: &BezgelorWorld.Zone.PlayerPaths.zone_changed(&1, 37),
            path: &BezgelorWorld.Zone.PlayerPaths.change_path(&1, 0, false, force: true)
          ] do
        {changed, out} = change.(info)
        assert [{:player, @failed, payload} | rest] = out, "#{name}"
        assert power_map(payload) == @power_map
        assert rest != []
        refute Map.has_key?(changed, :power_map_running)
      end

      # The script ends a run at its next look: that must not touch another that has begun by then.
      alias BezgelorWorld.Zone.PlayerPaths

      assert {%{power_map_running: @mission}, []} =
               PlayerPaths.advance(info, 1690, {:running, false})

      {ended, []} = PlayerPaths.advance(info, @mission, {:running, false})
      refute Map.has_key?(ended, :power_map_running)

      {_info, quiet} = PlayerPaths.zone_changed(ended, 37)
      refute Enum.any?(quiet, &match?({:player, @failed, _}, &1))
    end

    test "who leaves the world in the middle of a run brings nothing of it into the next, or back",
         %{
           id: id,
           zone: zone,
           plan: plan
         } do
      guid = start(zone, id, plan)
      assert info(zone, guid).power_map_running == @mission
      Instance.leave(zone, guid)

      malgrave =
        start_zone(world_id: 1061, instance_id: 880_000 + System.unique_integer([:positive]))

      for next <- [malgrave, zone] do
        guid = join(next, id, plan.place)
        refute Map.has_key?(info(next, guid), :power_map_running)
        Instance.leave(next, guid)
      end
    end

    test "loaded by a reload, it finds the Explorer who stands there already", %{
      id: id,
      plan: plan
    } do
      {world, instance} =
        zone =
        start_zone(
          world_id: @world,
          instance_id: 890_000 + System.unique_integer([:positive]),
          scripts: []
        )

      join(zone, id, plan.place)
      assert script(zone, "PathTracking") == nil
      via = Instance.via_tuple(world, instance)

      binding =
        {:map, [@world], BezgelorWorld.Scripts.PathTracking,
         %{world_id: @world, slug: {:path_tracking, @world}}}

      :sys.replace_state(via, fn state ->
        %{state | scripts: %{state.scripts | override: [binding]}}
      end)

      send(GenServer.whereis(via), :scripts_reloaded)
      await_packet(@entered, 5_000)
      assert script_state(zone, "PathTracking").looking?
    end

    test "a run whose mission is no longer the player's leaves nothing behind", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      guid = start(zone, id, plan)
      assert info(zone, guid).power_map_running == @mission
      {world, instance} = zone

      :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
        put_in(state.player_info[guid].path.episode, 250)
      end)

      timer(zone, :look)
      assert eventually(fn -> not Map.has_key?(info(zone, guid), :power_map_running) end, 2_000)
      assert travelers(zone) == []
    end

    test "a player of another path does not see the Treasure Lopp of 1963, an Explorer does" do
      hidden = fn path, state_flags, completed ->
        row = BezgelorData.Paths.mission(1963)

        progress = %{
          BezgelorWorld.Path.Missions.new(row)
          | state_flags: state_flags,
            completed: completed
        }

        creatures =
          for {id, n} <- [{35_383, 1}, {42_900, 2}],
              into: %{},
              do: {n, %{entity: %{creature_id: id}}}

        gates = BezgelorWorld.Zone.VisibilityGates.path_index(%{creatures: creatures})
        view = %{path: path, path_missions: %{1963 => %{row: row, progress: progress}}}
        gates |> BezgelorWorld.Zone.VisibilityGates.path_hidden(view) |> Enum.sort()
      end

      assert hidden.(3, 0, false) == [2]
      assert hidden.(3, 1, false) == [1, 2]
      assert hidden.(3, 0, true) == [1]
      assert hidden.(0, 0, false) == [1, 2]
    end
  end

  describe "3145: the Lopp, and what the people of Lightreach say" do
    setup %{id: id, zone: zone} do
      {:ok, plan} = Tracking.plan(3145)
      {:ok, id: id, zone: zone, lopp: plan}
    end

    test "every line has a speaker who stands by its node, one for each", %{
      zone: zone,
      lopp: plan
    } do
      assert length(plan.lines) == 26

      for {{at, creature, _ms}, lines} <-
            Enum.group_by(plan.lines, &{&1.at, &1.creature_id, &1.ms}) do
        there = creatures_of(zone, creature, at, Tracking.hearing())

        assert length(there) > Enum.max(Enum.map(lines, & &1.nth)),
               "#{creature} at #{inspect(at)}"
      end
    end

    test "the nearest says it, once for two who run one after the other; a dead one is silent", %{
      id: id,
      zone: zone,
      lopp: plan
    } do
      line = hd(plan.lines)
      says = fn -> Enum.count(actions(zone), &match?({_, {:say, _, {:text_id, 493_342}}}, &1)) end
      first = lopp_run(zone, id, plan)
      second = lopp_run(zone, id + 1, plan)

      timer(zone, {:line, first, 1, 0})
      timer(zone, {:line, second, 2, 0})
      assert says.() == 1

      nearest =
        zone
        |> creatures_of(line.creature_id, line.at, Tracking.hearing())
        |> Enum.min_by(&distance(&1.entity.position, line.at))

      guid = nearest.entity.guid
      assert Enum.any?(actions(zone), &match?({_, {:say, ^guid, {:text_id, 493_342}}}, &1))

      velio = Enum.find_index(plan.lines, &(&1.text_id == 489_693))
      [unit] = creatures_of(zone, 31_830, Enum.at(plan.lines, velio).at, Tracking.hearing())
      Instance.update_creature(zone, unit.entity.guid, &put_in(&1.ai.state, :dead))
      timer(zone, {:line, first, 1, velio})
      refute Enum.any?(actions(zone), &match?({_, {:say, _, {:text_id, 489_693}}}, &1))
      assert script_errors(zone) == []
    end

    # What a start arms, by the script's log: nothing here is fired by hand.
    test "a start arms the way, the window, every cloud and every line at its own time", %{
      id: id,
      zone: zone,
      lopp: plan
    } do
      guid = lopp_run(zone, id, plan)

      armed =
        for {_, {:timer, name, ms}} <- actions(zone), is_tuple(name), into: %{}, do: {name, ms}

      assert plan.hold_ms == 3_900
      assert armed[{:leg, guid, 1, 0}] == 3_900
      assert armed[{:panel, guid, 1}] == 4_200
      assert armed[{:arrived, guid, 1}] == 3_900 + plan.fly_ms

      for cloud <- plan.clouds,
          do: assert(armed[{:cloud, guid, 1, cloud.node}] == 3_900 + cloud.ms)

      lines = for {{:line, ^guid, 1, i}, ms} <- armed, into: %{}, do: {i, ms}
      assert map_size(lines) == 26
      at = fn text_id -> lines[Enum.find_index(plan.lines, &(&1.text_id == text_id))] end
      assert at.(489_708) == at.(489_693) + 2_500

      timer(zone, {:panel, guid, 1})
      reader = PacketReader.new(await_packet(:server_story_panel_custom_show))
      assert {:ok, 486_595, _} = PacketReader.read_uint32(reader)
    end

    test "each of the two Templars at the bridge, and who speaks in the manor", %{
      id: id,
      zone: zone,
      lopp: plan
    } do
      # The servant who walks stands beside the table, where the way it goes ends.
      [walker] =
        for unit <- creatures_of(zone, 32_406, {-2_459.0, -780.0, -3_570.0}, 80.0),
            unit.ai.patrol_enabled,
            do: unit

      Instance.update_creature(zone, walker.entity.guid, fn c ->
        %{c | ai: BezgelorCore.AI.under_way(c.ai, System.monotonic_time(:millisecond) - 60_000)}
      end)

      guid = lopp_run(zone, id, plan)

      for {line, i} <- Enum.with_index(plan.lines),
          line.text_id in [493_342, 489_251, 489_250],
          do: timer(zone, {:line, guid, 1, i})

      place = fn unit ->
        {x, _y, z} = :sys.get_state(via(zone)).zone_creatures.creatures[unit].spawn_position
        {round(x), round(z)}
      end

      said = fn id ->
        for {_, {:say, unit, {:text_id, ^id}}} <- actions(zone), uniq: true, do: place.(unit)
      end

      assert length(said.(493_342)) == 2
      assert said.(489_251) == [{-2_459, -3_577}]
      assert {-2_453, -3_562} in said.(489_250) and length(said.(489_250)) == 2
      refute {-2_459, -3_577} in said.(489_250)
      refute place.(walker.entity.guid) in (said.(489_251) ++ said.(489_250))
    end

    test "the Lopp speaks at Start, at each cloud but never the same twice running, and at the end",
         %{
           id: id,
           zone: zone,
           lopp: plan
         } do
      guid = lopp_run(zone, id, plan)

      said = fn ->
        for {_, {:say, {:spawned, {:traveler, ^guid, 1}}, {:line, id}}} <- actions(zone), do: id
      end

      assert eventually(fn -> said.() == [486_553] end, 1_000)

      # (Read one by one: the log holds 100 actions.)
      at_clouds =
        for cloud <- plan.clouds do
          timer(zone, {:cloud, guid, 1, cloud.node})
          List.last(said.())
        end

      assert length(at_clouds) == 25
      assert Enum.all?(at_clouds, &(&1 in plan.says.clouds))
      refute at_clouds |> Enum.chunk_every(2, 1, :discard) |> Enum.any?(fn [a, b] -> a == b end)

      # The last words come before the wait. (Held, so that the second between them does not run by itself.)
      hold_look(zone)
      timer(zone, {:arrived, guid, 1})
      assert List.last(said.()) == 487_411
      assert armed?(zone, {:there, guid, 1}, 1_000)
      refute script_state(zone, "PathTracking").runs[guid].waiting?
      timer(zone, {:there, guid, 1})
      await_packet(@waiting)
      assert armed?(zone, {:over, guid, 1}, 10_000)
    end

    test "a player who is there hears the last words, then has done the mission", %{
      id: id,
      zone: zone,
      lopp: plan
    } do
      guid = lopp_run(zone, id, plan)
      hold_look(zone)

      for cloud <- Enum.take(plan.clouds, plan.needed) do
        Instance.player_moved(zone, guid, cloud.at, nil)
        timer(zone, {:cloud, guid, 1, cloud.node})
        trigger(zone, "PathTracking", :on_timer, [:tick, nil])
      end

      at_end(zone, guid, plan)
      timer(zone, {:arrived, guid, 1})
      timer(zone, :look)
      assert %{waiting?: false, count: 6} = script_state(zone, "PathTracking").runs[guid]
      refute done?(id, 3145)

      timer(zone, {:there, guid, 1})
      assert eventually(fn -> done?(id, 3145) end, 3_000)
      assert script_state(zone, "PathTracking").runs == %{}
      refute_received {:sent, @waiting, _, _}
    end

    # Its way leads 400 m from the start and ends there again.
    test "the Lopp stays in the view of a player who keeps beside it, all the way", %{lopp: plan} do
      [%{points: points, speed: speed}] = plan.legs

      {{:ok, lopp}, cs} =
        Creatures.spawn_dynamic(Creatures.new(@world), %{
          creature_id: plan.creature_id,
          position: Tuple.to_list(plan.start)
        })

      cs = Creatures.update(cs, lopp, &CreatureCombat.script_path(&1, points, speed, 0))
      known = MapSet.new([lopp])

      for second <- 0..div(plan.fly_ms, 1_000) do
        now = second * 1_000
        beside = CreatureCombat.current_position(cs.creatures[lopp], now)

        assert {second, {[], []}} ==
                 {second,
                  Creatures.view_diff_index(cs, beside, 200.0, 220.0, known, MapSet.new(), now)}
      end
    end

    test "two lines are bubbles only", %{id: id, zone: zone, lopp: plan} do
      assert for(line <- plan.lines, line.bubble?, do: line.text_id) == [
               489_594,
               489_595,
               493_358
             ]

      guid = lopp_run(zone, id, plan)
      timer(zone, {:line, guid, 1, Enum.find_index(plan.lines, &(&1.text_id == 489_594))})
      assert Enum.any?(actions(zone), &match?({_, {:say, _, {:line, 489_594}}}, &1))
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

  defp join(zone, id, position, path \\ 3, episode_zone \\ @episode_zone) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [
        level: 13,
        faction_id: 166,
        race: 13,
        active_path: path,
        world_zone_id: episode_zone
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

  defp lopp_run(zone, id, plan) do
    guid = join(zone, id, plan.place, 3, 37)
    await_packet(@entered, 5_000)
    Instance.path_mission(zone, guid, {:start_tracking, plan.power_map_id})
    await_packet(@started, 5_000)
    guid
  end

  defp power_map(payload),
    do: payload |> PacketReader.new() |> PacketReader.read_bits(14) |> elem(1)

  defp at_end(zone, guid, plan), do: Instance.player_moved(zone, guid, finish(plan), nil)

  defp finish(mission) when is_integer(mission),
    do: mission |> Tracking.plan() |> elem(1) |> finish()

  defp finish(plan), do: List.last(List.last(plan.legs).points)
  defp place(mission), do: (mission |> Tracking.plan() |> elem(1)).place

  defp progress(id),
    do:
      Map.get(MemoryStore.dump(id).missions, @mission) ||
        BezgelorWorld.Path.Missions.new(BezgelorData.Paths.mission(@mission))

  defp done?(id, mission),
    do: match?(%{completed: true}, Map.get(MemoryStore.dump(id).missions, mission))

  defp armed?(zone, name, ms),
    do: Enum.any?(actions(zone), &match?({_, {:timer, ^name, ^ms}}, &1))

  defp timer(zone, name), do: trigger(zone, "PathTracking", :on_timer, [name, nil])
  defp travelers(zone), do: units(zone, @traveler)

  defp units(zone, creature_id),
    do: creatures_of(zone, creature_id, {-4_490.0, -800.0, -1_765.0}, 400.0)

  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  # Does the prerequisite, or one it names (11), read the state (155) of a mission of type 18?
  defp tracking_state?(id) do
    {:ok, row} = Store.get_prerequisite(id)

    Enum.any?(0..2, fn i ->
      object = Map.get(row, :"objectId#{i}", 0)

      case Map.get(row, :"prerequisiteTypeId#{i}", 0) do
        155 -> match?(%{pathMissionTypeEnum: 18}, BezgelorData.Paths.mission(object))
        11 -> tracking_state?(object)
        _ -> false
      end
    end)
  end

  defp via({world, instance}), do: Instance.via_tuple(world, instance)

  defp info(zone, guid),
    do: :sys.get_state(Instance.via_tuple(elem(zone, 0), elem(zone, 1))).player_info[guid]

  defp gated?(zone, guid, unit), do: unit.entity.guid in (info(zone, guid)[:gated_units] || [])
  defp seen?(zone, guid, unit), do: not gated?(zone, guid, unit)

  defp has?(zone, guid, spell),
    do: Enum.any?(Instance.spell_state(zone, guid)[:auras] || [], &(&1.spell4_id == spell))

  defp way(points),
    do: points |> Enum.chunk_every(2, 1, :discard) |> Enum.sum_by(fn [a, b] -> distance(a, b) end)

  defp under({x, y, z}, metres), do: {x, y - metres, z}
  defp away({x, y, z}, metres), do: {x + metres, y, z}
  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)
end
