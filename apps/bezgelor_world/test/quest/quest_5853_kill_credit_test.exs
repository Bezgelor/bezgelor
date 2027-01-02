defmodule BezgelorWorld.Quest.Quest5853KillCreditTest do
  @moduledoc """
  The per-mille kill the class run recorded as "kill [26095] Destroy $m(creature=26095)" at 0/1000
  (drill round 20261105T151429-f28fd9d7). Its objective is 8856 (KillCreature, type 2, data 26095,
  count 3, dynamic: per mille). The objective belongs to quest 5884, which the d01 drill of quest 5853
  did not accept (its own objectives are the talk 8895, the altars 8896 and the sole step 8994). The
  kill credit itself: the Soulcore Interrogator is a Grunt (XpMultiplier 0.5), so a kill adds
  0.5 / 3 = 17%, rounded up to a whole percent (`BezgelorWorld.Quest.KillCredit`), and the sixth
  completes it. (Before the weighting each of three kills added a third.)
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @creature 26_095

  test "objective 8856 belongs to quest 5884, not to 5853" do
    {:ok, info} = Info.get(5884)
    assert Enum.any?(info.objectives, &(&1.id == 8856 and &1.data == @creature))
    {:ok, info5853} = Info.get(5853)
    refute Enum.any?(info5853.objectives, &(&1.id == 8856))
  end

  test "six kills of 26095, a Grunt, complete its per-mille objective (weighted by rank)" do
    {:ok, quest} = Info.get(5884)
    index = Enum.find_index(quest.objectives, &(&1.id == 8856))
    objective = Enum.at(quest.objectives, index)
    assert Info.dynamic?(objective)
    assert Info.max_progress(objective) == 1000

    info = %{character: %{id: nil, level: 28}, guid: 1, quests: QuestLog.new([%{id: 5884, state: 1, objectives: List.duplicate(0, length(quest.objectives))}])}

    progress =
      Enum.map_reduce(1..7, info, fn _kill, info ->
        {info, _out} = PlayerQuests.creature_killed(info, @creature)
        [%{objectives: objectives}] = QuestLog.active(info.quests)
        {Enum.at(objectives, index), info}
      end)
      |> elem(0)

    assert progress == [170, 340, 510, 680, 850, 1000, 1000]
  end
end
