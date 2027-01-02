defmodule BezgelorWorld.DayOne.ScientistPlanTest do
  @moduledoc """
  What the day-one bot plans for Scientist path missions, from the data (`DayOne.ScientistPlan`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.DayOne.{Knowledge, ScientistPlan}

  defp mission(id), do: PathData.mission(id)

  defp units(creature, n, live \\ true), do: %{creature => List.duplicate(%{live: live}, n)}

  describe "scans left" do
    test "a Scan mission counts 20 percent a scan" do
      m = mission(3159)
      assert m.pathMissionTypeEnum == 2
      assert ScientistPlan.scans_left(m, 0) == 5
      assert ScientistPlan.scans_left(m, 20) == 4
      assert ScientistPlan.scans_left(m, 80) == 1
      assert ScientistPlan.scans_left(m, 100) == 0
    end
  end

  describe "checklist kinds" do
    test "a ScanChecklist counts one bit a scan, as many as the checklist says" do
      m = mission(709)
      assert m.pathMissionTypeEnum == 14
      assert ScientistPlan.scans_left(m, 0) == 4
      assert ScientistPlan.scans_left(m, 0b101) == 2
      assert ScientistPlan.scans_left(m, 0b1111) == 0
    end

    test "mission 3156 needs 8 scans: its eight wires are enough, two would be a gap" do
      spawns = Knowledge.spawns(51)
      assert {:ok, %{targets: [53_027], units: 8, scans: 8}} = ScientistPlan.scan_plan(mission(3156), 0, spawns)

      two = Map.update!(spawns, 53_027, &Enum.take(&1, 2))
      assert {:error, {:too_few_units, 2, 8}} = ScientistPlan.scan_plan(mission(3156), 0, two)
    end
  end

  describe "specimen survey (23)" do
    test "mission 1958 (Squirg) is four bits of units that spawn by the hundred" do
      m = mission(1958)
      assert m.pathMissionTypeEnum == 23
      assert ScientistPlan.scans_left(m, 0) == 4
      assert {:ok, %{scans: 4, units: units}} = ScientistPlan.scan_plan(m, 0, Knowledge.spawns(51))
      assert units >= 4
    end
  end

  describe "field study (20)" do
    test "mission 1686 needs a scan of the study's creatures for each of its seven checklist texts that are not empty" do
      m = mission(1686)
      assert m.pathMissionTypeEnum == 20
      assert ScientistPlan.scans_left(m, 0) == 7
      assert ScientistPlan.basis(m) == "derived"
      assert {:ok, %{scans: 7, units: units}} =
               ScientistPlan.scan_plan(m, 0, Knowledge.spawns(51))
      assert units >= 7
      # In another world nothing of it spawns.
      assert {:error, {:too_few_units, 0, 7}} =
               ScientistPlan.scan_plan(m, 0, Knowledge.spawns(49))
    end
  end

  describe "datacube discovery (24)" do
    test "mission 2167 (Galeras, Exile): twenty cubes, each with a holder in world 51" do
      m = mission(2167)
      assert m.pathMissionTypeEnum == 24
      assert {:ok, plan} = ScientistPlan.datacube_plan(m, 0, Knowledge.spawns(51))
      assert plan.needed == 20
      assert plan.left == 20
      assert map_size(plan.holders) == 20
      assert 19_672 in plan.holders[33]
    end

    test "found cubes are not left to find; all found is done" do
      m = mission(2167)
      assert {:ok, %{left: 3}} = ScientistPlan.datacube_plan(m, 17, Knowledge.spawns(51))
      assert {:error, :done} = ScientistPlan.datacube_plan(m, 20, Knowledge.spawns(51))
    end

    test "Whitevale has 23 reachable datacubes per faction, 16 of them shared" do
      m = mission(3103)
      spawns = Knowledge.spawns(51)
      assert {:ok, %{needed: 23, left: 23, holders: exile}} = ScientistPlan.datacube_plan(m, 0, spawns, 167)
      assert {:ok, %{needed: 23, left: 23, holders: dominion}} = ScientistPlan.datacube_plan(m, 0, spawns, 166)

      shared = Enum.to_list(105..110) ++ Enum.to_list(175..184)
      assert Enum.sort(Map.keys(exile)) == Enum.to_list(7..13) ++ shared
      assert Enum.sort(Map.keys(dominion)) == [59, 60, 62, 63, 64, 65, 66] ++ shared
      assert {:ok, %{needed: 30, left: 30}} = ScientistPlan.datacube_plan(m, 0, spawns)
    end

    test "in another world nothing is reachable" do
      assert {:error, {:unreached, 0, 20}} = ScientistPlan.datacube_plan(mission(2167), 0, Knowledge.spawns(22))
    end

    test "a missing Dominion holder leaves a reportable gap only for Dominion" do
      # Creature 23250 is the only holder of cube 59.
      spawns = Map.delete(Knowledge.spawns(51), 23_250)
      assert {:ok, %{needed: 23}} = ScientistPlan.datacube_plan(mission(3103), 0, spawns, 167)
      assert {:error, {:unreached, 22, 23} = gap} = ScientistPlan.datacube_plan(mission(3103), 0, spawns, 166)
      text = ScientistPlan.describe_gap(3103, gap)
      assert text =~ "23 datacube(s)"
      assert text =~ "only 22"
    end
  end

  describe "experimentation (22)" do
    test "mission 3107 names its experiment unit (XAS Microscope, one spawn in world 51)" do
      m = mission(3107)
      assert m.pathMissionTypeEnum == 22
      assert [{58_274, 1}] = ScientistPlan.experiment_units(m, Knowledge.spawns(51))
      assert [{58_274, 0}] = ScientistPlan.experiment_units(m, Knowledge.spawns(22))
    end

    test "the gap says the server does not model it" do
      text = ScientistPlan.describe_gap(3107, {:experiment, [{58_274, 1}]})
      assert text =~ "server gap"
      assert text =~ "first attempt"
      assert text =~ "58274"
    end
  end

  describe "scan plan" do
    test "mission 3159 (Osiric Totem): five scans need five live units" do
      m = mission(3159)
      assert {:ok, plan} = ScientistPlan.scan_plan(m, 0, units(53_082, 23))
      assert plan.targets == [53_082]
      assert plan.scans == 5
      assert plan.units == 23
    end

    test "fewer live units than scans is a gap, and a unit that does not spawn does not count" do
      m = mission(3159)
      assert {:error, {:too_few_units, 4, 5}} = ScientistPlan.scan_plan(m, 0, units(53_082, 4))
      assert {:error, {:too_few_units, 0, 5}} = ScientistPlan.scan_plan(m, 0, units(53_082, 9, false))
      assert {:ok, %{scans: 1}} = ScientistPlan.scan_plan(m, 80, units(53_082, 1))
    end

    test "a finished mission has nothing to plan" do
      assert {:error, :done} = ScientistPlan.scan_plan(mission(3159), 100, units(53_082, 23))
    end

    test "a mission whose data derives no target creature, and none recorded, is a gap (184)" do
      assert PathData.scan_targets(184) == []
      assert {:error, :no_targets} = ScientistPlan.scan_plan(mission(184), 0, %{})
    end

    test "a mission the tables give no target takes the ones Jabbithole recorded (778, Exile Whitevale)" do
      assert PathData.scan_reference(778) != []
      assert PathData.scan_targets(778) == PathData.scan_reference(778)
    end

    test "the basis says when the targets are a guess" do
      assert ScientistPlan.basis(mission(1887)) =~ "guess"
      assert ScientistPlan.basis(mission(1251)) == "derived"
    end

    test "with the world's real spawns: 3159 is playable in Galeras (world 51)" do
      assert {:ok, %{scans: 5, units: units}} = ScientistPlan.scan_plan(mission(3159), 0, Knowledge.spawns(51))
      assert units >= 5
    end
  end

  describe "gaps are worded for the report" do
    test "no targets and too few units" do
      assert ScientistPlan.describe_gap(778, :no_targets) =~ "no creature is derived"
      text = ScientistPlan.describe_gap(3156, {:too_few_units, 2, 8})
      assert text =~ "server gap"
      assert text =~ "8 scan(s)"
      assert text =~ "2 live unit(s)"
    end
  end
end
