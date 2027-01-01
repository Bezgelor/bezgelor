defmodule BezgelorWorld.Quest.TrappedAurinTest do
  @moduledoc """
  "A Fiery Escape" (6671, Celestion; GitHub #2758): "Rescue Trapped Aurin" in the Western (11515) and the Eastern Embertree
  (11516). Each step's TargetGroup is of type 9 and lists one id, 30923 (3665) and 30924 (3666). Read as creatures these are
  Frazzle and Frizz of Ellevar, so a Lopp stood in the burning tree and was the one to rescue, while the Trapped Aurin the
  capture has in both trees (31523 to 31526) counted nothing.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  @celestion 51
  @quest 6671
  # {the step's place in the quest, its marker, the Aurin in the tree}
  @trees [
    {1, 24_392, [31_523, 31_524]},
    {3, 24_393, [31_525, 31_526]}
  ]

  setup_all do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@celestion)
    {:ok, defs: defs}
  end

  defp near(defs, marker) do
    {:ok, l} = Store.get_world_location(marker)

    Enum.filter(defs, fn
      %{position: [x, _, z]} -> :math.sqrt((x - l.position0) ** 2 + (z - l.position2) ** 2) < 12.0
      _ -> false
    end)
  end

  defp rescued(objectives, creature_id) do
    info = %{
      character: %{id: nil, level: 7},
      quests:
        QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}]),
      guid: 1
    }

    {info, _out} = PlayerQuests.interacted(info, creature_id)
    [%{objectives: objectives}] = QuestLog.active(info.quests)
    objectives
  end

  test "the Aurin in each tree are the ones to rescue there", %{defs: defs} do
    for {index, marker, aurin} <- @trees do
      there = for d <- near(defs, marker), d.creature_id in aurin, uniq: true, do: d.creature_id
      assert Enum.sort(there) == aurin

      for id <- there do
        # (the steps before this one done)
        before = List.duplicate(1, index) ++ List.duplicate(0, 6 - index)
        assert Enum.at(rescued(before, id), index) == 1, "#{id}"
      end
    end
  end

  test "no Lopp of Ellevar stands in the trees", %{defs: defs} do
    refute Enum.any?(defs, &(&1.creature_id in [30_923, 30_924]))
  end
end
