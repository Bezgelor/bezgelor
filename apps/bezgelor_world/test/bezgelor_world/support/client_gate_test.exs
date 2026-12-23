defmodule BezgelorWorld.ClientGateTest do
  @moduledoc """
  The test helper that asks the client's own gates (`BezgelorWorld.ClientGate`), on one unit for each rule it reads.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.Quest.QuestLog

  @accepted 1
  @achieved 2

  defp player(quests \\ [], more \\ %{}) do
    log =
      for {id, state, objectives} <- quests,
          do: %{id: id, state: state, flags: 0, objectives: objectives, reset: nil}

    Map.merge(
      %{
        type: :player,
        level: 50,
        quests: QuestLog.new(log),
        auras: [],
        public_event_objectives: %{}
      },
      more
    )
  end

  test "a unit tied to a quest step is open while the quest is accepted and the step unfinished" do
    # The Mark IX Rocket Bike (17195): questAnimStateId 4670, questAnimObjectiveIndex 0
    {:ok, info} = BezgelorWorld.Quest.Info.get(4670)
    none = List.duplicate(0, length(info.objectives))
    mounted = List.replace_at(none, 0, 1)

    assert ClientGate.read(17_195, player([{4670, @accepted, none}])) == :offered
    assert {:closed, _} = ClientGate.read(17_195, player([{4670, @accepted, mounted}]))
    assert {:closed, _} = ClientGate.read(17_195, player([{4670, @achieved, none}]))
    assert {:closed, _} = ClientGate.read(17_195, player())
  end

  test "a unit tied to the quest and no step (index -1) is open as long as the quest is under way" do
    # The Phagelab Exhaust Vent (42197): questAnimStateId 8157, questAnimObjectiveIndex -1
    assert ClientGate.read(42_197, player([{8157, @accepted, [0]}])) == :offered
    assert ClientGate.read(42_197, player([{8157, @accepted, [9]}])) == :offered
    assert {:closed, _} = ClientGate.read(42_197, player([{8157, @achieved, [10]}]))
    assert {:closed, _} = ClientGate.read(42_197, player())
  end

  test "a unit of a checklist step is closed once its own bit is set, the others stay open" do
    # The Wretchfoot Idols (9889): questAnimStateId 3212, objective 0, ActivateTargetGroupChecklist, three to use
    log = [%{id: 3212, state: @accepted, flags: 0, objectives: [1], checklist: %{0 => 0b010}}]
    player = player([], %{quests: QuestLog.new(log)})

    assert ClientGate.read(9889, player, 0) == :offered
    assert {:closed, _} = ClientGate.read(9889, player, 1)
    assert ClientGate.read(9889, player, 2) == :offered
  end

  test "prerequisiteIdAnimState decides for a unit without a quest step" do
    # The rift of the Ward of the Maker (68260): public event objective 4516 active and step 2 of quest 9792 open
    quest = [{9792, @accepted, [0, 0, 0, 0, 0, 0]}]
    sealed = [{9792, @accepted, [0, 0, 1, 0, 0, 0]}]
    defended = %{public_event_objectives: %{4516 => 1}}

    assert {:closed, _} = ClientGate.read(68_260, player(quest))
    assert ClientGate.read(68_260, player(quest, defended)) == :offered
    assert {:closed, _} = ClientGate.read(68_260, player(sealed, defended))
  end

  test "a unit with a quest step and a prerequisiteIdAnimState wants both" do
    # The Scientific Supplies (33366): questAnimStateId 7032, objective 0, and prerequisite 2968, a Settler
    {:ok, info} = BezgelorWorld.Quest.Info.get(7032)
    none = List.duplicate(0, length(info.objectives))
    done = Enum.map(info.objectives, & &1.count)
    settler = %{path: 1}

    assert ClientGate.read(33_366, player([{7032, @accepted, none}], settler)) == :offered
    assert {:closed, _} = ClientGate.read(33_366, player([{7032, @accepted, none}], %{path: 0}))
    assert {:closed, _} = ClientGate.read(33_366, player([{7032, @achieved, done}], settler))
    assert {:closed, _} = ClientGate.read(33_366, player([], settler))
  end

  test "a closed activate slot closes the unit, and a unit without a gate is open" do
    # The Black Hoods' chopper (52811): tied to step 2 of quest 5112, its one spell asks that 5108 was taken
    step = {5112, @accepted, [1, 1, 0]}
    assert {:closed, _} = ClientGate.read(52_811, player([step]))
    assert ClientGate.read(52_811, player([step, {5108, 3, [1]}])) == :offered

    # Drusera's way back (68241)
    assert ClientGate.read(68_241, player()) == :offered
  end
end
