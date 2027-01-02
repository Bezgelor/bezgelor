defmodule BezgelorWorld.Quest.JudgeKainGivesAlphaStrikeTest do
  @moduledoc """
  Judge Kain of Gallow (17216, Algoroc; issue 1626) is the only giver of "Alpha Strike" (3939) and "Beyond the Realm of
  Medicine" (4719), and his own gate hides him once "A Call to Arm" (4294) has its servomotor. A player who did that quest
  first could never take the other two, nor what follows them. He stays until both are taken: our choice.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.StepCopies

  alias BezgelorWorld.Quest.{MemoryStore, Relations}

  @algoroc 51
  @kain 17_216
  # The later copy, with the new arm. No capture has it.
  @kain_after 34_941
  @explosive_disruption 4786
  @a_call_to_arm 4294
  @alpha_strike 3939
  @medicine 4719

  test "Judge Kain stands once, and is the only giver of both quests" do
    assert [_] = places(@algoroc, @kain)
    assert places(@algoroc, @kain_after) == []
    for quest <- [@alpha_strike, @medicine], do: assert(Relations.givers(quest) == [@kain])
  end

  test "he is there while one of his quests is to take, whatever became of A Call to Arm" do
    for log <- logs([@a_call_to_arm, @alpha_strike, @medicine], [{@explosive_disruption, 3}]) do
      assert lost([@alpha_strike, @medicine], log, seen([@kain], log)) == [],
             "nobody gives it with #{inspect(log)}"
    end
  end

  test "the client's gate decides before he is in Gallow and once both are taken" do
    # "An Explosive Disruption" (4786) brings him.
    assert seen([@kain], []) == []
    assert seen([@kain], [{@explosive_disruption, 1}]) == []
    assert seen([@kain], [{@explosive_disruption, 2}]) == [@kain]

    taken = [{@explosive_disruption, 3}, {@alpha_strike, 1}, {@medicine, 1}]
    assert seen([@kain], [{@a_call_to_arm, 1} | taken]) == [@kain]
    assert seen([@kain], [{@a_call_to_arm, 3} | taken]) == []
  end

  test "with A Call to Arm handed in first he gives Alpha Strike" do
    id = 1_626_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    # "Emergency Extraction" (4785) comes before both.
    for quest <- [@explosive_disruption, 4785, @a_call_to_arm],
        do: MemoryStore.save_quest(id, row({quest, 3}))

    zone = start_zone(world_id: @algoroc, instance_id: id, load_timeout: 120_000)
    [[x, y, z | _]] = places(@algoroc, @kain)
    spot = {x, y, z}

    guid =
      enter(zone, connection(), id: id, position: spot, character: [level: 11, faction_id: 167])

    assert [%{entity: %{guid: kain}}] = creatures_of(zone, @kain, spot, 10.0)
    refute kain in Instance.hidden_units(zone, guid)

    Instance.entity_interact(zone, guid, kain)
    Instance.quest_accept(zone, guid, @alpha_strike)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @alpha_strike, :state]) == 1 end,
             5_000
           )
  end
end
