defmodule BezgelorWorld.Quest.UnmarkedObjectivePlacesTest do
  @moduledoc """
  The units of quest steps the map does not mark stand where the client data puts them (GitHub #1216):
  a datacube at its own Datacube location, any other at the first location of the step's
  QuestDirection. They stood round the quest giver. Each test puts a player on the step at that place
  in the real world and does it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @exile 167
  @dominion 166

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 850_000 + System.unique_integer([:positive]))

  defp quest(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  defp join(zone, id, {x, y, z}, level, faction) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [level: level, faction_id: faction],
        health: 1_000_000
      )

    collect_packets(300)
    guid
  end

  # ClientActivateUnitCast, with yes to an interaction window.
  defp press(zone, guid, unit) do
    collect_packets(50)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)

      {:sent, :server_spell_confirm_cast, _, _} ->
        :ok
    after
      3_000 -> flunk("using #{unit.entity.creature_id} cast nothing")
    end
  end

  # Datacube 100's own location, WorldLocation2 47941; the player of report 1449 stood 1.8 m under it.
  @cube_at {-4996.1, -1203.5, -1757.9}

  test "the Fail-Safe datacube stands at its Datacube location and counts for Fragments of the Past",
       %{id: id} do
    quest(id, 5694, [6, 1, 0])
    zone = zone(22)
    guid = join(zone, id, {-4998.2, -1205.3, -1757.2}, 10, @dominion)

    assert [cube] = creatures_of(zone, 24_858, @cube_at, 1.0)
    assert [_] = creatures_of(zone, 24_858, @cube_at, 500.0)
    refute MapSet.member?(Instance.hidden_units(zone, guid), cube.entity.guid)

    Instance.activate_unit(zone, guid, cube.entity.guid, :plain)

    assert eventually(fn -> progress(id, 5694)[:state] == 2 end, 3_000),
           inspect(progress(id, 5694))
  end

  test "the Ikthian Transport Controls stand in the Diluvian Depths and end A Narrow Escape",
       %{id: id} do
    quest(id, 6641, [0, 0, 0])
    zone = zone(22)

    # The first location of 11538's QuestDirection, WorldLocation2 24465, in the Depths, 1 km from the giver.
    at = {-562.2, -639.2, -3503.2}
    guid = join(zone, id, at, 13, @dominion)
    assert [controls] = creatures_of(zone, 31_663, at, 1.0)
    press(zone, guid, controls)

    assert eventually(fn -> progress(id, 6641)[:state] == 2 end, 8_000),
           inspect(progress(id, 6641))
  end

  test "the Recombinated Canimid stands in the Prototype Recombination Wing", %{id: id} do
    quest(id, 6881, [1, 1, 1, 1, 0])
    zone = zone(22)
    at = {-2909.3, -952.1, -2575.7}
    guid = join(zone, id, at, 11, @dominion)
    assert [canimid] = creatures_of(zone, 32_986, at, 12.0)
    damage(zone, canimid.entity.guid, guid, 10_000_000)

    assert eventually(fn -> progress(id, 6881)[:state] == 2 end, 5_000),
           inspect(progress(id, 6881))
  end

  test "Striking at the Snake: the bunker's entrance is in the cave and Axis Venin in the bunker",
       %{id: id} do
    quest(id, 5111, [0, 0])
    zone = zone(51)
    # WorldLocation2 15359; Jabbithole's users saw the entrance 5 m from it.
    door_at = {5967.4, -953.0, -236.5}
    guid = join(zone, id, door_at, 23, @exile)
    assert [door] = creatures_of(zone, 20_623, door_at, 1.0)
    press(zone, guid, door)

    assert eventually(fn -> match?([1, _], progress(id, 5111)[:objectives]) end, 8_000),
           inspect(progress(id, 5111))

    # The door's spell 41412 leads to WorldLocation2 15360, in the bunker.
    assert_receive {:teleport_to, location}, 8_000
    assert horizontal(location.position, {6366.0, -891.0, -181.0}) < 5.0
    Instance.player_moved(zone, guid, {6366.0, -891.1, -100.0}, nil)

    # WorldLocation2 14910 is the edge of the chopper's landing pad; he stands on the floor before it.
    assert [venin] = creatures_of(zone, 19_903, {6366.6, -891.1, -92.1}, 6.0)
    damage(zone, venin.entity.guid, guid, 10_000_000)
    # The step collects what he leaves.
    Instance.loot(zone, guid, :vacuum)

    assert eventually(fn -> progress(id, 5111)[:state] == 2 end, 5_000),
           inspect(progress(id, 5111))
  end

  defp horizontal({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
