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

  test "prerequisiteIdAnimState decides where there is one" do
    # The rift of the Ward of the Maker (68260): public event objective 4516 active and step 2 of quest 9792 open
    quest = [{9792, @accepted, [0, 0, 0, 0, 0, 0]}]
    sealed = [{9792, @accepted, [0, 0, 1, 0, 0, 0]}]
    defended = %{public_event_objectives: %{4516 => 1}}

    assert {:closed, _} = ClientGate.read(68_260, player(quest))
    assert ClientGate.read(68_260, player(quest, defended)) == :offered
    assert {:closed, _} = ClientGate.read(68_260, player(sealed, defended))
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
