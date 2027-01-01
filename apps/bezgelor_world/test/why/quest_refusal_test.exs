defmodule BezgelorWorld.Why.QuestRefusalTest do
  @moduledoc """
  The words the player is told for a refused quest accept or turn-in, and the server log line for it. One case
  per reason `BezgelorWorld.Quest.QuestLog.accept/3` and `complete/5` can return, plus the bags-full refusal.
  Pure: the snapshot is built by hand (`BezgelorWorld.Why.QuestRefusal`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Quest.{Info, QuestLog}
  alias BezgelorWorld.Why.QuestRefusal

  defp snap(quests \\ %{}, opts \\ []) do
    level = Keyword.get(opts, :level, 4)

    %{
      log: %QuestLog{quests: quests},
      character: %{id: 1, level: level, race: 1, class: 1, faction_id: 167},
      level: level,
      unit: %{},
      visible: MapSet.new(Keyword.get(opts, :visible, []))
    }
  end

  defp quest(id, state, objectives, reset \\ nil),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: reset}

  describe "taking a quest" do
    test "a quest the game does not know" do
      assert QuestRefusal.text(:accept, :invalid_quest, 999_999_999, snap()) ==
               "The game has no quest with that number."
    end

    test "a quest the player already has" do
      assert QuestRefusal.text(:accept, :already_in_progress, 3886, snap()) ==
               "You already have this quest."
    end

    test "a contract from the Contract Board" do
      assert QuestRefusal.text(:accept, :contract_not_counted, 9894, snap()) ==
               "This contract cannot be completed on this server yet. Please choose another one."
    end

    test "a quest already finished" do
      assert QuestRefusal.text(:accept, :already_completed, 3886, snap()) ==
               "You have already finished this quest."
    end

    test "a repeatable quest that is not reset yet names the time" do
      reset = ~U[2026-10-26 10:00:00Z]
      quests = %{3144 => quest(3144, 3, [], reset)}

      assert QuestRefusal.text(:accept, :not_reset, 3144, snap(quests)) ==
               "You can take this quest again after Oct 26, 10:00 UTC."
    end

    test "a quest of a live event that is closed" do
      assert QuestRefusal.text(:accept, :event_closed, 9829, snap()) ==
               "This quest is not available right now: its event is closed."
    end

    test "an item that does not start the quest" do
      assert QuestRefusal.text(:accept, :invalid_item, 3886, snap()) ==
               "The item you used does not start this quest."
    end

    test "no quest giver near" do
      assert QuestRefusal.text(:accept, :no_quest_giver, 3886, snap()) ==
               "The quest giver is not nearby. Move closer to them and try again."
    end

    test "a daily that cannot be finished here" do
      for op <- [:accept, :complete] do
        assert QuestRefusal.text(op, :daily_not_served, 9855, snap()) ==
                 "This daily quest cannot be completed on this server yet. Please choose another one."
      end
    end

    @tag skip: @needs_client_data
    test "a prerequisite the player does not meet, in the words of /c why" do
      # Quest 3148 needs level 10; the player is level 4.
      assert QuestRefusal.text(:accept, :prerequisites, 3148, snap()) ==
               "You cannot take this quest yet: needs level 10 (you are level 4)."
    end

    @tag skip: @needs_client_data
    test "a full quest log is one of the prerequisites" do
      # 40 active quests (GameFormula 655): the log has no room for another.
      ids = Enum.take(for(id <- 3000..4000, match?({:ok, _}, Info.get(id)), do: id), 40)
      quests = Map.new(ids, &{&1, quest(&1, 1, [])})
      text = QuestRefusal.text(:accept, :prerequisites, 3886, snap(quests))

      assert text =~ "You cannot take this quest yet:"
      assert text =~ "your quest log is full (40 quests); abandon one first"
    end

    test "the bags cannot hold the rewards" do
      assert QuestRefusal.text(:accept, :inventory_full, 3886, snap()) ==
               "Your bags are full. Free a slot for each item the quest gives, then try again."
    end
  end

  describe "handing a quest in" do
    test "a quest not in the log" do
      assert QuestRefusal.text(:complete, :not_found, 3886, snap()) ==
               "You do not have this quest in progress."
    end

    test "a quest finished before" do
      quests = %{3886 => quest(3886, 3, [])}

      assert QuestRefusal.text(:complete, :not_found, 3886, snap(quests)) ==
               "You have already finished this quest."
    end

    @tag skip: @needs_client_data
    test "a quest not finished names the objective still to do, as /c why does" do
      # 3886's checklist (5052, index 1) stands at 0 of 3; its SucceedCSI (5053, index 0) is done.
      quests = %{3886 => quest(3886, 1, [1, 0])}
      text = QuestRefusal.text(:complete, :not_achieved, 3886, snap(quests))

      assert text =~ "This quest is not finished yet. Still to do: "
      assert text =~ "(0 of 3)"
      assert String.ends_with?(text, ".")
    end

    test "a quest with nothing left to do says only that it is not finished" do
      quests = %{3886 => quest(3886, 1, [1, 3])}

      assert QuestRefusal.text(:complete, :not_achieved, 3886, snap(quests)) ==
               "This quest is not finished yet."
    end

    test "a turn-in by communicator that the quest does not allow" do
      assert QuestRefusal.text(:complete, :no_communicator, 3886, snap()) ==
               "This quest cannot be handed in by communicator. Hand it in to its receiver."
    end

    test "the receiver is not nearby" do
      quests = %{3886 => quest(3886, 2, [1, 3])}
      text = QuestRefusal.text(:complete, :no_quest_receiver, 3886, snap(quests))

      assert text =~ "The receiver of this quest is not nearby. Go to "
      assert text =~ " to hand it in."
    end

    test "a reward that is not one the quest offers" do
      assert QuestRefusal.text(:complete, :invalid_reward, 3886, snap()) ==
               "That reward is not one this quest offers."
    end

    test "a turn-in that starts the quest first uses the taking words" do
      assert QuestRefusal.text(:finish, :no_quest_giver, 3886, snap()) ==
               "The quest giver is not nearby. Move closer to them and try again."
    end

    test "every sentence is plain: no exclamation mark, and a full stop at the end" do
      quests = %{
        3886 => quest(3886, 1, [1, 0]),
        3144 => quest(3144, 3, [], ~U[2026-10-26 10:00:00Z])
      }

      reasons = [
        {:accept, :invalid_quest},
        {:accept, :already_in_progress},
        {:accept, :already_completed},
        {:accept, :not_reset},
        {:accept, :daily_not_served},
        {:accept, :step_not_counted},
        {:accept, :quest_not_served},
        {:accept, :no_hand_in},
        {:accept, :invalid_item},
        {:accept, :no_quest_giver},
        {:accept, :no_call},
        {:accept, :no_contract_board},
        {:accept, :contract_not_counted},
        {:accept, :too_many_contracts},
        {:complete, :no_contract_board},
        {:accept, :prerequisites},
        {:accept, :inventory_full},
        {:complete, :not_found},
        {:complete, :not_achieved},
        {:complete, :no_communicator},
        {:complete, :no_quest_receiver},
        {:complete, :invalid_reward},
        {:complete, :inventory_full},
        {:finish, :no_quest_giver}
      ]

      for {op, reason} <- reasons do
        id = if reason == :not_reset, do: 3144, else: 3886
        text = QuestRefusal.text(op, reason, id, snap(quests, visible: [11066]))

        refute text =~ "!", "#{op} #{reason}: #{text}"
        assert String.ends_with?(text, "."), "#{op} #{reason}: #{text}"
        assert String.length(text) < 240, "#{op} #{reason}: #{text}"
      end
    end
  end

  describe "the server log line" do
    test "tag, operation, quest, reason and character, in a fixed order" do
      assert QuestRefusal.log_line(:accept, 8962, :no_quest_giver, 42) ==
               "[Quest] refused op=accept quest=8962 reason=no_quest_giver character=42"

      assert QuestRefusal.log_line(:complete, 3886, :not_achieved, 42) ==
               "[Quest] refused op=turn_in quest=3886 reason=not_achieved character=42"

      assert QuestRefusal.log_line(:finish, 3886, :inventory_full, nil) ==
               "[Quest] refused op=turn_in quest=3886 reason=inventory_full character=none"
    end
  end
end
