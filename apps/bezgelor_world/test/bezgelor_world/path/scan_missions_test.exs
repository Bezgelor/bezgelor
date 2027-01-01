defmodule BezgelorWorld.Path.ScanMissionsTest do
  @moduledoc """
  Every Scientist scan mission (Scan 2, ScanChecklist 14, FieldStudy 20, SpecimenSurvey 23) against what the
  client asks before it offers a scan (WildStar64.exe 0x140570c90): the list its type is looked up in, and the
  bit that must still be clear, the unit's own (0x140573dc0) or the objective's (0x140574160).
  """
  use ExUnit.Case, async: true

  import Bitwise

  alias BezgelorData.{Names, Paths, Store}
  alias BezgelorWorld.Path.{Missions, Scientist}
  alias BezgelorWorld.Zone.Creatures

  # The worlds that hold units of a scan checklist.
  @worlds [22, 51, 1061, 1387, 1421]

  defp missions(types) do
    for row <- Store.list(:path_missions),
        row.pathTypeEnum == 2 and row.pathMissionTypeEnum in types,
        do: row
  end

  defp world(row) do
    case Paths.episode(row.pathEpisodeId) do
      %{worldId: world} -> world
      _ -> nil
    end
  end

  defp units(row) do
    with world when world in @worlds <- world(row),
         {:ok, defs, _designed} <- Creatures.world_spawn_defs(world) do
      targets = Scientist.targets(row)
      Enum.filter(defs, &(&1.creature_id in targets))
    else
      _ -> []
    end
  end

  test "each type is marked in the list the client looks it up in" do
    for row <- missions([2, 14, 20, 23]), creature <- Scientist.targets(row) do
      object = row.objectId

      case {row.pathMissionTypeEnum, Scientist.marker(row, creature)} do
        {type, marker} when type in [2, 14] ->
          assert marker == {:creature_info, object}

        {20, marker} ->
          assert marker == {:field_study, object}

        {23, marker} ->
          assert {:specimen_survey, ^object, index} = marker
          assert index < Missions.needed_for(row)
      end
    end
  end

  test "a survey needs one scan for each text that is not empty" do
    for row <- missions([23]) do
      survey = Paths.row(:specimen_survey, row.objectId)

      texts =
        for i <- 0..9, Names.text(Map.get(survey, :"localizedTextIdObjective0#{i}")), do: i

      assert Missions.needed_for(row) == max(length(texts), 1), "mission #{row.id}"

      with [_ | _] = objectives <- Paths.survey_objectives(row.id) do
        assert length(objectives) == length(texts), "mission #{row.id}"
        ids = Enum.concat(objectives)
        assert ids == Enum.uniq(ids), "mission #{row.id}: a creature in two objectives"
        for id <- ids, do: assert({:ok, _} = Store.get_creature_full(id), "creature #{id}")
      end
    end
  end

  test "a survey counts each objective once and completes on the last" do
    for row <- missions([23]),
        objectives = Paths.survey_objectives(row.id),
        objectives != nil,
        Enum.all?(objectives, &(&1 != [])) do
      done =
        Enum.reduce(objectives, Missions.new(row), fn [creature | _], progress ->
          refute progress.completed
          step = Scientist.scan_step(row, progress, creature)
          progress = Missions.advance(progress, row, step)

          unless progress.completed,
            do: assert(Scientist.scan_step(row, progress, creature) == nil)

          progress
        end)

      assert done.completed, "mission #{row.id}"
    end
  end

  test "a scan checklist's units hold enough bits of their own, where enough of them stand" do
    short =
      for row <- missions([14]), units = units(row), units != [] do
        needed = Missions.needed_for(row)

        bits =
          for u <- units, b = u[:quest_checklist_idx], Missions.own_bit?(b), uniq: true, do: b

        {row.id, length(bits), min(needed, length(units))}
      end
      |> Enum.filter(fn {_id, bits, wanted} -> bits < wanted end)

    assert short == []
  end

  # (An interior is told with the zone maps.)
  @tag :zone_map
  test "each checklist and survey with a target in its episode can be completed there" do
    {finished, stuck} =
      for row <- missions([14, 23]), world(row) in @worlds, here = in_episode(row), here != [] do
        {row.id, here |> scan_all(row, Missions.new(row)) |> done?(row, here)}
      end
      |> Enum.split_with(&elem(&1, 1))

    assert stuck == []

    # Those that need the units' own end (`Scientist.all_held?/3`): without it they stop short.
    short =
      for {id, true} <- finished,
          row = Paths.mission(id),
          here = in_episode(row),
          not scan_all(here, row, Missions.new(row)).completed,
          do: id

    # The console puzzle of 3122 is not in the world. (The Air creatures of 3168 stand in their chamber since "Braving the
    # Elements", 9016, has every kind.)
    assert Enum.sort(short) == [3122]
  end

  # Twice over the units: one can wait for others (the panel of 3242).
  defp scan_all(units, row, progress) do
    Enum.reduce(units ++ units, progress, fn unit, progress ->
      case Scientist.scan_step(row, progress, unit.creature_id, unit[:quest_checklist_idx]) do
        {:bit, _} = step when row.pathMissionTypeEnum == 23 ->
          Missions.advance(progress, row, step)

        {:check, _} = step ->
          Missions.advance(progress, row, step)

        _ ->
          progress
      end
    end)
  end

  defp done?(progress, row, units) do
    progress.completed or
      Scientist.all_held?(
        row,
        progress,
        for(u <- units, do: {u.creature_id, u[:quest_checklist_idx]})
      )
  end

  defp in_episode(row) do
    world = world(row)

    for unit <- units(row),
        area = unit[:area_id] || 0,
        area == 0 or episode?(area, row) or interior?(world, unit, row),
        do: unit
  end

  defp episode?(zone, row),
    do: match?(%{id: id} when id == row.pathEpisodeId, Paths.episode_for_zone(2, zone))

  defp interior?(world, unit, row) do
    [x, y, z] = if is_tuple(unit.position), do: Tuple.to_list(unit.position), else: unit.position

    with {:ok, map_zone} <- BezgelorData.ZoneMap.zone_at(world, {x, y, z}),
         {:ok, zone} <- BezgelorProtocol.WorldZone.interior_at(world, {x, y, z}, map_zone) do
      episode?(zone, row)
    else
      _ -> false
    end
  end

  test "a journal object only a scan checklist counts keeps the index of its entry (40012)" do
    {:ok, defs, _} = Creatures.world_spawn_defs(22)
    assert [0] = for(d <- defs, d.creature_id == 40_012, do: d.quest_checklist_idx)
  end

  test "scanning a checklist's units in any order leaves every other unit open" do
    for row <- missions([14]), units = units(row), length(units) >= Missions.needed_for(row) do
      Enum.reduce_while(Enum.reverse(units), Missions.new(row), fn unit, progress ->
        bit = unit[:quest_checklist_idx]

        case Scientist.scan_step(row, progress, unit.creature_id, bit) do
          nil ->
            {:cont, progress}

          step ->
            new = Missions.advance(progress, row, step)

            if Missions.own_bit?(bit),
              do:
                assert(
                  new.objective_flags == (progress.objective_flags ||| 1 <<< bit),
                  "mission #{row.id}"
                )

            if new.completed, do: {:halt, new}, else: {:cont, new}
        end
      end)
      |> then(&assert(&1.completed, "mission #{row.id} cannot be completed"))
    end
  end

  # The client draws a checklist's markers from the mission's QuestDirection: the entry of a bit goes once the bit
  # is set. "DREDplex Weapon Designs" (2132, #3528): fourteen terminals, ten scans.
  test "each DREDplex terminal has the index of its own marker, and any ten of the fourteen finish 2132" do
    row = Paths.mission(2132)
    # (Not the DREDplex Cannon 37482, which has the index of the first terminal.)
    assert Enum.sort(Scientist.targets(row)) == [37_471, 37_473]
    terminals = for u <- units(row), u.creature_id in [37_471, 37_473], do: u
    entries = Enum.map(Store.quest_direction_locations(row.questDirectionId), &location/1)

    assert Enum.sort(Enum.map(terminals, & &1.quest_checklist_idx)) == Enum.to_list(0..13)

    for u <- terminals,
        do: assert(flat(u.position, Enum.at(entries, u.quest_checklist_idx)) < 1.5)

    for skip <- 0..13 do
      order = Enum.drop(terminals, skip) ++ Enum.take(terminals, skip)

      {done, scanned} =
        Enum.reduce(Enum.take(order, 10), {Missions.new(row), 0}, fn u, {progress, set} ->
          refute progress.completed
          bit = u.quest_checklist_idx
          assert {:check, ^bit} = Scientist.scan_step(row, progress, u.creature_id, bit)
          next = Missions.advance(progress, row, {:check, bit})
          assert next.objective_flags == (set ||| 1 <<< bit)
          {next, next.objective_flags}
        end)

      assert done.completed
      assert Missions.popcount(scanned) == 10
    end
  end

  # "Scan Eldan Information Construct": the hologram beside each construct is its picture and was marked as a target too.
  test "Terminite Mutations (1182) is scanned on the five constructs of its markers, not on their holograms" do
    row = Paths.mission(1182)
    assert Enum.sort(Scientist.targets(row)) == [25_040, 40_876]
    assert Scientist.scan_step(row, Missions.new(row), 36_849, 0) == nil

    entries = Enum.map(Store.quest_direction_locations(row.questDirectionId), &location/1)
    assert length(entries) == 5

    constructs =
      for entry <- entries do
        assert [unit] = for(u <- units(row), flat(u.position, entry) < 3.0, do: u)
        unit
      end

    done =
      Enum.reduce(constructs, Missions.new(row), fn unit, progress ->
        refute progress.completed
        bit = unit.quest_checklist_idx
        assert {:check, ^bit} = Scientist.scan_step(row, progress, unit.creature_id, bit)
        Missions.advance(progress, row, {:check, bit})
      end)

    assert done.completed
  end

  # The same for the missions whose units the capture lacks (tools/designed_spawns/scan_units.py). Each clue is on its
  # marker, but the Door Controls and the Cryo Pod stand a few metres from theirs.
  test "each Sparking Wire and each clue aboard the ships has the index of its marker" do
    for {id, count} <- [{3156, 8}, {3218, 5}, {3225, 5}] do
      row = Paths.mission(id)
      entries = Enum.map(Store.quest_direction_locations(row.questDirectionId), &location/1)
      here = for u <- units(row), Enum.any?(entries, &(flat(u.position, &1) < 6.0)), do: u

      assert Enum.sort(Enum.map(here, & &1.quest_checklist_idx)) == Enum.to_list(0..(count - 1))
      for u <- here, do: assert(flat(u.position, Enum.at(entries, u.quest_checklist_idx)) < 6.0)
      assert Missions.needed_for(row) == count
    end
  end

  @tag :zone_map
  test "a Scan mission of the captured worlds has the five units of its five scans, but for 1693" do
    short =
      for row <- missions([2]),
          world(row) in [22, 51, 1061],
          length(in_episode(row)) < 5,
          do: row.id

    assert short == [1693]

    row = Paths.mission(1693)
    four = for u <- in_episode(row), do: {u.creature_id, u[:quest_checklist_idx]}
    assert length(four) == 4
    refute Scientist.all_held?(row, %{Missions.new(row) | objective_flags: 60}, four)
    assert Scientist.all_held?(row, %{Missions.new(row) | objective_flags: 80}, four)

    # As many units as the zone asks for are never held by an open mission: with five there it takes the fifth scan.
    asked = List.duplicate({31_370, nil}, Scientist.units_asked(row))
    refute Scientist.all_held?(row, %{Missions.new(row) | objective_flags: 80}, asked)
  end

  test "the Hoogle Stones (3184) are eighteen statues of the client's map, and the totem is none" do
    stones = units(Paths.mission(3184))
    assert length(stones) == 18
    assert Enum.all?(stones, &(&1.creature_id in [54_358, 54_359]))
    assert stones |> Enum.map(& &1.active_prop_id) |> Enum.uniq() |> length() == 18
  end

  defp location(id) do
    {:ok, w} = Store.get_world_location(id)
    {w.position0, w.position1, w.position2}
  end

  defp flat(position, {x2, _, z2}) do
    [x, _, z] = if is_tuple(position), do: Tuple.to_list(position), else: position
    :math.sqrt((x - x2) ** 2 + (z - z2) ** 2)
  end

  # The four Galeras puzzle buttons are near one another. Other scan targets in the
  # same world have their own indices, but scanning a button must leave its peers open.
  test "each Eldan Button credits its own scan and the four finish mission 709" do
    row = Paths.mission(709)
    buttons = for u <- units(row), u.creature_id in 19_627..19_630, do: u
    assert Enum.sort(Enum.map(buttons, & &1.creature_id)) == Enum.to_list(19_627..19_630)

    for first <- buttons do
      order = [first | List.delete(buttons, first)]

      done =
        Enum.reduce(order, Missions.new(row), fn unit, progress ->
          refute progress.completed
          bit = unit.quest_checklist_idx
          assert {:check, ^bit} = Scientist.scan_step(row, progress, unit.creature_id, bit)
          next = Missions.advance(progress, row, {:check, bit})
          assert next.objective_flags == (progress.objective_flags ||| 1 <<< bit)

          unless next.completed do
            assert Scientist.scan_step(row, next, unit.creature_id, bit) == nil
          end

          next
        end)

      assert done.completed
      assert (done.objective_flags &&& 15) == 15
    end
  end

  test "Power of the Resonator (3242): seven units, the panel last" do
    row = Paths.mission(3242)
    assert Enum.sort(Scientist.targets(row)) == [56_558, 56_563, 56_579, 64_849]

    bits = for u <- units(row), do: {u.creature_id, u.quest_checklist_idx}

    assert Enum.sort(bits) ==
             [
               {56_558, 0},
               {56_558, 1},
               {56_558, 2},
               {56_558, 3},
               {56_563, 5},
               {56_579, 11},
               {64_849, 4}
             ]

    # The panel and the controllers stand for the map's consoles: unbound, the client draws both.
    consoles =
      for u <- units(row), u.creature_id != 56_558, do: {u.creature_id, u[:active_prop_id]}

    assert Enum.sort(consoles) == [
             {56_563, 4_483_352},
             {56_579, 4_459_480},
             {64_849, 4_480_711}
           ]

    progress = Missions.new(row)
    assert Scientist.scan_step(row, progress, 56_579, 11) == nil
    assert Scientist.scan_step(row, %{progress | objective_flags: 0b011111}, 56_579, 11) == nil

    powered = %{progress | objective_flags: 0b111111}
    assert Scientist.scan_step(row, powered, 56_579, 11) == {:check, 11}
    assert Missions.advance(powered, row, {:check, 11}).completed
  end

  test "the Data Screens' hints leave one code, the keypad's" do
    hints = BezgelorWorld.Scripts.PowerOfTheResonator.Screens.hints()
    assert hints |> Map.values() |> Enum.sort() == [619_610, 619_612, 619_614, 619_616]

    for text <- Map.values(hints),
        line = BezgelorWorld.Scripts.PowerOfTheResonator.Screens.one_line(text) do
      assert line != ""
      refute line =~ "\\n"
    end

    codes =
      for a <- 0..9,
          b <- 0..9,
          c <- 0..9,
          a + c < 12 and abs(b - c) == 2,
          b + c > 6 and abs(a - b) == 6,
          b * c > 49 and a + b < 9,
          do: a * 100 + b * 10 + c

    assert codes == [179]
  end
end
