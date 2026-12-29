defmodule BezgelorWorld.Quest.TaskHandIn do
  @moduledoc """
  Tasks (Quest2 type 11) that nobody would take back: a new one is not handed out (`Quest.QuestLog.accept/3` answers
  `:no_hand_in`). A quest already in the log is left alone, and can be abandoned.

  A task needs no giver (the client offers it by itself), so nothing else keeps such a quest away: its steps can be
  done, but `QuestLog.complete/5` asks for a receiver in view, or a hand-in by communicator, and it has neither. Two
  kinds:

    * no creature receives it (Creature2 `questIdReceive00` to `24`), and it is not handed in to a call (Quest2 flags
      0x8 and 0x10000). "Jingle Sells" (9752, 9753) is one: its text sends the player back to Protostar's coordinator
      67507, whose row names two other quests. The answer comes from the client tables; there is no list;
    * its receiver has a row, but stands in no world. `absent/0` lists the ones with a title and a zone the client
      knows; `task_hand_in_test.exs` fails for one whose receiver stands: take it out of the list then.

  Not one of them: an imbuement quest, which the server gives and finishes (`BezgelorWorld.Imbuements`), and one that a
  communicator call brings, which is not in the client's own list. Left alone too: a task with Quest2 flag 0x1 ("The
  Dominion Legions" 8928), which may be completed without having been accepted. `QuestLog.complete/5` still asks for a
  receiver there, and 37 tasks with the flag have none; whether the client ever asks to complete one is not known.

  The rotating dailies without a receiver are in `Quest.UnservedDailies`; `Quest.QuestLog` asks there first. Designed
  (docs/design/designed-values.md, Quests).
  """

  alias BezgelorWorld.Imbuements
  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}

  @task 11

  @absent %{
    # Trick or Treat (Dominion): Connoisseur Nibbles
    9732 => 67_864,
    # Many Happy Returns (Dominion): the Gift Recoverbot
    9757 => 67_510,
    # Expedition: Arcterra (Exile): the terminal in Shiverskull Tower
    10_470 => 72_721,
    # OPERATION: White Storm (Dominion): the terminal in Shiverskull Tower
    10_471 => 72_722
  }

  @doc "Can the quest be handed out: is there somebody to hand it in to, or does it need nobody?"
  @spec offered?(Info.t()) :: boolean()
  def offered?(info) do
    not is_map_key(@absent, info.id) and
      (Info.field(info, :type) != @task or
         Info.auto_complete?(info) or
         Imbuements.quest?(info.id) or
         Info.communicator_received?(info) or
         Info.call_turn_in?(info) or
         Relations.receivers(info.id) != [] or
         QuestLog.call_quest?(info.id))
  end

  @doc "The tasks whose receiver has a row but stands in no world: the receiver, by quest."
  @spec absent() :: %{non_neg_integer() => non_neg_integer()}
  def absent, do: @absent
end
