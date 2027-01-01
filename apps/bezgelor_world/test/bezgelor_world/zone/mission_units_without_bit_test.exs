defmodule BezgelorWorld.Zone.MissionUnitsWithoutBitTest do
  @moduledoc """
  "DEMOLITION: Warbots Need Gigawatts" (Soldier mission 3146, PathSoldierActivate 212): activate five Warbot Guards
  (52579) in Thayd, and five stand there. The mission counts one bit per unit, its QuestChecklistIdx, by which the client
  draws a guard done and offers it no more. The capture numbers four of them 0, 1, 2 and 4, and the one at the
  spaceport 255, "none" (#1218): used first, it set bit 0, and the guard with that bit could not be used any more.

  Two more Soldier missions of world 51 have such units: "RESCUE OP: Black Hood Operatives" (1844) and "RESCUE OP:
  Savin' Jabbits" (1864).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Zone.Creatures

  @warbot 52_579
  @mission 3146

  defp guards do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    Enum.filter(defs, &(&1.creature_id == @warbot))
  end

  # (the other four stand more than 250 m east of it)
  defp at_the_spaceport(guards), do: Enum.min_by(guards, &west(&1.position))

  defp west({x, _y, _z}), do: x
  defp west([x, _y, _z]), do: x

  test "the five Warbot Guards have a bit each, and the captured ones keep theirs" do
    guards = guards()

    assert guards |> Enum.map(& &1.quest_checklist_idx) |> Enum.sort() == [0, 1, 2, 3, 4]
    assert at_the_spaceport(guards).quest_checklist_idx == 3
  end

  test "using the guard at the spaceport first leaves the other four to use" do
    row = BezgelorData.Paths.mission(@mission)
    target = BezgelorData.Paths.target(row)
    guards = guards()
    first = at_the_spaceport(guards)

    progress = Missions.add_check(Missions.new(row), target, first.quest_checklist_idx)

    for other <- guards, other != first do
      refute Missions.bit?(progress, other.quest_checklist_idx), inspect(other.position)
    end

    done =
      for other <- guards, other != first, reduce: progress do
        acc -> Missions.add_check(acc, target, other.quest_checklist_idx)
      end

    assert done.completed
  end

  test "the units of the two rescue missions have a bit of their own" do
    for mission <- [1844, 1864] do
      target = mission |> BezgelorData.Paths.mission() |> BezgelorData.Paths.target()
      {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
      units = Enum.filter(defs, &Missions.targets?(target, &1.creature_id))

      assert length(units) >= target.count
      bits = Enum.map(units, & &1.quest_checklist_idx)
      assert Enum.all?(bits, &Missions.own_bit?/1), inspect(bits)
      assert bits == Enum.uniq(bits), inspect(bits)
    end
  end
end
