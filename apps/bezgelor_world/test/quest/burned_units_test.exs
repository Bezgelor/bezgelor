defmodule BezgelorWorld.Quest.BurnedUnitsTest do
  @moduledoc """
  What a quest has the player burn shows its fire (`BezgelorWorld.Quest.BurnedUnits`): the Dreg Tents of "Fire and
  Brimstone" (5609, GitHub #3959), the Cartel Slaver Shacks of "Fiery Vengeance" (4743, #1595), the Resistance Tents of
  "Painfully Predictable" (5376), the plague victims of "Ashes to Ashes" (5754) and the Surface Corruption of
  "Encroaching Corruption" (7782, #4094).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{BurnedUnits, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests, VisibilityGates}

  # {world, units to burn, their fire, how many}
  @placed [
    {870, [24_312], 24_415, 8},
    {51, [17_397], 17_672, 1},
    {51, [17_398], 17_673, 1},
    {51, [17_399], 17_674, 1},
    {51, [23_342], 30_054, 3},
    {22, [25_264, 25_265, 25_266, 25_267], 25_274, 8},
    {22, [39_082], 59_168, 32}
  ]

  for {world, units, fire, count} <- @placed do
    test "each unit of #{inspect(units)} has its fire #{fire} on its spot, with its checklist index" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(unquote(world))

      points = fn ids ->
        Enum.sort(for d <- defs, d.creature_id in ids, do: {d.quest_checklist_idx, d.position})
      end

      units = points.(unquote(units))
      assert length(units) == unquote(count)
      assert length(Enum.uniq_by(units, &elem(&1, 0))) == unquote(count)
      assert points.([unquote(fire)]) == units
    end
  end

  # The indices of the units of `fire` a player with `quest` sees, of units 0 to 3.
  defp burning(fire, quest) do
    zone = %{
      creatures:
        for bit <- 0..3, into: %{} do
          {bit, %{entity: %{creature_id: fire}, spawn_def: %{quest_checklist_idx: bit}}}
        end
    }

    log = QuestLog.new(List.wrap(quest))

    hidden =
      MapSet.union(
        VisibilityGates.hidden(zone, VisibilityGates.index(zone), log),
        VisibilityGates.checklist_hidden(zone, VisibilityGates.checklist_index(zone), log)
      )

    Enum.reject(0..3, &(&1 in hidden))
  end

  defp quest(id, state, objectives, bits),
    do: %{
      id: id,
      state: QuestLog.state(state),
      flags: 0,
      objectives: objectives,
      checklist: %{0 => bits},
      reset: nil
    }

  test "a Dreg Tent burns for who burned it, and all of them do once 5609 is achieved" do
    assert burning(24_415, nil) == []
    assert burning(24_415, quest(5609, :accepted, [0, 0], 0)) == []
    assert burning(24_415, quest(5609, :accepted, [1, 0], 0b0100)) == [2]
    # The three tents done, the kills not: the player's own three.
    assert burning(24_415, quest(5609, :accepted, [3, 0], 0b1011)) == [0, 1, 3]
    assert burning(24_415, quest(5609, :achieved, [3, 1000], 0b1011)) == [0, 1, 2, 3]
    # Given up: the quest stays in the log as Mentioned with its bits, and the fires go out.
    assert burning(24_415, quest(5609, :mentioned, [0, 0], 0b0100)) == []
    # Completed, and by a character from before the bits were kept.
    assert burning(24_415, quest(5609, :completed, [3, 1000], 0)) == [0, 1, 2, 3]
  end

  test "each shack burns by its own hidden step, and all do once 4743 is achieved" do
    fires = [17_672, 17_673, 17_674]
    seen = fn quest -> Enum.filter(fires, &(burning(&1, quest) != [])) end

    assert seen.(nil) == []
    assert seen.(quest(4743, :accepted, [0, 0, 0, 0], 0)) == []
    assert seen.(quest(4743, :accepted, [2, 0, 1, 1], 0b110)) == [17_673, 17_674]
    assert seen.(quest(4743, :achieved, [3, 1, 1, 1], 0b111)) == fires
    assert seen.(quest(4743, :completed, [3, 1, 1, 1], 0)) == fires
  end

  test "a Resistance Tent and a plague victim burn by their own bit" do
    assert burning(30_054, quest(5376, :accepted, [1, 0], 0b0010)) == [1]
    assert burning(30_054, quest(5376, :achieved, [3, 1000], 0b0111)) == [0, 1, 2, 3]

    assert burning(25_274, quest(5754, :accepted, [2], 0b1010)) == [1, 3]
    # The victims go with the hand-in (their own gate, 8517), and so do their fires.
    assert burning(25_274, quest(5754, :completed, [4], 0b1111)) == []
  end

  test "the Surface Corruption of 7782 and its fire change places with the corruption's own bit" do
    cleansing = fn count, bits -> %{quest(7782, :accepted, [1, count], 0) | checklist: %{1 => bits}} end

    assert burning(59_168, nil) == []
    assert burning(59_168, cleansing.(0, 0)) == []
    assert burning(59_168, cleansing.(2, 0b0101)) == [0, 2]
    assert burning(39_082, cleansing.(2, 0b0101)) == [1, 3]

    # Achieved and handed in: the whole village burns.
    assert burning(59_168, quest(7782, :achieved, [1, 8], 0)) == [0, 1, 2, 3]
    assert burning(39_082, quest(7782, :completed, [1, 8], 0)) == []
  end

  test "what burns stays in the view of who burned it" do
    for {_world, units, _fire, _count} <- @placed, unit <- units do
      assert BurnedUnits.fire(unit)
      assert PlayerQuests.kept_when_used?(unit)
    end

    refute BurnedUnits.fire(25_036)
    refute PlayerQuests.kept_when_used?(25_036)
  end
end
