defmodule BezgelorWorld.Quest.UnnamedQuestSpellTest do
  @moduledoc """
  GitHub #2075 (report 2649): "Krazog's Gutpunch Brew" (5126, Exile, Whitevale): "Collect Fresh Water from
  Frostdawn Bay" (objective 7378, index 2) could not be done. It is a SpellSuccess objective (type 11) that names
  no spell (`data` 0), and nothing on the map is fresh water to use. Spell4 28451 "q5126 - Collect Frostdawn Bay
  Water" has QuestAdvanceObjective rows (0x2A) for (5126, 2) and (5463, 2), the Dominion twin's objective 8042,
  and no item or unit casts it. It is the steps' quest ability.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Abilities, QuestLog}
  alias BezgelorWorld.Spell.Caster

  @spell 28_451

  defp log(quest, progress, state \\ 1),
    do: QuestLog.new([%{id: quest, state: state, flags: 2, objectives: progress, reset: nil}])

  test "Collect Frostdawn Bay Water is the ability of the fresh-water step, in both twins" do
    assert {@spell, 7378} in Abilities.wanted(log(5126, [0, 0, 0]))
    assert {@spell, 8042} in Abilities.wanted(log(5463, [0, 0, 0]))
    assert Abilities.allowed?(log(5126, [12, 12, 0]), @spell)
  end

  test "the ability goes once the water is collected or the quest is Achieved" do
    refute Enum.any?(Abilities.wanted(log(5126, [0, 0, 1])), &match?({@spell, _}, &1))
    refute Abilities.allowed?(log(5126, [12, 12, 1], 2), @spell)
  end

  test "the SpellSuccess objectives with no spell and no such row get no ability from this rule" do
    # Kabloowie Knives 16525 (9000), Z-95 knives 16577 (9010).
    for {quest, progress, objective} <- [{9000, [0], 16_525}, {9010, [0], 16_577}] do
      refute Enum.any?(Abilities.wanted(log(quest, progress)), &match?({_, ^objective}, &1)),
             "objective #{objective}"
    end

    # The third, signal flare 9882 (6431), gets none from this rule either: its one ability is the designed
    # link to Spell4 33669 (`@designed_casts`, GitHub #923).
    assert for({spell, 9882} <- Abilities.wanted(log(6431, [0, 0])), do: spell) == [33_669]
    assert Abilities.designed_cast_objective(33_669) == 9882
  end

  test "the cast advances the fresh-water step of the player's quest" do
    unit = %{
      guid: 0x2000_0001,
      type: :player,
      position: {6091.6, -999.8, -900.3},
      rotation: {0.0, 0.0, 0.0},
      world_zone_id: 213,
      quests: log(5126, [12, 12, 0])
    }

    # Spell4Base 14933 is a client-side interaction (castMethod 5, ClientSideInteraction 60): the cast waits for
    # the client's answer, and its effects run when the interaction succeeds.
    {caster, actions} = Caster.cast(Caster.new(), %{spell4_id: @spell}, unit, 0)
    {:schedule, _limit, id} = List.last(actions)
    {caster, _} = Caster.client_side_interaction(caster, id, :started, unit, 100)
    {_caster, actions} = Caster.client_side_interaction(caster, id, :succeeded, unit, 2_500, %{unit: fn _ -> nil end})

    assert {:quest_advance_step, unit.guid, 5126, 2, 1} in actions
  end
end
