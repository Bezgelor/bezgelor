defmodule BezgelorWorld.EntranceLevelsTest do
  @moduledoc """
  The lowest level an entrance takes (issue 922, report 2759: "Transport to the Positron", Creature2 32244,
  refused a level 25 player of "Expedition: Help Request", 6836).

  InstancePortal 24 says levels 26 to 32. The client lights the door for a player from level 25: the unit's
  `prerequisiteIdAnimState` is Prerequisite 19337, Level >= 25, and the quest that sends the player there is
  offered at 25 too. Every shiphand entrance whose two numbers differ has the unit's one or two lower, and the
  quest agrees with the unit. So an entrance takes a player from the lower of the two.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules

  defp minimum(creature_id) do
    {:ok, %{levels: {min, _max}}} = Instances.portal(creature_id)
    min
  end

  test "report 2759: the Transport to the Positron takes a player from level 25" do
    {:ok, portal} = Instances.portal(32_244)
    assert Rules.level_ok?(portal.levels, 25)
    refute Rules.level_ok?(portal.levels, 24)
  end

  # {unit, lowest level}: the Steady Traveler (portal 12, unit 10), the Gauntlet (40, 39), Space
  # Madness (30, 29).
  for {unit, level} <- [
        {23_765, 10},
        {36_642, 10},
        {51_752, 10},
        {51_805, 10},
        {49_827, 39},
        {46_003, 29},
        {51_705, 29}
      ] do
    test "entrance #{unit} takes a player from level #{level}, as its unit says" do
      assert minimum(unquote(unit)) == unquote(level)
    end
  end

  # The unit and the portal agree, or the unit names no level.
  for {unit, portal_id, level} <- [
        {22_988, 7, 17},
        {48_856, 67, 31},
        {48_857, 68, 31},
        {70_993, 228, 20},
        {51_593, 89, 30}
      ] do
    test "control: entrance #{unit} keeps its portal's lowest level, #{level}" do
      assert {unquote(level), _} = Rules.portal_levels(unquote(portal_id))
      assert minimum(unquote(unit)) == unquote(level)
    end
  end
end
