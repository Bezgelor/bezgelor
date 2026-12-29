defmodule BezgelorWorld.Quest.Unknown15ObjectiveTest do
  @moduledoc """
  Objective type 15 (a kill cluster, `BezgelorWorld.Quest.KillClusters`): the objective's TargetGroup and text name the
  targets, not `data` ("What Must Be Done" 5922, found by the Dominion day-one run of #308).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations}

  test "What Must Be Done (5922): killing Lord Venator (26124) counts, a stranger does not" do
    {:ok, info} = Info.get(5922)
    objective = Enum.find(info.objectives, &(&1.type == 15))
    assert objective.data == 32_739
    assert objective.target_group == 7097

    assert ObjectiveRules.matches?(objective, {:kill, 26_124}, Relations.target_groups(26_124))
    refute ObjectiveRules.matches?(objective, {:kill, 12_345}, Relations.target_groups(12_345))
    refute ObjectiveRules.matches?(objective, {:activate, 26_124}, Relations.target_groups(26_124))
  end

  test "Caretaker Showdown (6972): Unknown10 with data 0 counts the Power Core of its TargetGroup killed or used" do
    {:ok, info} = Info.get(6972)
    objective = Enum.find(info.objectives, &(&1.type == 10))
    assert objective.data == 0
    assert objective.target_group == 4021

    groups = Relations.target_groups(33_721)
    assert ObjectiveRules.matches?(objective, {:kill, 33_721}, groups)
    assert ObjectiveRules.matches?(objective, {:activate, 33_721}, groups)
    refute ObjectiveRules.matches?(objective, {:kill, 12_345}, Relations.target_groups(12_345))
  end
end
