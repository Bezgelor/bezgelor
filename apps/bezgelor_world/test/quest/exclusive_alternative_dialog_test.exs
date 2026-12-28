defmodule BezgelorWorld.Quest.ExclusiveAlternativeDialogTest do
  @moduledoc """
  A quest giver offers no quest one of the quest's exclusive alternatives shuts out
  (`BezgelorWorld.Quest.ClientActivation`, Quest2 `questIdExclusionPreq0`-`2`, the columns
  `BezgelorWorld.Quest.QuestLog.shut_out_by/3` refuses the accept for).

  "From the Wreckage" (3479) and "Reporting for Duty" (3480) shut each other out, and so do the work orders
  of a board: each city's board gives the same work under another number, and a quest of one board names the
  same work's quest of the other as its exclusion (the Work Order Board 27676 of Whitevale names 10359 for
  its work order 10358).

  Of the eight Creature2 rows of 31341's shape (a `questIdGiven`, an activate spell and flags 65585: 18899,
  27676, 29576, 32277, 32280, 32281, 42463 and 63077), only the four work order boards' dialogs change:
  12 of each board's 18 work orders name a same-work quest of another city. The other four name no exclusion.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{ClientActivation, Info, QuestLog}

  @wreckage 3479
  @duty 3480
  @wreckage_giver 11_062
  @duty_giver 11_061
  @board 27_676
  @work_order 10_358
  @other_city 10_359

  defp offers?(creature_id, quests, quest_id),
    do: Enum.any?(ClientActivation.dialog(creature_id, quests), &match?({_, ^quest_id}, &1))

  test "the pair names each other in its exclusion columns" do
    {:ok, wreckage} = Info.get(@wreckage)
    {:ok, duty} = Info.get(@duty)

    assert Info.exclusions(wreckage) == [@duty]
    assert Info.exclusions(duty) == [@wreckage]
  end

  test "each giver offers its quest, and nothing once the other alternative is taken or done" do
    assert ClientActivation.dialog(@wreckage_giver, %{}) == [{:new, @wreckage}]
    assert ClientActivation.dialog(@duty_giver, %{}) == [{:new, @duty}]

    # Taken, achieved or done, the alternative keeps the giver quiet (its own copy shows the progress
    # only while that quest is in the log).
    for state <- [1, 2, 3] do
      refute offers?(@wreckage_giver, %{@duty => {state, []}}, @wreckage), "state #{state}"
      refute offers?(@duty_giver, %{@wreckage => {state, []}}, @duty), "state #{state}"
    end

    # An abandoned alternative doesn't shut the other out (`QuestLog.abandon/2` sets state 6).
    assert ClientActivation.dialog(@duty_giver, %{@wreckage => {6, []}}) == [{:new, @duty}]
  end

  test "a work order board offers no work order whose other city's copy the player has" do
    {:ok, info} = Info.get(@work_order)
    assert @other_city in Info.exclusions(info)

    assert offers?(@board, %{}, @work_order)
    refute offers?(@board, %{@other_city => {1, []}}, @work_order)
    refute offers?(@board, %{@other_city => {3, []}}, @work_order)

    # The board's other work orders, which name other work, are unaffected.
    assert ClientActivation.dialog(@board, %{@other_city => {1, []}}) != []
  end

  test "the dialog and the accept agree on which of the giver's quests an alternative shuts out" do
    # 3479's own Prerequisite entry (4106) keeps a level 25 Exile from taking it, so it is read as open
    # here: only the exclusion is under test.
    ctx = %{
      level: 25,
      faction: 167,
      race: 1,
      class: 1,
      visible_creatures: MapSet.new([@wreckage_giver]),
      meets_prerequisite: fn _ -> true end
    }

    for {state, excluded?} <- [{1, true}, {2, true}, {3, true}, {6, false}] do
      quests = %{@duty => {state, []}}

      log =
        QuestLog.new(
          if(state == 6,
            do: [],
            else: [%{id: @duty, state: state, flags: 0, objectives: [], reset: nil}]
          )
        )

      accepted? = match?({:ok, _, _}, QuestLog.accept(log, @wreckage, ctx))
      offered? = offers?(@wreckage_giver, quests, @wreckage)

      assert accepted? == not excluded?, "state #{state}: accept #{accepted?}"
      assert offered? == not excluded?, "state #{state}: dialog #{offered?}"
    end
  end
end
