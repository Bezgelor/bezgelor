defmodule BezgelorWorld.Quest.PlaceholderDataTest do
  @moduledoc """
  Quest steps whose `data` is also the number of an unrelated Creature2 (a nameless "[PH]" creature, the test
  unit, a world event's quest giver): the designed spawns are the units the step's TargetGroup names, and
  using one counts (`PLACEHOLDER_DATA` in tools/designed_spawns/generate.py).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, Relations}

  @golden_jabbit 52_465
  @recording_panel 52_589
  @exile_captives [22_581, 22_875, 22_877, 23_377]

  setup_all do
    Relations.warm()
    :ok
  end

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp near(creature_ids, world, location_id, radius) do
    {:ok, l} = Store.get_world_location(location_id)

    for s <- DesignedSpawns.for_world(world),
        s.creature_id in creature_ids,
        [x, y, z] = s.position,
        :math.sqrt((x - l.position0) ** 2 + (y - l.position1) ** 2 + (z - l.position2) ** 2) <=
          radius,
        do: s
  end

  defp counts?(objective, creature_id),
    do:
      ObjectiveRules.matches?(
        objective,
        {:activate, creature_id},
        Relations.target_groups(creature_id)
      )

  test "no designed spawn is the placeholder creature" do
    for {world, id, what} <- [
          {51, 1922, "a pile of mill parts in the Whistlewind Caverns (4985)"},
          {51, 2363, "Alyosh in Deadrock Prison (5386)"},
          {51, 4024, "a citizen of Gallow at the Grimhold Quarantine Zone (6901)"},
          {51, 2366, "a world event's quest giver on the clue tour of Whitevale (5079)"},
          {51, 2367, "a cauterizer on the clue tour of Whitevale (5079)"},
          {51, 2368, "a Skywatch Battlebot of Galeras on the clue tour of Whitevale (5079)"},
          {51, 36_553, "the Savage Coast Radar Dish in the Verdant Sanctuary (6963)"},
          {1061, 54_749, "Agent Lex, who gives no quest, beside the Explosives (9185)"},
          {1061, 1, "the test unit in the Gilded Fields (8993)"},
          {1061, 7933, "an undertaker of Malgrave in the Nursery (9014)"}
        ],
        do: refute(id in DesignedSpawns.creature_ids(world), what)
  end

  test "Clean Room (8993): a Golden Jabbit of the Gilded Fields counts for following it" do
    step = objective(8993, 16_257)
    assert counts?(step, @golden_jabbit)
    refute counts?(step, @recording_panel)
    # on the five captured stations of the quest, in marker 41377 (146.5 m wide) and round it
    assert length(near([@golden_jabbit], 1061, 41_377, 187.0)) == step.count
  end

  test "Science Without Bounds (9003): the Auric Gardens keep five jabbits of their own" do
    step = objective(9003, 16_514)
    assert counts?(step, @golden_jabbit)

    # on the five captured stations of the quest, up to 240 m from the step's point; those of 8993 are 400 m away or more
    assert length(near([@golden_jabbit], 1061, 42_381, 300.0)) == step.count
  end

  test "a Golden Jabbit stands on each captured station of 8993 and 9003, those on a stump at their own height" do
    stations =
      for s <- Store.get_creature_spawns(1061) |> elem(1) |> Map.get(:creature_spawns),
          s.creature_id == 52_475,
          do: s

    assert length(stations) == 10
    jabbits = for s <- DesignedSpawns.for_world(1061), s.creature_id == @golden_jabbit, do: s
    assert length(jabbits) == 10

    for %{position: position, id: id} <- stations do
      [x, y, z] = if is_tuple(position), do: Tuple.to_list(position), else: position

      assert jabbit =
               Enum.find(jabbits, fn %{position: [a, b, c]} ->
                 abs(a - x) + abs(b - y) + abs(c - z) < 0.1
               end)

      assert jabbit[:keep_height] == if(id in [1074, 1075, 1077, 1078, 1079], do: true)
    end
  end

  test "From Genesis to Revelations (9014): the fifth recording panel stands in the fifth observation room" do
    step = objective(9014, 16_300)
    assert counts?(step, @recording_panel)
    assert [_] = near([@recording_panel], 1061, 41_455, 1.0)

    captured =
      for s <- Store.get_creature_spawns(1061) |> elem(1) |> Map.get(:creature_spawns),
          s.creature_id == @recording_panel,
          do: s

    assert length(captured) + 1 == step.count
  end

  test "Due Process (5386): six Exile Captives in Deadrock Prison" do
    assert length(near(@exile_captives, 51, 16_494, 20.0)) == objective(5386, 7942).count
  end

  test "the unit each step's group names stands on the step's marker, alone, and using it counts" do
    for {world, quest, objective, unit, marker} <- [
          {51, 5079, 7217, 22_098, 15_108},
          {51, 5079, 7423, 22_116, 15_109},
          {51, 5079, 7424, 22_117, 15_110},
          {1061, 9185, 17_873, 57_124, 44_054}
        ] do
      step = objective(quest, objective)
      assert counts?(step, unit), "#{quest}: #{unit} does not count"

      # A step of one unit: it used to stand to the side, the stranger on the other.
      assert [spawn] = near([unit], world, marker, 1.0), "#{quest}: #{unit} is not on its marker"

      assert [^spawn] =
               Enum.filter(
                 DesignedSpawns.for_world(world),
                 &(&1.quest_id == quest and &1.label == spawn.label)
               )
    end
  end

  # The units that are the `data` of their step, not of its group, and that the step does speak of: the Loving Mutation
  # (8806, 8818) and Emcee Devin (9110).
  @outside_their_group [46_525, 53_682]

  test "a unit placed for the number in a step's data is one of the step's group" do
    strangers =
      for world <- [22, 51, 426, 870, 990, 1061, 1387, 1421, 1634, 2979],
          s <- DesignedSpawns.for_world(world),
          s.quest_id != nil and s.creature_id not in @outside_their_group,
          {:ok, info} <- [Info.get(s.quest_id)],
          o <- info.objectives,
          o.type == 5 and o.data == s.creature_id and o.target_group not in [0, nil],
          o.target_group not in Relations.target_groups(s.creature_id),
          # (the Augmentation Avatar stands there to be talked to, in the step before the fight of 6969)
          not Enum.any?(info.objectives, &(&1.id != o.id and &1.data == s.creature_id)),
          do: {world, s.quest_id, o.id, s.creature_id}

    assert strangers == []
  end

  test "The Reaper's Harvest (6901): escaping the blast is still done by being there" do
    assert ObjectiveRules.location_objective?(objective(6901, 12_933))
  end
end
