defmodule BezgelorWorld.Quest.Type9KillTargetTest do
  @moduledoc """
  The creatures a TargetGroup of type 9 stands for are kill targets when a quest's kill objective uses the group: a
  Friendly To All creature (faction 219) is at peace unless it is one (`Faction.kill_target?/1`), and the kill targets
  were once built from the type 1 groups only (`BezgelorData.Paths.target_group_creatures/1` skipped type 9, which
  `Relations` reads as a creature list). Objective 4016 of quest 3083 uses group 810, whose own member 8924, a Captured
  Spy, is Friendly To All.

  "Purging the Truth(bound)" (5397, objective 7941) uses group 2362, whose members its text and its archived page
  replace: the Truthbound cultists are its kill targets, and the Moodie Mysticism beacon 22807 (Friendly To All, a
  Soldier holdout's of Deradune) that the group lists is none and stays at peace.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths
  alias BezgelorWorld.Faction

  @group 810
  @member 8_924
  @replaced_group 2362
  @sentinel 23_519
  @replaced_members [23_051, 22_890, 22_807, 22_809]
  @beacon 22_807
  @dominion 166
  @exile 167

  defp hostile?(faction, creature_id),
    do:
      Faction.units_hostile?(%{type: :player, faction: faction}, %{
        type: :creature,
        faction: 219,
        creature_id: creature_id
      })

  test "a type 9 TargetGroup lists its creatures" do
    assert @member in Paths.target_group_creatures(@group)
  end

  test "a Friendly To All member of a quest's type 9 kill group is a kill target and can be hit" do
    assert Faction.kill_target?(@member)
    assert hostile?(@dominion, @member)
    assert hostile?(@exile, @member)
  end

  test "the units that take the members' place are the kill targets, the members are not" do
    units = Paths.target_group_creatures(@replaced_group)
    assert @sentinel in units
    assert Faction.kill_target?(@sentinel)

    for id <- @replaced_members, do: refute(id in units, "#{id}")
    refute Faction.kill_target?(@beacon)
    # Nothing else asks for a kill of one of them, or of the Turbine Engine that Xenophobia's group (7090) lists: no other
    # quest, challenge, event, path mission or holdout.
    for id <- [22_890, 50_302], do: refute(Faction.kill_target?(id), "#{id} is a kill target")
    refute hostile?(@dominion, @beacon)
    refute hostile?(@exile, @beacon)
  end
end
