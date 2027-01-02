defmodule BezgelorWorld.Zone.PathLoftiteCrystalsTest do
  @moduledoc """
  The Pure Loftite Crystals (Creature2 36772) that hang on an Explorer's way up round Highbed Creek and
  Shardspire Canyon (Malgrave) did nothing when touched. They give the jump of the crystals of
  "A Purer Form" (35884), which look the same (`a_purer_form_test.exs`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 240_000

  @world 1061
  @crystal 36_772
  @boost 39_926
  # The effect type of the jump (the spell's other row is its glow).
  @property_modifier 11

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 850_000 + System.unique_integer([:positive]),
        load_timeout: 180_000
      )

    {:ok, id: id, zone: zone}
  end

  test "each crystal is taken by touch and is no target", %{zone: zone} do
    pads = pads(zone)
    assert length(pads) == 24
    assert Enum.all?(pads, &(&1.on_foot and &1.despawn and &1.path == nil))

    for pad <- pads do
      creature = creature(zone, pad.guid)
      assert creature.spawn_def[:keep_height]
      refute Unit.attackable?(Unit.from_creature(creature))
    end
  end

  test "a player on foot who touches one gets the 30 s jump, and the crystal goes", %{
    id: id,
    zone: zone
  } do
    # The one by the creek at (1395.9, -900.3, 2791.0): no other is near it.
    pad =
      Enum.min_by(pads(zone), fn %{position: {x, _, z}} -> abs(x - 1395.9) + abs(z - 2791.0) end)

    {x, y, z} = pad.position
    start = {x - 6.0, y, z}

    guid = enter(zone, connection(), id: id, position: start, character: [level: 44])
    assert boost(zone, guid) == nil

    Instance.player_moved(zone, guid, start, nil)
    Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)

    assert eventually(fn -> boost(zone, guid) != nil end, 5_000), "no jump boost"
    assert boost(zone, guid).remaining_ms in 20_000..30_000

    assert eventually(fn -> BezgelorCore.AI.dead?(creature(zone, pad.guid).ai) end, 5_000),
           "the crystal stays"
  end

  defp pads(zone), do: for(p <- zone_state(zone).speed_pads, p.creature_id == @crystal, do: p)

  defp zone_state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), 60_000)

  defp creature(zone, guid),
    do: Creatures.get(zone_state(zone).zone_creatures, guid, System.monotonic_time(:millisecond))

  defp boost(zone, guid) do
    auras = Instance.spell_state(zone, guid)[:auras] || []
    Enum.find(auras, &(&1.spell4_id == @boost and &1.type == @property_modifier))
  end
end
