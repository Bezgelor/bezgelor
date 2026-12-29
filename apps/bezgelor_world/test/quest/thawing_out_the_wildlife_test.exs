defmodule BezgelorWorld.Quest.ThawingOutTheWildlifeTest do
  @moduledoc """
  "Thawing Out the Wildlife" (Quest2 5061, Whitevale; GitHub #1236): "Use the Aurin Frost Melter to thaw
  frozen animals" (QuestObjective 7231, ActivateEntity with no `data`, TargetGroup 4127 = Warm-Weather
  Jabbit 19950, Pumera 19968, Girrok 19969 and Razortail 19970, count 7). Nothing gave the player the
  melter: Spell4 28356 "Aurin Frost Melter Q5061 Q5062 - ..." (tooltip "Aurin magic that melts the ice in
  mere seconds.", a 4 s cast, 10 m, one RavelSignal) is granted by no table, and its Spell4Base cast group
  (TargetGroup 2023) is the same four creatures. `tools/quest_zone_abilities.py`'s seventh rule makes it the
  objective's ability. The same rule links "Shock the Plumclaw Prowlers" (A Shocking Solution 5924,
  QuestObjective 8920) to Spell4 31756 "Q5924 - Shock Collar".
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog, ZoneAbilities}

  @quest 5061
  @thaw 7231
  @melter 28_356
  @jabbit 19_950
  # A Warm-Weather Jabbit's spawn in Whitespring Fields (NexusForever spawn 546, world 51).
  @at {4800.405, -916.5729, 248.5747}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the frost melter is the ability of the step while it is open" do
    assert ZoneAbilities.spell_for(@thaw) == @melter
    assert ZoneAbilities.radius(@melter) == 10.0
    assert {@melter, @thaw} in Abilities.wanted(log([0]))
    refute {@melter, @thaw} in Abilities.wanted(log([7]))
  end

  test "the shock collar is the ability of A Shocking Solution's step" do
    assert ZoneAbilities.spell_for(8920) == 31_756
    assert ZoneAbilities.radius(31_756) == 16.0
  end

  test "a melter cast at a frozen jabbit thaws it: the step counts" do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {world_id, 1} = zone = start_zone()
    jabbit = spawn_creature(world_id, @at, creature_id: @jabbit, faction: 219)

    {x, y, z} = @at
    guid = enter(zone, connection(), id: id, position: {x + 3.0, y, z}, character: [level: 24])
    collect_packets(200)

    Instance.cast_objective_ability(zone, guid, %{
      spell4_id: @melter,
      target_id: jabbit,
      client_cast_id: 7
    })

    assert eventually(fn -> progress(id) == [1] end, 8_000)
  end
end
