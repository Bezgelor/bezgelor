defmodule BezgelorWorld.Quest.MinefieldsAndMischiefTest do
  @moduledoc """
  Minefields and Mischief (8940 Exile, 8939 Dominion; Grimvault; GitHub #2534, report 3042: "cannot be lobbed at the
  mines"): the quest's only step is a SpellSuccess of the holoprojector toss (Spell4 48291, 47942) on a Strain Mine
  (39679, TargetGroup 7080). What the server does with the press of the tracker's button: the spell is on the
  tracker, a toss at a captured mine counts, and one with no mine as its target does not.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.CombatCase, only: [spawn_creature: 3]

  alias BezgelorWorld.Quest.{Abilities, MemoryStore, QuestLog}

  @mine 39_679
  # The captured mine nearest to where report 3042 stood (24.9 m).
  @mine_at {881.799, -1008.114, -2330.888}

  for {quest, objective, spell, faction} <- [
        {8940, 16_067, 48_291, 167},
        {8939, 16_057, 47_942, 166}
      ] do
    test "#{quest}: the holoprojector is on the tracker, and a toss at a mine counts" do
      entry = %{id: unquote(quest), state: 1, flags: 2, objectives: [0], reset: nil}

      assert Abilities.wanted(QuestLog.new([entry])) ==
               MapSet.new([{unquote(spell), unquote(objective)}])

      id = 75_300 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, entry)

      {world_id, _} = zone = start_zone()
      {x, y, z} = @mine_at
      mine = spawn_creature(world_id, @mine_at, creature_id: @mine, faction: 1187, level: 46)

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 20.0, y, z},
          health: 100_000,
          character: [level: 46, faction_id: unquote(faction)]
        )

      stored = fn -> get_in(MemoryStore.dump(id), [:quests, unquote(quest), :objectives]) end

      Instance.cast_objective_ability(zone, guid, %{
        spell4_id: unquote(spell),
        target_id: mine,
        client_cast_id: 7
      })

      assert eventually(fn -> stored.() == [1] end, 5_000), inspect(stored.())
      assert script_errors(zone) == []
    end
  end
end
