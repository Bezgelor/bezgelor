defmodule BezgelorWorld.Quest.EncroachingCorruptionTest do
  @moduledoc """
  "Encroaching Corruption" (7782, Wilderrun, GitHub #1959): "Use the Cleansing Torch on Surface Corruption in Sister's
  Watch" (QuestObjective 13987, ActivateTargetGroupChecklist on TargetGroup 4906 = Surface Corruption 39082, count 8).
  The corruption has no activate spell, and the torch's spell, Spell4 41170 "Cleansing Fireball - Q7782", is granted
  by no table: the step could not be done (report 2548).

  A cleansed corruption goes and its fire (59168, "Q7782 - Fire - Flavor") shows in its place (GitHub #4094).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 7782
  @cleanse 13_987
  @fireball 41_170
  @corruption 39_082
  @fire 59_168
  @at {1702.0, -756.0, -4338.0}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the fireball is the step's ability while it is open, with its 20 m reach" do
    assert ZoneAbilities.spell_for(@cleanse) == @fireball
    assert ZoneAbilities.radius(@fireball) == 20.0
    assert {@fireball, @cleanse} in Abilities.wanted(log([1, 0]))
    refute {@fireball, @cleanse} in Abilities.wanted(log([1, 8]))
  end

  test "a fireball cast near a Surface Corruption cleanses it, once" do
    id = 77_820 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})
    {world_id, 1} = zone = start_zone()
    spawn_creature(world_id, @at, creature_id: @corruption, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 8.0, y, z}, character: [level: 41])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @fireball,
      target_id: 0,
      client_cast_id: 7
    })

    assert eventually(fn -> progress(id) == [1, 1] end, 8_000)

    # The same corruption does not count twice.
    Process.sleep(2_500)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @fireball,
      target_id: 0,
      client_cast_id: 8
    })

    Process.sleep(3_000)
    assert progress(id) == [1, 1]
  end

  test "a cleansed corruption of Sister's Watch burns for who cleansed it" do
    id = 77_860 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})

    instance_id = 846_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: 22, instance_id: instance_id, load_timeout: 120_000)
    # A corruption with no other within the fireball's reach.
    {x, y, z} = spot = {1702.49, -755.8095, -4338.264}

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 4.0, y, z},
        character: [level: 39, faction_id: 167],
        health: 1_000_000
      )

    assert [%{entity: %{guid: corruption}}] = creatures_of(zone, @corruption, spot, 1.0)
    assert [%{entity: %{guid: fire}}] = creatures_of(zone, @fire, spot, 1.0)

    assert eventually(fn -> fire in Instance.hidden_units(zone, guid) end, 5_000)
    refute corruption in Instance.hidden_units(zone, guid)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @fireball,
      target_id: corruption,
      client_cast_id: 7
    })

    assert eventually(fn -> progress(id) == [1, 1] end, 8_000)

    assert eventually(
             fn ->
               hidden = Instance.hidden_units(zone, guid)
               fire not in hidden and corruption in hidden
             end,
             5_000
           )
  end
end
