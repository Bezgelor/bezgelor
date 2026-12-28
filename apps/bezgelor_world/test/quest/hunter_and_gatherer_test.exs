defmodule BezgelorWorld.Quest.HunterAndGathererTest do
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore

  @quest 5067
  # A captured Frozen Plant in Whitespring Fields, near the second report.
  @plant_at {5031.155, -946.2325, -123.1059}
  # A spot on the ground of the field, 12 m from one of the step's markers (WorldLocation2 14845).
  @tuber_at {5014.548, -944.655, -131.174}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    on_exit(fn -> MemoryStore.reset(id) end)

    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [400, 0], reset: nil})

    %{id: id, zone: start_zone()}
  end

  test "collecting a Tundra Tuber increments only the gather objective", %{id: id, zone: zone} do
    tuber = spawn_unit(zone, 20_192, 8, @tuber_at)
    guid = enter(zone, connection(), id: id, position: beside(@tuber_at), character: [level: 23])
    Instance.activate_unit(zone, guid, tuber)
    await_spell_start(1817, 3000)
    assert eventually(fn -> progress(id) == [400, 1] end, 3000)
  end

  test "only a successful pull of the Frozen Plant counts, once per plant", %{id: id, zone: zone} do
    unit = spawn_unit(zone, 20_191, 10, @plant_at)
    guid = enter(zone, connection(), id: id, position: beside(@plant_at), character: [level: 23])

    cast_id = pull(zone, guid, unit)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    _ = Instance.info(zone)
    assert progress(id) == [400, 0]

    Instance.client_side_interaction(zone, guid, cast_id, 0)
    _ = Instance.info(zone)
    assert progress(id) == [400, 0]

    cast_id = pull(zone, guid, unit)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    assert eventually(fn -> progress(id) == [400, 1] end, 3000)

    assert MapSet.member?(Instance.hidden_units(zone, guid), unit)
    Instance.activate_unit(zone, guid, unit)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
    _ = Instance.info(zone)
    assert progress(id) == [400, 1]
  end

  # A focused zone keeps the real Creature2 activation spells without starting all of Whitevale.
  defp spawn_unit(zone, creature_id, entity_type, position) do
    {:ok, unit} = Instance.spawn_creature(zone, 1, position)

    :ok =
      Instance.update_creature(zone, unit, fn creature ->
        %{creature | entity: %{creature.entity | creature_id: creature_id}}
        |> Map.put(:spawn_def, %{entity_type: entity_type, faction1: 219, faction2: 219})
      end)

    unit
  end

  defp beside({x, y, z}), do: {x + 1.0, y, z}

  defp progress(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  defp pull(zone, guid, unit) do
    Instance.activate_unit(zone, guid, unit)
    start = await_spell_start(28_672, 3000)
    {:ok, cast_id, _} = PacketReader.read_uint32(PacketReader.new(start))
    cast_id
  end
end
