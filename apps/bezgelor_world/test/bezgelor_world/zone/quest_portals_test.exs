defmodule BezgelorWorld.Zone.QuestPortalsTest do
  @moduledoc """
  Quest portals whose activate spells are Activate only, played in the zone
  (`BezgelorWorld.ObjectiveTeleports`; docs/design/designed-values.md, "Objective teleports").

  "Psychic Rescue in Progress" (Dominion 9063, Exile 9122, Grimvault, world 1061): each faction's
  Psionic Portal Dynamo opens a Psionic Portal (Creature2 52961) in the camp, which leads into the Mind of the Globellum, and
  those of the same creature there lead out, each quest back to its own camp.

  "Solid Gold Gangster" (8173, Murkmire, world 51): the transport ship from the Lugwrench Loading
  Bay to Lady Lugwrench and back, both landings the client's own spells (42795, 42796).

  Explorer doors (Whitevale, world 51), written by the generator's `explorer_door` rule from the
  client's PathExplorerDoorEntrance pairs: each surface entrance lands beside the unit inside, and
  each inside unit on the row's surface marker.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # ClientActivateUnitCast; a ClientSideInteraction prompt, if the spell has one, answered yes. An
  # instant activate spell (Spell4 1817) goes off at once, with no spell start to answer.
  defp press(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :objectives])

  @dominion 166
  @exile 167

  # The dynamos stand in each faction's camp, among its guards: a player of the other faction is
  # attacked there (and the yes/no cast interrupted), so each player is of the quest's faction.
  defp grimvault(id, at, faction) do
    zone = start_zone(world_id: 1061, instance_id: 800_000 + System.unique_integer([:positive]))
    character = [level: 50, faction_id: faction]

    guid =
      enter(zone, connection(), id: id, position: at, character: character, health: 100_000)

    collect_packets(200)
    {zone, guid}
  end

  # {faction, its id, quest, its dynamo, where the player stands beside it, where the portal it opens stands}
  for {name, faction, quest, dynamo, at, portal} <- [
        {"Dominion", @dominion, 9063, 60_192, {2210.5, -1090.9, -5129.8}, 41_667},
        {"Exile", @exile, 9122, 60_193, {2190.3, -1072.4, -5415.9}, 42_126}
      ] do
    test "the #{name} dynamo credits its step and opens the portal into the Mind of the Globellum",
         %{id: id} do
      quest(id, unquote(quest), [0, 0, 0, 0, 0])
      at = unquote(Macro.escape(at))
      {zone, guid} = grimvault(id, at, unquote(faction))
      there = marker(unquote(portal))
      portal = unit(zone, 52_961, there)

      # Not there before.
      press(zone, guid, portal)
      refute_receive {:teleport_to, _}, 1_500

      dynamo = unit(zone, unquote(dynamo), at)
      press(zone, guid, dynamo)
      assert eventually(fn -> match?([1, 0 | _], progress(id, unquote(quest))) end, 8_000)
      refute_receive {:teleport_to, _}, 1_000
      # The dynamo stays in view.
      refute MapSet.member?(Instance.hidden_units(zone, guid), dynamo)

      Instance.update_entity_position(zone, guid, there)
      press(zone, guid, portal)
      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 1061
      assert location.world_zone == 2890
      assert distance(location.position, marker(42_116)) < 0.5

      # The client arrives in the Mind of the Globellum: the EnterZone step is credited.
      Instance.zone_entered(zone, guid, 2890)
      _ = Instance.info(zone)
      assert [1, 1 | _] = progress(id, unquote(quest))
    end
  end

  # {faction, its id, quest, where the portal returns it (open floor beside the way-out step's marker)}
  for {name, faction, quest, home} <- [
        {"Dominion", @dominion, 9063, 41_632},
        {"Exile", @exile, 9122, 42_125}
      ] do
    test "the Psionic Portal in the Mind returns the #{name} quest to its own camp", %{id: id} do
      quest(id, unquote(quest), [1, 1, 9, 9, 0])
      at = marker(41_631)
      {zone, guid} = grimvault(id, at, unquote(faction))

      press(zone, guid, unit(zone, 52_961, at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 1061
      assert distance(location.position, marker(unquote(home))) < 0.5
    end

    test "a player of the #{name} with neither quest gets out of the Mind to their own camp", %{
      id: id
    } do
      at = marker(42_113)
      {zone, guid} = grimvault(id, at, unquote(faction))

      press(zone, guid, unit(zone, 52_961, at))

      assert_receive {:teleport_to, location}, 8_000
      assert distance(location.position, marker(unquote(home))) < 0.5
    end
  end

  test "a dynamo does not move a player without its quest", %{id: id} do
    at = {2210.5, -1090.9, -5129.8}
    {zone, guid} = grimvault(id, at, @dominion)

    press(zone, guid, unit(zone, 60_192, at))
    refute_receive {:teleport_to, _}, 1_500
  end

  # The landing is an interior the terrain map cannot show (the Mind lies 320 m under the
  # Hollow Trail): the server takes the player into zone 2890 from the zone's own marker there.
  @tag :terrain
  test "the landing inside the Mind is in zone 2890 by the server's own reckoning" do
    landing = marker(42_116)

    case BezgelorData.ZoneMap.zone_at(1061, landing) do
      {:ok, map_zone} ->
        assert BezgelorProtocol.WorldZone.interior_at(1061, landing, map_zone) == {:ok, 2890}

      other ->
        flunk("no zone map for world 1061: #{inspect(other)}")
    end
  end

  defp eastern(id, at) do
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(), id: id, position: at, character: [level: 35], health: 100_000)

    collect_packets(200)
    {zone, guid}
  end

  test "walking into the Lugwrench Loading Bay credits the step and takes the player aboard Lady Lugwrench",
       %{id: id} do
    quest(id, 8173, [0, 0, 0, 0, 0])
    {x, y, z} = bay = marker(34_159)
    {zone, guid} = eastern(id, {x + 12.0, y, z})

    for p <- [{x + 6.0, y, z}, bay] do
      Instance.player_moved(zone, guid, p, nil)
      _ = Instance.info(zone)
    end

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 51
    # Where the client's own Spell4 42795 'To the Alternator's Ship' lands.
    assert distance(location.position, marker(34_086)) < 0.5
    assert [1 | _] = progress(id, 8173)
  end

  test "Enter the Transport Ship aboard Lady Lugwrench returns the player to the loading bay", %{
    id: id
  } do
    quest(id, 8173, [1, 1, 1, 1, 0])
    # Beside the designed spawn at WorldLocation2 34087 (its reach is 3 m).
    {x, y, z} = ship = marker(34_087)
    {zone, guid} = eastern(id, {x + 1.5, y, z})

    press(zone, guid, unit(zone, 42_433, ship))

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 51
    # Its own Spell4 42796 'To the Playspace' lands on WorldLocation2 34085.
    assert distance(location.position, marker(34_085)) < 0.5
    BezgelorWorld.TestHelpers.wait_until(fn -> progress(id, 8173) == [1, 1, 1, 1, 1] end, 3_000)
  end

  # {name, creature, where the player stands, where it lands (the WorldLocation2)}
  @explorer_doors [
    {"the Fortune's Fool hull door into the ship", 24_827, {3906.2, -1181.1, -225.9}, 18_454},
    {"the hull door inside Fortune's Fool back out", 24_834, {3900.9, -1111.6, -287.7}, 18_870},
    {"the Snow Sprout Farm door into Flurry's Pass", 24_923, {3104.4, -926.4, -210.2}, 18_471},
    {"the Flurry's Pass door back to Snow Sprout Farm", 24_926, {3696.8, -1057.0, -124.0}, 18_683}
  ]

  for {name, creature, at, to} <- @explorer_doors do
    test "Explorer door: #{name} moves a player with no quest", %{id: id} do
      at = unquote(Macro.escape(at))
      {zone, guid} = eastern(id, at)

      press(zone, guid, unit(zone, unquote(creature), at))

      assert_receive {:teleport_to, location}, 8_000
      assert location.world_id == 51
      assert distance(location.position, marker(unquote(to))) < 0.5
    end
  end
end
