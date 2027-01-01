defmodule BezgelorWorld.Path.ScanTargetsReferenceTest do
  @moduledoc """
  Scientist scan missions have an archived list of their targets: the creatures Jabbithole's database
  recorded for each mission (`scan_targets_reference.json`, `tools/ground_truth/jabbithole_scan_targets.py`).
  Where the client's table tags no creature with the mission and enough of the archived ones stand near it, the
  archived list is the mission's list, exactly; the name
  guess of `tools/tbl_extractor/path_mission_targets.py` is kept only where it is not. Before, the guess was
  always counted, so Moodie Mojo (1725) counted any Moodie object, and "BIOLOGY: Skeech Physiology" (648) did
  not count the Coldburrow Xenobreeder (36884), which the archive names and no spawn in our data places.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Paths
  alias BezgelorWorld.Path.Missions

  defp file(name),
    do:
      Path.join(Application.app_dir(:bezgelor_data, "priv/data"), name)
      |> File.read!()
      |> Jason.decode!()

  defp distance(a, b),
    do:
      Enum.zip(a, b) |> Enum.map(fn {p, q} -> (p - q) * (p - q) end) |> Enum.sum() |> :math.sqrt()

  test "Skeech Physiology counts the Coldburrow Xenobreeder (36884) and the Skeech it counted before" do
    # 36884 has no spawn in our data, so this mission keeps its name guess and gains the archived creature
    targets = Paths.scan_targets(648)
    assert 36_884 in targets
    assert 11_067 in targets
    assert 36_884 in Paths.scan_reference(648)
  end

  test "an archived list is the mission's list, exactly" do
    archived =
      for {mission, _} <- file("scan_targets_reference.json")["missions"],
          id = String.to_integer(mission),
          Paths.scan_basis(id) == "reference (Jabbithole archive)",
          do: id

    assert length(archived) > 100

    for id <- archived do
      assert Enum.sort(Paths.scan_targets(id)) == Enum.sort(Paths.scan_reference(id)),
             "mission #{id} does not count its archived list"
    end
  end

  # A unit is scanned once a visit, so a list needs as many units as the mission needs scans. They must stand
  # near the mission: the archive names creatures by name, and an id of it can be a namesake's elsewhere.
  test "an archived list that is used has enough units for the mission's scans within 600 units of it" do
    stands =
      for name <- ["creature_spawns.json", "creature_spawns_jabbithole.json"],
          zone <- file(name)["zone_spawns"],
          spawn <- zone["creature_spawns"],
          do: {spawn["creature_id"], zone["world_id"], spawn["position"]}

    designed =
      for s <- file("designed_spawns.json")["spawns"],
          do: {s["creature_id"], s["world_id"], s["position"]}

    stands = Enum.group_by(stands ++ designed, &elem(&1, 0))

    counts =
      for {mission, scan} <- file("path_mission_targets.json")["scans"],
          scan["basis"] == "reference (Jabbithole archive)" do
        needed =
          if scan["type"] == 2,
            do: 5,
            else: Missions.needed_for(Paths.mission(String.to_integer(mission)))

        %{"world" => world, "position" => place} = scan["location"]

        near =
          for creature <- scan["creatures"],
              {_, ^world, position} <- Map.get(stands, creature, []),
              distance(position, place) <= 600.0,
              do: creature

        {mission, length(near), needed}
      end

    assert Enum.filter(counts, fn {_, near, needed} -> near < needed end) == []
  end

  test "Eldan Buttons (709) keeps its four puzzle buttons: its archived panels are namesakes far away" do
    assert [19_627, 19_628, 19_629, 19_630] -- Paths.scan_targets(709) == []
  end

  test "Moodie Mojo (1725) counts the Darkloam Totem its archive names, not the Moodie objects" do
    assert Paths.scan_targets(1725) == [31_161]
    assert Paths.scan_basis(1725) == "reference (Jabbithole archive)"
  end

  # Four of its ten attack the beacon of the holdout 1766 and stand nowhere else. The name guess counted the Dreg in
  # the laboratory's tubes (33370) and a tent (24312) beside the archived ones.
  test "Dreg Decryption (1056) counts the Dreg its archive names, those of a holdout's waves among them" do
    assert Paths.scan_basis(1056) == "reference (Jabbithole archive)"
    targets = Paths.scan_targets(1056)
    assert Enum.sort(targets) == Enum.sort(Paths.scan_reference(1056))
    assert 24_140 in targets
    assert 32_065 in targets
    refute 33_370 in targets
    refute 24_312 in targets
  end

  # The name guess counted the people of Blackfrost, for the "Frost" in their name.
  test "Frost-Striped Pumera (872) counts pumera only" do
    assert Enum.sort(Paths.scan_targets(872)) == [19_893, 22_600, 22_605]
  end

  test "a mission whose archive is not used keeps its derived targets and gains the archived ones" do
    derived = file("path_mission_targets.json")["scans"]

    for {mission, entry} <- file("scan_targets_reference.json")["missions"],
        Map.has_key?(derived, mission),
        id = String.to_integer(mission),
        # (A list by hand leaves out the archive's namesakes: SCAN_TARGETS in path_mission_targets.py.)
        Paths.scan_basis(id) not in ["reference (Jabbithole archive)", "derived (list by hand)"] do
      targets = MapSet.new(Paths.scan_targets(id))

      assert MapSet.subset?(MapSet.new(derived[mission]["creatures"]), targets),
             "mission #{mission} lost a target"

      assert MapSet.subset?(MapSet.new(entry["creatures"]), targets),
             "mission #{mission} misses a recorded target"
    end
  end

  test "the file holds ids only: no creature names are carried" do
    for {mission, entry} <- file("scan_targets_reference.json")["missions"] do
      assert Map.keys(entry) == ["creatures"], "mission #{mission}"
      assert Enum.all?(entry["creatures"], &is_integer/1), "mission #{mission}"
    end
  end

  test "the recorded creatures are Creature2 rows" do
    for {_mission, %{"creatures" => ids}} <- file("scan_targets_reference.json")["missions"],
        id <- ids,
        do: assert({:ok, _} = BezgelorData.Store.get_creature_full(id), "creature #{id}")
  end
end
