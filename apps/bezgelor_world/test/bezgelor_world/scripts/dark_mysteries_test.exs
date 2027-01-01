defmodule BezgelorWorld.Scripts.DarkMysteriesTest do
  @moduledoc """
  Player report 4116: in Exo-Lab A37 (Deradune) the Platform Control Panel (26651) of the Explorer mission
  "EXPLORATION: Dark Mysteries" (1304) brings no platforms, so nobody gets to its door, the Eldan Teleport Panel
  (26475) on the ledge above, which led nowhere either. What the mission does is read from a retail recording
  (youtu.be/kHUNJJkbwxg); see the moduledocs of the two scripts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.ObjectiveTeleports
  alias BezgelorWorld.Path.{Explorer, MemoryStore}
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Scripts.{DarkMysteries, SuspiciousLockbox}
  alias BezgelorWorld.Zone.PortalPads

  @mission 1304
  @panel 26_651
  @panel_at {-5139.775, -1148.92, 366.7993}
  @lift 35_050
  @square 26_648
  @hall {-5160.0, -1132.7, 411.0}
  @way_in 26_475
  @way_out 26_476
  @lockbox 30_056
  @protector 30_055
  @room {-5070.0, -1080.9, 425.5}

  setup context do
    if context[:lab], do: start_lab(), else: :ok
  end

  defp start_lab do
    id = 73_000 + System.unique_integer([:positive])
    for store <- [MemoryStore, BezgelorWorld.Quest.MemoryStore], do: store.reset(id)

    on_exit(fn ->
      for store <- [MemoryStore, BezgelorWorld.Quest.MemoryStore], do: store.reset(id)
    end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 803_000 + System.unique_integer([:positive]),
        scripts: [
          {:creature, [@panel], DarkMysteries, nil},
          {:creature, [@lockbox, @protector], SuspiciousLockbox, nil}
        ]
      )

    {:ok, id: id, zone: zone}
  end

  defp explorer(zone, id, at, path \\ 3) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        health: 1_000_000,
        character: [active_path: path, level: 13, faction_id: 166, world_zone_id: 483]
      )

    collect_packets(200)
    guid
  end

  defp unit(zone, creature, at) do
    assert [%{entity: %{guid: guid}} | _] = creatures_of(zone, creature, at, 60.0)
    guid
  end

  defp places(zone, creature),
    do:
      zone |> creatures_of(creature, @hall, 90.0) |> Enum.map(& &1.entity.position) |> Enum.sort()

  defp squares(patterns),
    do: Enum.sort(DarkMysteries.standing() ++ Enum.flat_map(patterns, &DarkMysteries.pattern/1))

  defp completed?(id),
    do: match?(%{missions: %{@mission => %{completed: true}}}, MemoryStore.dump(id))

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0, l.position1, l.position2}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  @tag :lab
  test "report 4116: the panel brings the lifts and the two patterns of platforms by turns", %{
    id: id,
    zone: zone
  } do
    guid = explorer(zone, id, {-5141.0, -1150.1, 368.0})
    assert places(zone, @square) == [] and places(zone, @lift) == []

    Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at), :cast, 1)
    Process.sleep(3_000)
    assert places(zone, @square) == [], "the panel's activation takes 4 s"
    assert eventually(fn -> places(zone, @square) == squares([0]) end, 2_500)

    # Both lifts rest 2 s at the bottom of their splines, then rise 14.3 m in 2.9 s.
    assert [north, south] = places(zone, @lift)
    assert distance(north, {-5122.45, -1147.0, 372.0}) < 0.1
    assert distance(south, {-5122.45, -1147.0, 450.0}) < 0.1

    # The next pattern forms after 6 s, and the first goes 1 s later (by the zone's own log).
    assert eventually(fn -> places(zone, @square) == squares([1]) end, 9_000)
    first = spawned_at(zone, 0)
    second = spawned_at(zone, 1)
    gone = logged_at(zone, &match?({:despawn, {:spawned, {:pattern, 0}}}, &1))
    assert_in_delta second - first, 6_000, 900
    assert_in_delta gone - second, 1_000, 700

    # A second use renews the time and brings no second set.
    %{until: until} = script_state(zone, "DarkMysteries")
    Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at), :cast, 2)
    assert eventually(fn -> script_state(zone, "DarkMysteries").until > until end, 6_000)
    assert eventually(fn -> places(zone, @square) == squares([2]) end, 9_000)
    assert length(places(zone, @lift)) == 2
    assert script_errors(zone) == []
  end

  defp spawned_at(zone, n),
    do: logged_at(zone, &match?({:spawn, @square, _, %{tag: {:pattern, ^n}}}, &1))

  defp logged_at(zone, which) do
    zone
    |> Instance.scripts(:log)
    |> Enum.reverse()
    |> Enum.find_value(&(which.(&1.action) && &1.at)) ||
      flunk("not in the zone's log")
  end

  @tag :lab
  test "another path's use of the panel brings nothing", %{id: id, zone: zone} do
    guid = explorer(zone, id, {-5141.0, -1150.1, 368.0}, 0)
    Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at), :cast, 1)
    Process.sleep(5_000)
    assert places(zone, @square) == [] and places(zone, @lift) == []
  end

  describe "the end of a run" do
    defp ctx(now, until), do: %Context{now: now, state: %{until: until}}

    test "comes 90 s after the last use, with everything taken away" do
      assert DarkMysteries.run_ms() == 90_000
      last = div(DarkMysteries.run_ms(), DarkMysteries.turn_ms())

      assert spawned = DarkMysteries.on_timer(:turn, last - 1, ctx(84_100, 90_000))
      assert Enum.any?(spawned, &match?({:spawn, @square, _, _}, &1))

      assert {actions, %{until: nil}} = DarkMysteries.on_timer(:turn, last, ctx(90_150, 90_000))
      assert {:cancel_timers} in actions

      for tag <- [:run, {:pattern, last - 1}, {:pattern, last - 2}],
          do: assert({:despawn, {:spawned, tag}} in actions)
    end

    test "leaves nothing behind: what a whole run spawns, it takes away" do
      player = %{path: 3, name: "Scripted"}
      {start, state} = DarkMysteries.on_activate(player, %{}, :activate, ctx(0, nil))
      assert play([{0, start}], state, MapSet.new()) == MapSet.new()
    end

    # Carries out the script's timers in order; returns the tags still standing at the end.
    defp play([], _state, tags), do: tags

    defp play([{now, actions} | later], state, tags) do
      tags =
        Enum.reduce(actions, tags, fn
          {:spawn, _, _, %{tag: tag}}, tags -> MapSet.put(tags, tag)
          {:despawn, {:spawned, tag}}, tags -> MapSet.delete(tags, tag)
          _, tags -> tags
        end)

      timers =
        for action <- actions, elem(action, 0) == :timer do
          case action do
            {:timer, name, ms} -> {now + ms, name, nil}
            {:timer, name, ms, data} -> {now + ms, name, data}
          end
        end

      pending =
        if {:cancel_timers} in actions, do: [], else: Enum.sort_by(later ++ timers, &elem(&1, 0))

      case pending do
        [] ->
          tags

        [{at, name, data} | rest] ->
          case DarkMysteries.on_timer(name, data, %Context{now: at, state: state}) do
            {actions, state} -> play([{at, actions} | rest], state, tags)
            actions -> play([{at, actions} | rest], state, tags)
          end
      end
    end

    test "a use while the platforms run gives the full time again" do
      player = %{path: 3, name: "Scripted"}

      assert {[], %{until: 130_000}} =
               DarkMysteries.on_activate(player, %{}, :activate, ctx(40_000, 90_000))
    end
  end

  test "a live zone runs the scripts on the panel, the lockbox and its Protectors" do
    for {unit, script} <- [
          {@panel, DarkMysteries},
          {@lockbox, SuspiciousLockbox},
          {@protector, SuspiciousLockbox}
        ],
        do: assert({script, nil} in BezgelorWorld.Script.Registry.lookup(:creature, unit))
  end

  test "the platforms lie as the recording shows them" do
    {actions, _} =
      DarkMysteries.on_activate(%{path: 3, name: "Scripted"}, %{}, :activate, ctx(0, nil))

    squares = for {:spawn, @square, _, opts} <- actions, do: opts
    assert length(squares) == 19
    # The figure's long side north and south; each forms with its model's own effect.
    assert Enum.all?(
             squares,
             &(&1.birth and abs(&1.yaw - :math.pi() / 2) < 1.0e-6 and &1.entity_type == 11)
           )

    for n <- [0, 1], {x, y, z} <- DarkMysteries.pattern(n) do
      assert y == -1132.7
      assert x > -5199.0 and x < -5128.0 and z > 379.0 and z < 443.0
    end

    # No square stands in both patterns, nor under one that stands all the time.
    all = DarkMysteries.standing() ++ DarkMysteries.pattern(0) ++ DarkMysteries.pattern(1)
    assert length(Enum.uniq(all)) == length(all)
    assert DarkMysteries.pattern(2) == DarkMysteries.pattern(0)

    # The lifts end beside the first squares, on the client's own splines.
    for {spline, z} <- [{10_568, 372.0}, {10_569, 450.0}] do
      {:ok, %{nodes: nodes}} = Store.get_spline(spline)
      top = List.last(nodes)
      assert_in_delta top.position2, z, 0.01

      assert Enum.any?(
               DarkMysteries.standing(),
               &(distance(&1, {top.position0, top.position1, top.position2}) < 9.5)
             )
    end
  end

  describe "the door" do
    @tag :lab
    test "the panel on the ledge leads into the secret room; the mission is done there", %{
      id: id,
      zone: zone
    } do
      at = {-5229.0, -1128.0, 386.8}
      guid = explorer(zone, id, at)

      Instance.activate_unit(zone, guid, unit(zone, @way_in, at), :plain, 0)
      assert_receive {:teleport_to, to}, 5_000
      assert distance(to.position, marker(19_747)) < 0.5
      Process.sleep(300)
      refute completed?(id)

      # The arrival does not end it, nor a turn on the pad: the first steps in the room do.
      {x, y, z} = to.position
      Instance.path(zone, guid, {:zone, 1334})

      for dx <- [0.0, 0.0, 3.0],
          do: Instance.player_moved(zone, guid, {x + dx, y, z}, {0.0, 0.0, 0.0})

      Process.sleep(500)
      refute completed?(id)

      Instance.player_moved(
        zone,
        guid,
        {x + Explorer.door_walk(1304) + 1.0, y, z},
        {0.0, 0.0, 0.0}
      )

      assert eventually(fn -> completed?(id) end, 3_000)
    end

    @tag :lab
    test "leaving the zone behind the door before that leaves the mission open", %{
      id: id,
      zone: zone
    } do
      at = {-5088.0, -1078.8, 425.5}
      guid = explorer(zone, id, at)
      Instance.path(zone, guid, {:zone, 1334})
      Instance.player_moved(zone, guid, at, {0.0, 0.0, 0.0})
      Instance.path(zone, guid, {:zone, 2878})
      Instance.player_moved(zone, guid, {-5060.0, -1081.0, 425.5}, {0.0, 0.0, 0.0})
      Process.sleep(500)
      refute completed?(id)
    end

    @tag :lab
    test "the panel in the room leads back to the ledge", %{id: id, zone: zone} do
      at = {-5097.0, -1080.9, 425.5}
      guid = explorer(zone, id, at)
      Instance.activate_unit(zone, guid, unit(zone, @way_out, at), :plain, 0)
      assert_receive {:teleport_to, to}, 5_000
      assert distance(to.position, marker(19_748)) < 0.5
    end

    test "is used by a press, not by walking into it" do
      for unit <- [@way_in, @way_out] do
        assert %{pressed: true} = ObjectiveTeleports.exit_unit(unit, nil)
        refute PortalPads.walk_in_door?(unit)
      end
    end
  end

  describe "door missions without a target" do
    # The server's own reading of where a player lands: from the entrance's zone to the zone inside.
    @tag :terrain
    test "a landing behind the entrance is in the inside zone" do
      for row <- doors(),
          %{activate: [], kill: [], entrance: entrances} <- [Explorer.door_targets(row)],
          row.id != 1130,
          entrance <- entrances,
          %{to: to} <- [ObjectiveTeleports.exit_unit(entrance, nil)],
          BezgelorData.ZoneMap.available?(to.world_id) do
        outside = %{
          session_data: %{
            world_id: to.world_id,
            entity: %{position: to.position},
            zone_id: 0,
            character_name: "Tester"
          }
        }

        zone = BezgelorProtocol.WorldZone.moved(outside, to.position).session_data.zone_id

        assert Explorer.door_inside?(row, zone),
               "mission #{row.id}: the server puts the landing in zone #{zone}"
      end
    end

    defp doors do
      for row <- Store.list(:path_missions), row.pathMissionTypeEnum == 12, do: row
    end

    test "every destination the server has for an entrance lies in the door's inside zone" do
      landings =
        for row <- doors(),
            %{activate: [], kill: [], entrance: entrances} <- [Explorer.door_targets(row)],
            entrance <- entrances,
            %{to: to} <- [ObjectiveTeleports.exit_unit(entrance, nil)] do
          assert Explorer.door_inside?(row, to.world_zone),
                 "mission #{row.id}, entrance #{entrance}"

          refute Explorer.door_by_entrance?(row, entrance)
          row.id
        end

      assert Enum.uniq(landings) |> Enum.sort() == [
               694,
               788,
               884,
               1130,
               1131,
               1167,
               1304,
               1335,
               1344,
               3044
             ]
    end

    test "a door with a target is not done by coming in; a floor that opens in place is done by its use" do
      door = Map.new(doors(), &{&1.id, &1})
      refute Explorer.door_inside?(door[789], 1113)
      assert Explorer.door_by_entrance?(door[789], 57_037)
      assert Explorer.door_by_entrance?(door[897], 23_717)
      assert Explorer.door_inside?(door[897], 1321)
      refute Explorer.door_inside?(door[@mission], 2878)

      # Doors whose "inside" zone is the open country they stand in.
      for {mission, zone} <- [{1339, 1318}, {1759, 312}, {2299, 2048}, {2299, 2054}],
          do: refute(Explorer.door_inside?(door[mission], zone))

      # Caves whose only marker lies in the cave.
      for {mission, zone} <- [{704, 1362}, {1688, 1612}],
          do: assert(Explorer.door_inside?(door[mission], zone))
    end
  end

  @tag :lab
  test "the Protectors stand still until the lockbox is opened, then all four attack", %{
    id: id,
    zone: zone
  } do
    guid = explorer(zone, id, @room)

    fighting = fn ->
      Enum.count(creatures_of(zone, @protector, @room, 60.0), &(&1.ai.state == :combat))
    end

    assert length(creatures_of(zone, @protector, @room, 60.0)) == 4
    Instance.player_moved(zone, guid, {-5058.0, -1081.0, 440.5}, {0.0, 0.0, 0.0})
    Process.sleep(1_500)
    assert fighting.() == 0

    Instance.player_moved(zone, guid, {-5065.0, -1081.0, 425.5}, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, unit(zone, @lockbox, @room), :cast, 1)
    assert eventually(fn -> fighting.() == 4 end, 4_000)
    assert script_errors(zone) == []
  end

  @tag :lab
  test "a Protector that was killed stands still again when it is back", %{id: id, zone: zone} do
    guid = explorer(zone, id, @room)
    protector = unit(zone, @protector, @room)
    assert %{script_flags: %{passive: true}} = Instance.get_creature(zone, protector)

    # (a fight first: it is what takes the flag off)
    damage(zone, protector, guid, 1)

    assert eventually(
             fn -> Instance.get_creature(zone, protector)[:script_flags] == nil end,
             3_000
           )

    damage(zone, protector, guid, 10_000_000)
    assert eventually(fn -> Instance.get_creature(zone, protector).ai.state == :dead end, 3_000)

    assert eventually(
             fn ->
               match?(%{passive: true}, Instance.get_creature(zone, protector)[:script_flags])
             end,
             1_000
           )

    send(
      zone |> then(fn {w, i} -> Instance.via_tuple(w, i) end) |> GenServer.whereis(),
      {:respawn_creature, protector}
    )

    assert eventually(fn -> Instance.get_creature(zone, protector).ai.state == :idle end, 3_000)
    assert %{script_flags: %{passive: true}} = Instance.get_creature(zone, protector)
  end
end
