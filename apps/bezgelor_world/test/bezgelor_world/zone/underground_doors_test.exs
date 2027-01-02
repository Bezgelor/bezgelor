defmodule BezgelorWorld.Zone.UndergroundDoorsTest do
  @moduledoc """
  Doors into quest places under the ground whose units only say "Activate" (Spell4 1817, 116, 39168, 44536, 33758), so
  that nothing in the client data moves the player (GitHub #3166, report 3608: "Enter Drybore Hollow" did nothing).
  Every entrance and its way out is an exit unit of `objective_teleports.json`:

    * Drybore Hollow, three tunnels (Unexpected Discovery 7591, 7592);
    * the Keyuri Catacomb (Buried Shinies 8778, whose giver stands inside);
    * the Main Holds of the Dustrunner, one for each faction (Element of Surprise 6179, 6471);
    * Grimbone Tomb (Corrupted Reconnaissance 7616);
    * the Rusted Vent out of the laboratory under Alizar (Operations: Lingering Night, GitHub #4335);
    * the cellar of Lightreach's church, whose doors the client offers no press for (they are walked into).

  Each world is loaded once: every door of it is used by a player of its own.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{Faction, Instances, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, PortalPads}

  @exile 167
  @dominion 166

  # {unit, where it stands, quest in the log or nil, the WorldLocation2 it leads to, faction (else Exile)}
  @doors %{
    2997 => [
      {36_899, {-22_405.0, -955.5, -28_420.0}, 7591, 29_202},
      {36_900, {-21_788.0, -994.5, -28_145.0}, 7592, 29_203},
      {36_901, {-22_310.0, -967.5, -27_715.0}, nil, 29_204},
      {36_904, {-22_033.0, -1053.5, -27_985.0}, nil, 29_199},
      {36_906, {-21_971.0, -1057.5, -27_966.0}, nil, 29_200},
      {36_907, {-22_042.0, -1053.5, -27_893.0}, nil, 29_201}
    ],
    1421 => [
      {45_568, {3948.0, -947.5, -1566.0}, nil, 37_398},
      {45_725, {4084.0, -1270.5, -1480.0}, 8778, 37_490},
      {29_385, {3461.0, -756.5, -5794.0}, 6179, 22_644},
      {29_385, {3461.0, -756.5, -5794.0}, 6471, 22_665},
      {29_385, {3461.0, -756.5, -5794.0}, nil, 22_644},
      # Without the quest: the own faction's hold, where a group member with the quest is.
      {29_385, {3461.0, -756.5, -5794.0}, nil, 22_665, @dominion},
      {29_389, {3567.0, -844.5, -5913.0}, 6179, 21_568},
      {29_389, {3391.0, -844.5, -5636.0}, 6471, 21_568}
    ],
    51 => [
      {37_377, {4246.1, -847.7, -3202.5}, 7616, 29_496},
      {37_392, {4376.4, -1227.8, -3195.2}, 7616, 29_508},
      {51_343, {3796.6, -947.3, -2561.5}, nil, 29_603}
    ]
  }

  # A door the client offers no press for: {unit, the WorldLocation2 it leads to}.
  @walked_into [{51_438, 40_835}, {51_442, 40_834}]

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp hold(_id, nil), do: :ok

  defp hold(id, quest) do
    {:ok, info} = BezgelorWorld.Quest.Info.get(quest)

    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: Enum.map(info.objectives, fn _ -> 0 end),
      reset: nil
    })
  end

  # Enemies stand round the canyon's way into Drybore Hollow: a player kills them first, or dies while the door's cast runs.
  defp clear_the_way(zone, guid, at, faction) do
    for %{spawn_def: %{faction1: side}, entity: unit} <-
          Instance.creatures_in_range(zone, at, 40.0, true),
        is_integer(side) and Faction.disposition(side, faction) == :hostile,
        do: damage(zone, unit.guid, guid, unit.health * 10)
  end

  # ClientActivateUnitCast, until the player is moved. A ClientSideInteraction prompt, if the door's spell has one, is
  # answered yes; the casts of creatures near the door start with the same packet, and an answer to one of theirs is void.
  defp use_door(zone, guid, unit, creature) do
    Instance.activate_unit(zone, guid, unit, :cast, 1)
    moved(zone, guid, creature, System.monotonic_time(:millisecond) + 10_000, [])
  end

  defp moved(zone, guid, creature, deadline, seen) do
    receive do
      {:teleport_to, location} ->
        location

      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
        moved(zone, guid, creature, deadline, [:server_spell_start | seen])

      {:sent, :server_spell_cast_result = op, data, _} ->
        moved(zone, guid, creature, deadline, [{op, data} | seen])

      {:sent, op, _, _} ->
        moved(zone, guid, creature, deadline, [op | seen])
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk(
          "unit #{creature} moved nobody: #{inspect(Enum.frequencies(seen), limit: :infinity)}"
        )
    end
  end

  for {world, doors} <- @doors do
    @tag timeout: 600_000
    test "world #{world}: every way in and out moves the player to its other end" do
      world = unquote(world)

      zone =
        start_zone(world_id: world, instance_id: 830_000 + System.unique_integer([:positive]))

      for door <- unquote(Macro.escape(doors)) do
        {creature, at, quest, to, faction} =
          if tuple_size(door) == 4, do: Tuple.insert_at(door, 4, @exile), else: door

        id = 74_000 + System.unique_integer([:positive])
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        hold(id, quest)

        guid =
          enter(zone, connection(),
            id: id,
            position: at,
            character: [level: 50, faction_id: faction],
            health: 100_000
          )

        collect_packets(200)

        clear_the_way(zone, guid, at, faction)
        units = creatures_of(zone, creature, at, 3.0)
        assert units != [], "no unit #{creature} at #{inspect(at)}"

        location = use_door(zone, guid, hd(units).entity.guid, creature)
        assert location.world_id == world

        assert distance(location.position, marker(to)) < 0.5,
               "unit #{creature} led to #{inspect(location.position)}, not to #{to}"

        Instance.remove_entity(zone, guid)
      end
    end
  end

  test "the doors of Lightreach's cellar are walked into, and lead to each other" do
    for {creature, to} <- @walked_into do
      assert PortalPads.walk_in_door?(creature)
      assert distance(ObjectiveTeleports.exit_unit(creature, nil).to.position, marker(to)) < 0.5
    end
  end

  # Each arrival lies within the other door's trigger: the player walks clear of it before it takes them back.
  test "a player walks into Lightreach's cellar and out again" do
    zone = start_zone(world_id: 22, instance_id: 830_000 + System.unique_integer([:positive]))
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # {the door, the marker on its side, the marker it leads to}
    church = {{-2458.135, -761.2303, -3396.701}, marker(40_834), marker(40_835)}
    cellar = {{-2482.523, -807.5568, -3420.433}, marker(40_835), marker(40_834)}

    guid =
      enter(zone, connection(),
        id: id,
        # not the first place it walks to: a move that changes nothing arms no door
        position: clear_of(church, 14.0),
        character: [level: 10, faction_id: @dominion],
        health: 10_000
      )

    collect_packets(200)

    for {door, _here, there} = way <- [church, cellar] do
      Instance.player_moved(zone, guid, clear_of(way), nil)
      _ = Instance.info(zone)
      refute_received {:connection_message, {:use_portal, _}}

      Instance.player_moved(zone, guid, door, nil)
      assert_receive {:connection_message, {:use_portal, unit}}, 3_000
      location = through(zone, unit, door)
      assert distance(location.position, there) < 0.5

      # the arrival itself takes nobody back
      Instance.player_relocated(zone, guid, location.position, nil)
      _ = Instance.info(zone)
      refute_receive {:connection_message, {:use_portal, _}}, 500
    end
  end

  # What the player's connection does with `{:use_portal, unit}`: where it takes them.
  defp through({world, instance}, unit, position) do
    session = %{
      character_name: "Walker",
      character: %{level: 10, faction_id: @dominion},
      entity: %{position: position},
      world_id: world,
      zone_id: world,
      instance_id: instance
    }

    assert {[], _} = Instances.portal_interact(%{session_data: session}, unit)
    assert_receive {:teleport_to, %{world_id: 22} = location}, 1_000
    location
  end

  # `far` metres from the door, past the marker on its side
  defp clear_of({{dx, dy, dz}, {x, _, z}, _to}, far \\ 12.0) do
    d = :math.sqrt((x - dx) ** 2 + (z - dz) ** 2)
    {dx + (x - dx) / d * far, dy, dz + (z - dz) / d * far}
  end

  test "Rotter the Undying stands once in Drybore Hollow, away from where the ways in end" do
    {:ok, %{creature_spawns: spawns}} = BezgelorData.Store.get_creature_spawns(2997)
    assert [%{position: [x, y, z]}] = Enum.filter(spawns, &(&1.creature_id == 37_025))
    for to <- [29_202, 29_203, 29_204], do: assert(distance({x, y, z}, marker(to)) > 30.0)
  end

  test "Whitevale's Ladder to Surface (24926) keeps its own way out" do
    refute ObjectiveTeleports.exit_unit(24_926, nil).to ==
             ObjectiveTeleports.exit_unit(45_725, nil).to
  end
end
