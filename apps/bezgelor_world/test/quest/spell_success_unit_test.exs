defmodule BezgelorWorld.Quest.SpellSuccessUnitTest do
  @moduledoc """
  A SpellSuccess objective (QuestObjectiveType 11) with a TargetGroup counts each unit once, as
  an activation does. "Flush the Ambush" (6625), objective 12521: "Use Decloaking Grenades to search
  Suspicious Bushes", Spell4 34684 on TargetGroup 3570 (Suspicious Bush 31054 and 31055), count 5.
  Player report: the bushes do not disappear when the grenade lands, so one bush can be searched
  again and again. Spell4 34684's Damage row (Spell4Effects 71605) is 200% of the target's maximum
  health (parameterType00 7, value 2.0): in retail the bush is gone after one grenade.

  The client's sequence: the quest is accepted, the grenade is cast at a bush (the cast's hit names
  the bush unit), then again at the same bush, then at another.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 6625
  @objective 12_521
  @grenade 34_684
  @bush 31_054

  defp info do
    {:ok, quest} = Info.get(@quest)
    count = length(quest.objectives)

    %{
      character: %{id: nil, level: 7},
      quests: QuestLog.new([%{id: @quest, state: 1, objectives: List.duplicate(0, count)}]),
      guid: 1
    }
  end

  defp progress(info) do
    {:ok, quest} = Info.get(@quest)
    index = Enum.find_index(quest.objectives, &(&1.id == @objective))
    [%{objectives: objectives}] = QuestLog.active(info.quests)
    Enum.at(objectives, index)
  end

  test "the data: the grenade objective names Spell4 34684 and the bushes' TargetGroup" do
    {:ok, quest} = Info.get(@quest)
    objective = Enum.find(quest.objectives, &(&1.id == @objective))
    assert objective.type == 11
    assert objective.data == @grenade
    assert objective.target_group == 3570
  end

  test "a grenade on the same bush counts once; another bush counts again" do
    bush_a = {{@bush, :first}, 300_000}
    bush_b = {{@bush, :second}, 300_000}

    {info, out} = PlayerQuests.spell_succeeded(info(), @grenade, [{@bush, bush_a, nil}])
    assert out != []
    assert progress(info) == 1

    {info, out} = PlayerQuests.spell_succeeded(info, @grenade, [{@bush, bush_a, nil}])
    assert out == []
    assert progress(info) == 1

    {info, _} = PlayerQuests.spell_succeeded(info, @grenade, [{@bush, bush_b, nil}])
    assert progress(info) == 2
  end

  test "a searched bush is spent for the player" do
    bush = {{@bush, :first}, 300_000}
    refute PlayerQuests.unit_spent?(info(), @bush, bush)

    {info, _} = PlayerQuests.spell_succeeded(info(), @grenade, [{@bush, bush, nil}])
    assert PlayerQuests.unit_spent?(info, @bush, bush)
    refute PlayerQuests.unit_spent?(info, @bush, {{@bush, :second}, 300_000})
  end

  test "a creature outside the TargetGroup credits nothing" do
    assert {_, []} =
             PlayerQuests.spell_succeeded(info(), @grenade, [
               {30_600, {{30_600, :ambusher}, 300_000}, nil}
             ])
  end
end
