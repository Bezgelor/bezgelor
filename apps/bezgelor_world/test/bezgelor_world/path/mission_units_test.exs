defmodule BezgelorWorld.Path.MissionUnitsTest do
  @moduledoc """
  The units a path mission needs stand in the world: as many as it counts, and a beacon for each faction.

    * Report 3533 (#3057): "RESCUE OP: Buried Treasure Seekers" (2303) counts six Lopp Burrows and the capture has five.
      The same gap was in the cages of "Exotic Extraterrestrials" (1563, 1676), the Meteor Mashers of "Meteor
      Demolisher" (1533, 1603), the album of "Lingering Night" (1851) and the panels of "Ikthian Probe Data" (3162).
    * 57 Soldier missions of both factions have a beacon for each, shown to that faction only
      (`BezgelorWorld.Zone.VisibilityGates`). The world data has one of the two.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Paths, Store}
  alias BezgelorProtocol.Packets.World.{ServerEntityStandState, ServerPathSoldierHoldoutStatus}
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.{Creatures, SpawnOverlap, VisibilityGates}

  @worlds [22, 51, 426, 870, 990, 1061, 1387, 1421, 1634, 2979]
  @dominion 166
  @exile 167

  # Assassinate, Demolition, Rescue, SWAT; a holdout.
  @beacon_types [0, 4, 5, 6, 7]

  setup_all do
    worlds =
      Map.new(@worlds, fn world ->
        {:ok, defs, _designed} = Creatures.world_spawn_defs(world)
        {kept, _dropped} = SpawnOverlap.reject_overlapping(defs, Creatures.variant_lookup(defs))
        {world, Enum.group_by(kept, & &1.creature_id)}
      end)

    %{worlds: worlds}
  end

  defp world_of(mission) do
    case Store.get_world_location(mission.worldLocation2Id00) do
      {:ok, %{worldId: world}} -> world
      _ -> nil
    end
  end

  defp placed(worlds, world, creatures),
    do: Enum.flat_map(creatures, &Map.get(worlds[world], &1, []))

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  defp missions, do: Store.list(:path_missions)

  # The square metres of the archive's sightings (x and z cut toward zero), by `{world, Creature2}`.
  @sightings %{
    # Lopp Burrow, Datacube creatures 7214 and 29085
    {22, 39_625} => [
      {3438, -4695},
      {3229, -4902},
      {3407, -4704},
      {3444, -4718},
      {3373, -4986},
      {3355, -4865},
      {3323, -4916},
      {3389, -4927}
    ],
    # Photo Album, 7968
    {51, 34_284} => [{3657, -2702}],
    # Ikthian Data Panel, 6231 and 30355
    {22, 53_122} => [
      {-615, -3634},
      {-623, -3579},
      {-787, -3562},
      {-742, -3518},
      {-838, -3516},
      {-597, -3406},
      {-836, -3597}
    ],
    # Meteor Masher, 15957
    {1421, 28_729} => [
      {3862, -5663},
      {3924, -5663},
      {3966, -5709},
      {3876, -5660},
      {3944, -5672},
      {3976, -5729}
    ],
    # Dustrunner Transit Cage, 3639
    {1421, 28_868} => [
      {3298, -5700},
      {3343, -5709},
      {3305, -5762},
      {3351, -5719},
      {3282, -5709},
      {3295, -5753},
      {3300, -5690},
      {3319, -5714}
    ]
  }

  test "the units of these missions stand on the archive's places", %{worlds: worlds} do
    for {{world, creature}, seen} <- @sightings do
      places =
        for %{position: [x, _y, z]} <- placed(worlds, world, [creature]), do: {trunc(x), trunc(z)}

      assert Enum.sort(places) == Enum.sort(seen), "creature #{creature} of world #{world}"
    end
  end

  test "an activation mission has as many units as it counts", %{worlds: worlds} do
    short =
      for mission <- missions(),
          world = world_of(mission),
          is_map_key(worlds, world),
          {kind, target} when kind in [:activate, :activate_checklist] <- [
            Missions.driver(mission)
          ],
          creatures =
            Enum.uniq([
              Map.get(target, :creature2Id, 0)
              | Paths.target_group_creatures(target.targetGroupId)
            ]) -- [0],
          units = length(placed(worlds, world, creatures)),
          units < Missions.needed(target),
          do: {mission.id, units, Missions.needed(target)}

    assert short == []
  end

  # "DEMOLITION: Transistor Tampering" (2240) and "Transistor Tamperin'" (2450), Southern Grimvault: "Overload the
  # Transistors". Their target group lists unit name ids, an Arkship Elevator's and a deleted creature's.
  test "the Eldan Transistors around each cannon are the targets of its mission", %{
    worlds: worlds
  } do
    for {mission, creatures} <- [
          {2240, [41_700 | Enum.to_list(48_338..48_344)]},
          {2450, Enum.to_list(48_546..48_553)}
        ] do
      {:activate, target} = Missions.driver(Paths.mission(mission))
      assert Enum.sort(Paths.target_group_creatures(target.targetGroupId)) == creatures
      assert length(placed(worlds, 1061, creatures)) == 8
    end

    assert placed(worlds, 1061, [48_760]) == []
  end

  # "Strained Eggs" (3245, The Defile): two of its three markers are in the air, on top of a buzzbing hive.
  test "the Strain Spawners stand on the ground the captured units near them stand on (#3908)", %{worlds: worlds} do
    spawners = placed(worlds, 1061, [56_613])
    assert length(spawners) == 4

    others = for {creature, units} <- worlds[1061], creature != 56_613, %{position: [_, _, _]} = unit <- units, do: unit

    for %{position: [x, y, z]} <- spawners do
      near =
        for %{position: [a, height, c]} <- others, :math.sqrt((a - x) ** 2 + (c - z) ** 2) <= 20.0, do: abs(height - y)

      assert near != [], "nothing stands near the spawner at #{x}, #{y}, #{z}"
      assert Enum.min(near) < 3.0, "the spawner at #{x}, #{y}, #{z} is #{Enum.min(near)} m from the height of its neighbours"
    end
  end

  test "the added cages and data panels stand in place of the map's own props", %{worlds: worlds} do
    for {world, creature, count} <- [{1421, 28_868, 8}, {22, 53_122, 7}] do
      units = placed(worlds, world, [creature])
      props = for unit <- units, do: unit[:active_prop_id]
      assert length(props) == count
      assert Enum.all?(props, &(is_integer(&1) and &1 > 0)), inspect(props)
      assert props == Enum.uniq(props)
    end
  end

  test "a Soldier mission with a beacon placed has one for every faction that plays it", %{
    worlds: worlds
  } do
    # pathMissionFactionEnum: 0 both, 1 the Exiles, 2 the Dominion.
    players = %{0 => [@dominion, @exile], 1 => [@exile], 2 => [@dominion]}

    without =
      for %{pathTypeEnum: 0} = mission <- missions(),
          world = world_of(mission),
          is_map_key(worlds, world),
          %{beacons: beacons} <- [Paths.soldier_mission(mission.id) || Paths.holdout(mission.id)],
          standing = Enum.filter(beacons, &(placed(worlds, world, [&1]) != [])),
          standing != [],
          faction <- players[mission.pathMissionFactionEnum],
          limited = VisibilityGates.faction_limited(%{creatures: units(standing)}),
          MapSet.size(VisibilityGates.faction_hidden(limited, faction)) == length(standing),
          do: {mission.id, faction}

    assert without == []
  end

  test "the burrows, the boss and the beacons of Burrowed Menace (1570, 1572) stand nowhere but where their holdout has them (#3920)", %{
    worlds: worlds
  } do
    assert placed(worlds, 1421, [30_053, 44_497]) == []

    for mission <- [1570, 1572], %{beacons: beacons, location: %{position: {x, _, z}}} = Paths.holdout(mission) do
      standing = placed(worlds, 1421, beacons)
      assert standing != []

      for unit <- standing do
        [a, _, c] = unit.position
        assert :math.sqrt((x - a) ** 2 + (z - c) ** 2) < 5.0
      end
    end
  end

  # Units as the zone holds them, by unit id.
  defp units(creature_ids) do
    for {id, i} <- Enum.with_index(creature_ids, 1),
        into: %{},
        do: {i, %{entity: %{creature_id: id}}}
  end

  describe "a Soldier mission of both factions" do
    # `{mission, world, the Dominion's beacon, the Exiles' beacon}` of each mission with such a pair.
    defp beacon_pairs(worlds) do
      for %{pathTypeEnum: 0, pathMissionTypeEnum: type} = mission <- missions(),
          type in @beacon_types,
          world = world_of(mission),
          is_map_key(worlds, world),
          %{beacons: [_, _] = beacons} <- [
            Paths.soldier_mission(mission.id) || Paths.holdout(mission.id)
          ],
          %{18 => dominion, 19 => exile} <- [Map.new(beacons, &{visibility(&1), &1})],
          do: {mission.id, world, dominion, exile}
    end

    defp visibility(creature) do
      {:ok, row} = Store.get_creature_full(creature)
      row.prerequisiteIdVisibility
    end

    test "has the beacon of each faction, on one spot", %{worlds: worlds} do
      pairs = beacon_pairs(worlds)
      assert length(pairs) >= 57
      assert {2303, 22, 39_497, 39_496} in pairs

      for {mission, world, dominion, exile} <- pairs,
          ds = placed(worlds, world, [dominion]),
          es = placed(worlds, world, [exile]) do
        assert [[d], [e]] = [ds, es], "mission #{mission}: beacons #{dominion} and #{exile}"
        assert dist(d.position, e.position) < 0.01, "mission #{mission}"
        assert dist(d.rotation, e.rotation) < 0.001, "mission #{mission}"
      end
    end

    test "the same holdout reports each Soldier's own beacon when they join" do
      plan = Paths.holdout(3077)
      creatures = units(plan.beacons)
      limited = VisibilityGates.faction_limited(%{creatures: creatures})
      assert MapSet.new(Map.values(limited)) == MapSet.new([@dominion, @exile])

      z = %{
        zone_creatures: %{creatures: creatures},
        faction_limited: limited,
        # A zone keeps the player's character as the schema's struct, which has no `[]`.
        player_info: Map.new(limited, fn {id, f} -> {100 + id, %{character: %BezgelorDb.Schema.Character{faction_id: f}}} end)
      }

      state = %{
        done: false,
        mission: 3077,
        participants: MapSet.new(),
        plan: plan,
        wave: 0,
        mode: :initial_delay,
        started_at: 0
      }

      for start <- Map.keys(limited), expected <- Map.keys(limited) do
        player = 100 + expected
        ctx = %BezgelorWorld.Script.Context{z: z, args: %{beacon: start}, state: state, now: 0}

        # Their own beacon unfolds, and their mission has begun.
        assert {[
                  {:packet, ^player, %ServerPathSoldierHoldoutStatus{unit_id: ^expected}},
                  {:path_mission, ^player, 3077, :start},
                  {:packet, ^player, %ServerEntityStandState{unit_id: ^expected, stand_state: 3}}
                ], joined} = BezgelorWorld.Scripts.PathHoldout.on_signal({:join, player}, nil, ctx)

        assert joined.participants == MapSet.new([player])

        # Pressed again, the status alone.
        assert [{:packet, ^player, %ServerPathSoldierHoldoutStatus{unit_id: ^expected}}] =
                 BezgelorWorld.Scripts.PathHoldout.on_signal({:join, player}, nil, %{ctx | state: joined})
      end
    end

    test "a Soldier who leaves the area has the box again, the one who stays keeps the standard" do
      plan = Paths.holdout(3077)
      here = {0.0, 0.0, 0.0}
      limited = VisibilityGates.faction_limited(%{creatures: units(plan.beacons)})
      [{stays_at, stays}, {leaves_at, leaves}] = for {id, f} <- limited, do: {id, {100 + id, f}}
      {stayer, _} = stays
      {leaver, _} = leaves

      z = %{
        zone_creatures: %{creatures: units(plan.beacons)},
        faction_limited: limited,
        player_info:
          Map.new([stays, leaves], fn {guid, f} -> {guid, %{character: %BezgelorDb.Schema.Character{faction_id: f}}} end),
        entities: %{
          stayer => %BezgelorCore.Entity{guid: stayer, type: :player, position: here, health: 100},
          leaver => %BezgelorCore.Entity{guid: leaver, type: :player, position: {500.0, 0.0, 0.0}, health: 100}
        }
      }

      args = %{mission_id: 3077, plan: plan, participants: [stayer, leaver], position: here, beacon: stays_at}
      ctx = %BezgelorWorld.Script.Context{z: z, args: args, state: nil, now: 0}
      {started, state} = BezgelorWorld.Scripts.PathHoldout.on_load(ctx)
      assert looks(started) == Enum.sort([{stayer, stays_at, 3}, {leaver, leaves_at, 3}])

      {actions, state} = BezgelorWorld.Scripts.PathHoldout.on_timer(:area, nil, %{ctx | state: state})
      assert looks(actions) == [{leaver, leaves_at, 4}]
      assert state.participants == MapSet.new([stayer])
    end

    defp looks(actions),
      do: Enum.sort(for {:packet, guid, %ServerEntityStandState{} = p} <- actions, do: {guid, p.unit_id, p.stand_state})

    test "shows a player their own faction's beacon only", %{worlds: worlds} do
      for {world, pairs} <- Enum.group_by(beacon_pairs(worlds), &elem(&1, 1)) do
        creatures =
          worlds[world] |> Map.values() |> List.flatten() |> Enum.map(& &1.creature_id) |> units()

        limited = VisibilityGates.faction_limited(%{creatures: creatures})

        hidden = fn faction ->
          MapSet.new(
            VisibilityGates.faction_hidden(limited, faction),
            &creatures[&1].entity.creature_id
          )
        end

        for {mission, _world, dominion, exile} <- pairs do
          assert exile in hidden.(@dominion) and dominion not in hidden.(@dominion),
                 "mission #{mission}"

          assert dominion in hidden.(@exile) and exile not in hidden.(@exile),
                 "mission #{mission}"
        end
      end
    end
  end
end
