defmodule BezgelorWorld.Zone.GatheringSupportTest do
  @moduledoc """
  "Gathering Support", the level 50 world story in Illium (world 22: 9723 to 9728, Dominion) and Thayd (world 51: 9707 to
  9712, Exile). The units who take the quests in stood nowhere. Each now stands at the marker the client's own arrow
  leads to (`designed_scenery.json`), and Mondo's Workshop and Kezrek's War Room have a door out.

  One player of each side goes the whole way: every quest is taken from the unit that gives it and handed in to the unit
  that receives it, and every door is one the client offers (`ClientGate`). The Exiles' first two units are in
  `UnfinishedQuestPlacesTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @alizar 51
  @olyssia 22
  @exile 167
  @dominion 166
  @accepted 1
  @achieved 2
  @completed 3

  # {unit, the marker before it, the marker it leads to}
  @chamber_to_reception {62_187, 46_039, 46_040}
  @reception_to_illium {62_189, 45_956, 45_976}
  @illium_to_reception {62_188, 45_976, 45_956}
  @reception_to_chamber {62_186, 46_292, 46_291}
  @into_the_workshop {67_380, 48_178, 48_179}
  @out_of_the_workshop {67_405, 48_240, 48_178}
  @into_the_war_room {67_388, 48_208, 48_209}
  @out_of_the_war_room {67_406, 48_241, 48_208}
  @into_the_secret_ops_center {62_142, 46_290, 46_297}

  setup do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "Dominion: one player goes from Axis Pheydra (9723) to the Caretaker (9728)", %{id: id} do
    save(id, 9723, @achieved)
    {zone, guid} = arrive(id, @olyssia, 47_683, @dominion)
    hand_in(zone, guid, id, 9723, 66_101, 47_683)
    take(zone, guid, id, 9724)

    for door <- [@chamber_to_reception, @reception_to_illium, @into_the_workshop],
        do: go_through(zone, guid, door)

    hand_in(zone, guid, id, 9724, 66_095, 47_685)
    take(zone, guid, id, 9725)
    for door <- [@out_of_the_workshop, @into_the_war_room], do: go_through(zone, guid, door)
    hand_in(zone, guid, id, 9725, 66_100, 47_681)
    take(zone, guid, id, 9726)
    go_through(zone, guid, @out_of_the_war_room)

    # Varonia Cazalon is in the Cathedral, under the open sky.
    hand_in(zone, guid, id, 9726, 66_099, 47_682)
    take(zone, guid, id, 9727)
    for door <- [@illium_to_reception, @reception_to_chamber], do: go_through(zone, guid, door)
    hand_in(zone, guid, id, 9727, 66_096, 47_684)

    # "Attend the Imperial Council" is a place in the same room.
    take(zone, guid, id, 9728)
    attend(zone, guid, id, 9728, 48_629)
    hand_in(zone, guid, id, 9728, 66_229, 47_755)
    assert_not_given(zone, guid, id, 9729)
    assert script_errors(zone) == []
  end

  test "Exile: one player goes from Avra Darkos (9710) to the Caretaker (9712)", %{id: id} do
    for before <- 9707..9709, do: save(id, before, @completed)
    save(id, 9710, @achieved)
    {zone, guid} = arrive(id, @alizar, 47_674, @exile)
    hand_in(zone, guid, id, 9710, 66_072, 47_674)
    take(zone, guid, id, 9711)
    go_through(zone, guid, @into_the_secret_ops_center)
    hand_in(zone, guid, id, 9711, 66_071, 47_672)
    take(zone, guid, id, 9712)
    attend(zone, guid, id, 9712, 47_717)
    hand_in(zone, guid, id, 9712, 66_168, 47_711)
    assert_not_given(zone, guid, id, 9716)
    assert script_errors(zone) == []
  end

  test "the council is not attended before the player is in the room", %{id: id} do
    for before <- 9723..9727, do: save(id, before, @completed)
    save(id, 9728, @accepted, [0])
    {zone, guid} = arrive(id, @olyssia, 46_039, @dominion)
    assert state(id, 9728) == @accepted
    attend(zone, guid, id, 9728, 48_629)
  end

  defp arrive(id, world, marker_id, faction) do
    zone =
      start_zone(
        world_id: world,
        instance_id: 880_000 + System.unique_integer([:positive]),
        load_timeout: 120_000
      )

    {x, y, z} = marker(marker_id)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 12.0, y, z},
        character: [level: 50, faction_id: faction, race: if(faction == @exile, do: 1, else: 5)]
      )

    collect_packets(200)
    {zone, guid}
  end

  # The player stands on the floor by the marker, at most 3 m from the unit's place in the plane, and presses it.
  defp go_through(zone, guid, {creature, from, to}) do
    {x, y, z} = at = marker(from)

    assert [door | _] =
             zone
             |> creatures_of(creature, at, 25.0)
             |> Enum.sort_by(&distance(&1.entity.position, at)),
           "Creature2 #{creature} does not stand by WorldLocation2 #{from}"

    {dx, _, dz} = door.entity.position
    away = :math.sqrt((x - dx) ** 2 + (z - dz) ** 2)
    f = if away > 3.0, do: 3.0 / away, else: 1.0
    move(zone, guid, {dx + (x - dx) * f, y, dz + (z - dz) * f})
    assert_offered(zone, guid, door)
    flush_teleports()
    press(zone, guid, door.entity.guid)

    assert_receive {:teleport_to, location}, 8_000, "Creature2 #{creature} carries nobody"

    assert distance(location.position, marker(to)) < 1.3,
           "Creature2 #{creature} led to #{inspect(location.position)}, not to WorldLocation2 #{to}"

    Instance.player_relocated(zone, guid, location.position, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)
  end

  defp press(zone, guid, unit) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, unit, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp attend(zone, guid, id, quest, location) do
    move(zone, guid, marker(location))

    assert eventually(fn -> state(id, quest) == @achieved end, 3_000),
           inspect(MemoryStore.dump(id))
  end

  defp hand_in(zone, guid, id, quest, receiver, location) do
    assert [unit] = creatures_of(zone, receiver, marker(location), 1.0),
           "Creature2 #{receiver} does not stand at WorldLocation2 #{location}"

    {x, y, z} = unit.entity.position
    move(zone, guid, {x + 2.0, y, z})

    # The player's quests decide whether the unit is there for them.
    assert eventually(
             fn -> not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid) end,
             3_000
           ),
           "Creature2 #{receiver} is hidden from a player with quest #{quest}"

    Instance.entity_interact(zone, guid, unit.entity.guid)
    Instance.quest_complete(zone, guid, quest, 0, false)

    assert eventually(fn -> state(id, quest) == @completed end, 3_000),
           "quest #{quest} was not taken in"
  end

  defp take(zone, guid, id, quest) do
    Instance.quest_accept(zone, guid, quest)

    assert eventually(fn -> state(id, quest) in [@accepted, @achieved] end, 3_000),
           "quest #{quest} was not given"
  end

  # "Journey into OMNICore-1" cannot be finished (`Quest.UncountedSteps.unplaced/2`).
  defp assert_not_given(zone, guid, id, quest) do
    Instance.quest_accept(zone, guid, quest)
    _ = Instance.info(zone)

    refute eventually(fn -> state(id, quest) in [@accepted, @achieved] end, 1_000),
           "quest #{quest} was given"
  end

  defp save(id, quest, state, objectives \\ []),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp state(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp marker(id) do
    {:ok, l} = Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
    :ok
  end

  defp flush_teleports do
    receive do
      {:teleport_to, _} -> flush_teleports()
    after
      0 -> :ok
    end
  end
end
