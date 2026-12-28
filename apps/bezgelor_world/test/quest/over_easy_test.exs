defmodule BezgelorWorld.Quest.OverEasyTest do
  @moduledoc """
  "Over Easy" (7405, Malgrave, Scourwind Peak; GitHub #923, report 3090): "Roast Falkrin Eggs with the Lopp Egg
  Cooker" (QuestObjective 13745, SucceedCSI on the Falkrin Egg 36545, count 60). The eggs have no activate spell,
  and the cooker, Spell4 42957 "Q7405 - Loop Egg Cooker" (Spell4Base 27142 "Lopp Egg Cooker": a 5 s channel that
  pulses every 500 ms, up to 20 targets within 15 m of the caster, AoE TargetGroup 5637 = the egg and the Falkrin
  brides), is granted by no table, so the step stayed at 0/60.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 7405
  @roast 13_745
  @cooker 42_957
  @egg 36_545

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the egg cooker is the step's quest ability while it is open" do
    assert ZoneAbilities.spell_for(@roast) == @cooker
    assert ZoneAbilities.radius(@cooker) == 15.0
    assert {@cooker, @roast} in Abilities.wanted(log([0]))
    refute {@cooker, @roast} in Abilities.wanted(log([60]))
  end

  test "one channel of the cooker roasts the eggs around the player" do
    id = 74_700 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()

    for dx <- [2.0, 4.0, -3.0],
        do: spawn_creature(world_id, {100.0 + dx, 0.0, 103.0}, creature_id: @egg, faction: 219)

    guid = enter(zone, connection(), id: id, position: {100.0, 0.0, 100.0}, character: [level: 48])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{spell4_id: @cooker, target_id: 0, client_cast_id: 7})

    assert eventually(fn -> progress(id) == [3] end, 12_000), "progress: #{inspect(progress(id))}"
  end
end
