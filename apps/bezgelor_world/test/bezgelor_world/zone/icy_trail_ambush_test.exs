defmodule BezgelorWorld.Zone.IcyTrailAmbushTest do
  @moduledoc """
  Hot on the Icy Trail (5079, Whitevale; GitHub #2651, report 3213): three clues (7217, 7423, 7424), then the hidden,
  optional kills of three Snowshadow Saboteurs (7781, Creature2 22128). The Saboteurs stood round the quest giver in
  Thermock Hold, an Exile town, for everyone. They now stand at the third clue and show only on its step.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  @quest 5079
  @saboteur 22_128
  # WorldLocation2 15110, the marker of "Locate the third clue somewhere in Whitespring Fields".
  @third_clue {4951.93, -931.54, -593.73}
  # Where report 3213 was filed, in Thermock Hold.
  @town {4533.1, -946.8, -634.7}

  defp saboteurs do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    Enum.filter(defs, &(&1.creature_id == @saboteur))
  end

  defp distance([x, _, z], {a, _, c}), do: :math.sqrt((x - a) ** 2 + (z - c) ** 2)

  defp hidden?(log) do
    zone = %{creatures: %{0 => %{entity: %{creature_id: @saboteur}}}}
    VisibilityGates.hidden(zone, VisibilityGates.index(zone), log) == MapSet.new([0])
  end

  defp log(objectives, state \\ 1),
    do:
      QuestLog.new([
        %{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}
      ])

  test "the three Saboteurs wait at the third clue, not in the town" do
    assert [_, _, _] = units = saboteurs()

    for unit <- units do
      assert distance(unit.position, @third_clue) <= 10.0
      assert distance(unit.position, @town) > 300.0
    end
  end

  test "nobody sees them without the quest, before the third clue's step, or once it is done" do
    assert hidden?(QuestLog.new())
    assert hidden?(log([0, 0, 0, 0, 0]))
    assert hidden?(log([1, 0, 0, 0, 0]))
    assert hidden?(log([1, 1, 1, 0, 0], 2))
    assert hidden?(log([1, 1, 1, 3, 0], 3))
  end

  test "they show while the third clue is the player's step" do
    refute hidden?(log([1, 1, 0, 0, 0]))
    refute hidden?(log([1, 1, 0, 2, 0]))
  end
end
