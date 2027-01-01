defmodule BezgelorWorld.Quest.LoftiteElsewhereTest do
  @moduledoc """
  The Loftite Crystals that gave no jump (GitHub #2947): the 24 Pure Loftite Crystals round Shardspire Canyon and the
  Hellrose Bowl (Creature2 36772, Malgrave) and the ten of Exo-Lab 729 (11205, Northern Wilds). They wear the model of the
  canyon's own (35884), which did. `BezgelorWorld.Quest.APurerFormTest` has those.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 240_000

  # The effect type of the jump (the row's other effects are a glow).
  @property_modifier 11

  defp zone(world) do
    start_zone(
      world_id: world,
      instance_id: 840_000 + System.unique_integer([:positive]),
      load_timeout: 180_000
    )
  end

  test "a Pure Loftite Crystal outside the canyon gives the 30 s jump, breaks and goes" do
    zone = zone(1061)
    pads = pads(zone, 36_772)
    assert length(pads) == 24
    for pad <- pads, do: refute(Unit.attackable?(Unit.from_creature(creature(zone, pad.guid))))

    [pad | _] = pads
    guid = join(zone, pad, level: 47, faction_id: 167)
    through(zone, guid, pad)
    assert eventually(fn -> boost(zone, guid, 39_926) != nil end, 5_000), "no jump boost"
    assert boost(zone, guid, 39_926).remaining_ms in 20_000..30_000

    assert eventually(fn -> BezgelorCore.AI.dead?(creature(zone, pad.guid).ai) end, 5_000),
           "the crystal stays"
  end

  test "a crystal of Exo-Lab 729 gives the 10 s jump to who jumps into it, not to who walks under it" do
    zone = zone(426)
    pads = pads(zone, 11_205)
    assert length(pads) == 10

    [pad | _] = pads
    {x, y, z} = creature(zone, pad.guid).spawn_position
    guid = join(zone, pad, level: 5, faction_id: 167)
    Instance.player_moved(zone, guid, {x - 6.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
    assert boost(zone, guid, 29_931) == nil

    Instance.player_moved(zone, guid, {x + 1.0, y + 2.1, z}, nil)
    assert eventually(fn -> boost(zone, guid, 29_931) != nil end, 5_000), "no jump boost"
    assert boost(zone, guid, 29_931).remaining_ms <= 10_000
  end

  # -- helpers --------------------------------------------------------------------------------

  defp join(zone, %{position: {x, y, z}}, character) do
    enter(zone, connection(),
      id: 75_000 + System.unique_integer([:positive]),
      position: {x - 6.0, y, z},
      character: character
    )
  end

  defp through(zone, guid, %{position: {x, y, z}}),
    do: Instance.player_moved(zone, guid, {x + 6.0, y, z}, nil)

  defp state({world, instance}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)), 60_000)

  defp pads(zone, creature_id),
    do: for(p <- state(zone).speed_pads, p.creature_id == creature_id, do: p)

  defp creature(zone, guid),
    do: Creatures.get(state(zone).zone_creatures, guid, System.monotonic_time(:millisecond))

  defp boost(zone, guid, spell) do
    Enum.find(
      Instance.spell_state(zone, guid)[:auras] || [],
      &(&1.spell4_id == spell and &1.type == @property_modifier)
    )
  end
end
