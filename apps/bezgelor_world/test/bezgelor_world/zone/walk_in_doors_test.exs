defmodule BezgelorWorld.Zone.WalkInDoorsTest do
  @moduledoc """
  Doors the client offers no press for (issue 922).

  Reports 2491 and 2640 (1.2.2, "Top Tier Taste", 5973): the Necrohive Entrance at Protostar Honeyworks (Creature2
  26655) still did nothing, with the exit unit of reports 1732 and 1967 in the build. The server would move the
  player on a press (explorer_prompt_doors_test.exs), but the client never sends one. It offers "Interact" on a
  unit with no activate spell only when the unit's `prerequisiteIdAnimState` names a prerequisite that holds
  (WildStar64.exe 1.7.8.16042, 0x140479560), or a quest objective asks for the unit. The Necrohive Entrance and
  the door inside (26672) have neither; the Prosperity Caverns 'Tunnel' (45987) has prerequisite 1050 and works.

  So such a door is used by walking into it, as the portals the client offers no click for are
  (`BezgelorWorld.Zone.PortalPads`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Instances, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp start(id, at, world \\ 22) do
    zone = start_zone(world_id: world, instance_id: 820_000 + System.unique_integer([:positive]))

    MemoryStore.save_quest(id, %{
      id: 5973,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 20], health: 1_000_000)

    collect_packets(200)
    {zone, guid}
  end

  defp walk(zone, guid, points) do
    for p <- points, do: Instance.player_moved(zone, guid, p, nil)
    _ = Instance.info(zone)
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 10.0)
    creature.entity.guid
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  # What the player's connection does with `{:use_portal, unit}`.
  defp use_portal(zone, unit, at) do
    {world, instance} = zone

    session = %{
      character_name: "Walker",
      character: %{level: 20, faction_id: 166},
      entity: %{position: at},
      world_id: world,
      zone_id: world,
      instance_id: instance
    }

    Instances.portal_interact(%{session_data: session}, unit)
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # {name, unit, where it stands, the WorldLocation2 it leads to}
  @doors [
    {"into the Necrohive", 26_655, {-1315.078, -895.669, -2041.118}, 31_963},
    {"out of the Necrohive", 26_672, {-1217.0, -1014.1, -2073.3}, 31_587}
  ]

  for {name, creature, at, to} <- @doors do
    test "reports 2491 and 2640: walking up to the door takes the player #{name}", %{id: id} do
      {x, y, z} = unquote(Macro.escape(at))
      {zone, guid} = start(id, {x - 12.0, y, z})
      door = unit(zone, unquote(creature), {x, y, z})

      walk(zone, guid, [{x - 12.0, y, z}, {x - 8.0, y, z}])
      refute_receive {:connection_message, {:use_portal, _}}, 300

      # 1.0 m from it, where the player of one report stood.
      walk(zone, guid, [{x - 1.0, y, z}])
      assert_receive {:connection_message, {:use_portal, ^door}}, 3_000

      assert {[], _} = use_portal(zone, door, {x - 1.0, y, z})
      assert_receive {:teleport_to, location}, 1_000
      assert location.world_id == 22
      assert distance(location.position, marker(unquote(to))) < 0.5
    end

    test "a player who arrives beside the door (#{creature}) stays until they leave it and come back",
         %{id: id} do
      {x, y, z} = unquote(Macro.escape(at))
      {zone, guid} = start(id, {x - 1.0, y, z})
      _ = unit(zone, unquote(creature), {x, y, z})

      walk(zone, guid, [{x - 1.0, y, z}, {x - 0.5, y, z}, {x - 2.0, y, z}])
      refute_receive {:connection_message, {:use_portal, _}}, 500
    end
  end

  # {name, the entrance, the WorldLocation2 inside, the unit inside, the WorldLocation2 outside}
  @explorer_doors [
    {"the Groundswell Tunnels by Tempest Refuge", 57_037, 15_617, 21_149, 15_612},
    {"the Groundswell Tunnels by Windward Notch", 57_048, 15_616, 21_150, 15_613},
    {"the Abandoned Cache by its door", 21_165, 15_674, 22_186, 32_138},
    {"the Abandoned Cache by its hatch", 21_912, 20_729, 21_201, 32_139},
    {"Cragshank Passage", 23_183, 20_734, 58_899, 16_773},
    {"Cragshank Passage by its air vents", 23_182, 16_772, 58_875, 16_770},
    {"Protostar Deep Storage", 26_599, 47_446, 38_678, 30_768}
  ]

  for {name, entrance, inside, way_out, outside} <- @explorer_doors do
    test "issues 1090 and 2711: the Explorer door into #{name} leads in and back out" do
      for {unit, to} <- [{unquote(entrance), unquote(inside)}, {unquote(way_out), unquote(outside)}] do
        assert %{to: %{position: position}} = ObjectiveTeleports.exit_unit(unit, nil)
        assert distance(position, marker(to)) < 0.5
      end
    end
  end

  # The Deadrock Prison hatch's way out (inside unit 58899) lands on WorldLocation2 16773, the open ground beside the
  # shut door prop that the row's surface marker 32391 lies on, more than 5 m from the surface entrance 23183 it is
  # walked into (the landing must not sit on that unit).
  test "the Deadrock Prison hatch leads out onto open ground clear of the surface entrance" do
    assert %{to: %{position: position}} = ObjectiveTeleports.exit_unit(58_899, nil)
    assert distance(position, marker(16_773)) < 0.5

    assert [spawn] = BezgelorData.Store.get_spawns_for_creature(23_183)
    {x, y, z} = List.to_tuple(spawn.position)
    assert distance(position, {x, y, z}) > 5.0
  end

  # {mission, faction, world, zone, entrance, where it stands}: door missions whose surface entrance is walked into.
  @door_missions [
    {1335, 166, 22, 36, 26_599, {-1823.964, -889.121, -2156.129}, 1374},
    {884, 166, 51, 137, 23_183, {1311.156, -990.099, -41.255}, 1188},
    {789, 167, 51, 29, 57_037, {5087.67, -902.94, -2418.98}, nil}
  ]
  # (last: the zone inside. A door with no target of its own is done there, not at the entrance; 789 names one, nil: the
  # entrance completes it)

  for {mission, faction, world, zone_id, entrance, at, inside} <- @door_missions do
    test "walking into door #{entrance} leads to the end of Explorer mission #{mission}", %{id: id} do
      {x, y, z} = unquote(Macro.escape(at))
      BezgelorWorld.Path.MemoryStore.reset(id)
      on_exit(fn -> BezgelorWorld.Path.MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: unquote(world),
          instance_id: 840_000 + System.unique_integer([:positive])
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: {x - 12.0, y, z},
          character: [
            level: 30,
            faction_id: unquote(faction),
            active_path: 3,
            world_zone_id: unquote(zone_id)
          ],
          health: 1_000_000
        )

      collect_packets(200)
      door = unit(zone, unquote(entrance), {x, y, z})
      walk(zone, guid, [{x - 12.0, y, z}, {x - 8.0, y, z}])
      refute completed?(id, unquote(mission))

      walk(zone, guid, [{x - 1.0, y, z}])
      assert_receive {:connection_message, {:use_portal, ^door}}, 3_000

      if inside = unquote(inside) do
        Process.sleep(500)
        refute completed?(id, unquote(mission))
        BezgelorWorld.Zone.Instance.path(zone, guid, {:zone, inside})
      end

      assert eventually(fn -> completed?(id, unquote(mission)) end, 3_000)
    end
  end

  test "an Explorer's press on an entrance without a prompt does what walking in does", %{id: id} do
    at = {1311.156, -990.099, -41.255}
    {zone, guid} = start(id, at, 51)
    door = unit(zone, 23_183, at)
    Instance.activate_unit(zone, guid, door, :plain, 0)
    assert_receive {:teleport_to, to}, 3_000
    assert distance(to.position, marker(20_734)) < 0.5
  end

  # Issue 4526: nothing led through the air vents at the far end of Cragshank Passage, the second pair of doors of the
  # place the hatch above leads to (PathExplorerDoorEntrance 23, a row without a surface marker).
  test "the Air Vent of Cragshank Passage takes a player back outside", %{id: id} do
    at = {2152.082, -1103.772, -244.511}
    {zone, guid} = start(id, {2148.7, -1106.9, -247.4}, 51)
    Instance.activate_unit(zone, guid, unit(zone, 58_875, at), :cast, 1)
    assert_receive {:teleport_to, to}, 8_000
    assert to.world_id == 51
    assert distance(to.position, marker(16_770)) < 0.5
  end

  # The client offers a press on the vent outside to an Explorer who has completed mission 884 (its
  # prerequisiteIdAnimState 7944), so nobody is taken in by walking past it.
  test "the air vent outside is pressed, not walked into", %{id: id} do
    {x, y, z} = at = {2134.0, -978.3, -277.7}
    {zone, guid} = start(id, {x, y, z - 12.0}, 51)
    door = unit(zone, 23_182, at)

    walk(zone, guid, [{x, y, z - 12.0}, {x, y, z - 2.0}])
    refute_receive {:connection_message, {:use_portal, _}}, 300

    Instance.activate_unit(zone, guid, door, :plain, 0)
    assert_receive {:teleport_to, to}, 3_000
    assert distance(to.position, marker(16_772)) < 0.5
  end

  test "a press on a dark pad moves nobody (33884, Blinding Light)", %{id: id} do
    at = {-3019.316, -1080.265, -2440.345}
    {zone, guid} = start(id, at)
    Instance.activate_unit(zone, guid, unit(zone, 33_884, at), :plain, 0)
    refute_receive {:teleport_to, _}, 1_000
  end

  defp completed?(id, mission) do
    match?(
      %{missions: %{^mission => %{completed: true}}},
      BezgelorWorld.Path.MemoryStore.dump(id)
    )
  end

  test "the doors walked into are exactly the exit units for anyone that a client cannot press" do
    doors =
      for {{creature_id, nil}, _} <- ObjectiveTeleports.all().units,
          PortalPads.walk_in_door?(creature_id),
          do: creature_id

    for id <- [26_655, 26_672, 19_149, 21_134, 35_319], do: assert(id in doors)
    # The Explorer doors with neither an activate spell nor a prompt (issues 1090 and 2711): the Chua tunnels of
    # Galeras, the Abandoned Cache's door, ladder and hatches, Deadrock Prison's hatch, the Cubig barn's cellar.
    for id <- [57_037, 57_048, 21_165, 22_186, 21_912, 21_201, 23_183, 26_599], do: assert(id in doors)
    # A press works: an activation prompt with its prerequisite, an activate spell.
    for id <- [45_987, 24_827, 24_834, 21_149, 21_150, 58_899, 58_875, 23_182, 38_678], do: refute(id in doors)
    # A floor an Explorer opens in place is no door to walk into (Scripts.ExplorerSurfaceDoors).
    for id <- [23_263, 23_715, 23_716, 23_717], do: refute(id in doors)

    # Each has a way back: another exit unit for anyone, or an Eldan pad (Teleporters), stands near the place it leads
    # to. One zone a world: loading a continent's units takes seconds.
    ways = for id <- doors, do: {id, ObjectiveTeleports.exit_unit(id, nil).to}

    for {world_id, ways} <- Enum.group_by(ways, fn {_, to} -> to.world_id end) do
      zone = start_zone(world_id: world_id, instance_id: 830_000 + System.unique_integer([:positive]))

      for {id, to} <- ways do
        assert Enum.any?(back_doors(zone, to), &(&1 != id)),
               "door #{id} leads to #{inspect(to.position)}, with no way back"
      end
    end
  end

  defp back_doors(zone, to) do
    units =
      for creature <- Instance.creatures_in_range(zone, to.position, 25.0, true),
          id = creature.entity.creature_id,
          ObjectiveTeleports.exit_unit(id, nil) != nil,
          do: id

    pads =
      for t <- BezgelorWorld.Teleporters.live(to.world_id),
          distance(t.position, to.position) <= 25.0,
          do: t.id

    units ++ pads
  end
end
