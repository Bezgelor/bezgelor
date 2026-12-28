defmodule BezgelorWorld.Quest.UnservedDialogTest do
  @moduledoc """
  A giver's dialog never lists one of the unserved rotating dailies (`Quest.UnservedDailies`): the accept
  refuses each of them (`:daily_not_served`), so a dialog that offered one would send the player to a refusal.
  The prerequisites of each quest are marked done, and a live event it belongs to is on, so that only the unserved
  check can refuse it.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ClientActivation, Info, QuestLog, Relations, UnservedDailies}

  test "for each unserved daily with a giver, the giver's dialog does not list it" do
    cases =
      for {quest_id, _} <- UnservedDailies.all(),
          giver <- Relations.givers(quest_id),
          do: {quest_id, giver}

    assert length(cases) > 0, "no unserved daily has a giver: the test would check nothing"

    for {quest_id, giver} <- cases do
      {:ok, info} = Info.get(quest_id)
      done = for p <- info.prerequisite_quests, into: %{}, do: {p, {3, []}}

      refute {:new, quest_id} in ClientActivation.dialog(giver, done),
             "the giver #{giver} lists #{quest_id}, which the accept refuses (:daily_not_served)"

      assert UnservedDailies.unserved?(quest_id)

      assert {:error, :daily_not_served} =
               QuestLog.accept(QuestLog.new(), quest_id, %{
                 now: ~U[2026-12-20 12:00:00Z],
                 faction: 166,
                 visible_creatures: MapSet.new(Relations.givers(quest_id)),
                 level: 50,
                 race: 1,
                 class: 1,
                 meets_prerequisite: fn _ -> true end,
                 live_event_on: fn _ -> true end,
                 item: nil
               })
    end
  end
end
