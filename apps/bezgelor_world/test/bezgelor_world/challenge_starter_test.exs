defmodule BezgelorWorld.ChallengeStarterTest do
  @moduledoc """
  The units that start a challenge (`Challenge.started_by/1`), by what the client offers for use.
  Players' reports #3208, #3210, #3211 and #3207: the Collegium Creature Catcher of Illium could not be
  used, Back to Basic ran out at once on the walk up to Drill Sergeant Corvia, Help Wanted started late.

  The client offers a unit for use only while its Creature2 conditions hold. Those of the Creature
  Catcher (40682, prerequisite 22235) ask that Experiment Escapees is not unlocked, and we unlocked it
  on entering Illium. Those of the sergeant (56446) ask that Back to Basic does not run, and we started
  it at 30 units from her.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.{Challenge, DesignedSpawns}

  @escapees 703
  @catcher 40_682
  @back_to_basic 956
  @sergeant 56_446
  @help_wanted 708
  @imbiron 40_533
  @hear_ye 457
  @vollos 31_432
  @war_banners 309
  @torch 25_649

  # Illium, Legion's Way and its Obstacle Course; Lightreach Mission; Bloodtalon Perch.
  @illium 2191
  @legions_way 2194
  @course 4429
  @lightreach 327
  @perch 583

  # {challenge, its starters}: the ones the client stops offering once the challenge is unlocked.
  @unlocked_by_starter [
    {63, [57_121]},
    {208, [22_133]},
    {309, [25_649]},
    {411, [29_071]},
    {417, [29_495]},
    {431, [29_741]},
    {455, [31_408]},
    {457, [31_432]},
    {466, [31_581]},
    {514, [33_598]},
    {522, [34_184]},
    {529, [33_805]},
    {545, [35_073]},
    {557, [35_384]},
    {575, [36_551]},
    {606, [36_952]},
    {703, [40_682]},
    {977, [47_132]},
    {1003, [52_789]},
    {1004, [54_474]},
    {1006, [53_552]},
    {1089, [59_820]}
  ]
  # The ones whose unit starts them by its script (`Challenge.start_scripted/4`) and is offered only before.
  @unlocked_by_script [{991, [50_595]}, {1091, [59_687]}]

  # The ones it offers while the challenge is unlocked and does not cool down.
  @started_when_unlocked [
    {47, 18_389},
    {182, 21_162},
    {442, 30_003},
    {488, 32_242},
    {496, 32_248},
    {690, 39_948},
    {708, 40_533},
    {956, 56_446},
    {981, 67_573},
    {1038, 60_070},
    {1079, 56_511},
    {1134, 72_373}
  ]
  @not_placed [18_811, 29_120, 31_430, 36_384, 45_416]

  defp ctx(zones, position \\ {0.0, 0.0, 0.0}), do: %{zones: zones, position: position}

  defp use_of(creature), do: {:activate, creature, Challenge.creature_groups(creature)}

  defp unlocked?(s, id), do: match?(%{unlocked: true}, s.records[id])

  defp placed do
    designed = for {_world, defs} <- DesignedSpawns.all(), d <- defs, do: d.creature_id

    for world <- Store.list(:creature_spawns),
        key <- [:creature_spawns, :object_spawns],
        spawn <- Map.get(world, key) || [],
        into: MapSet.new(designed),
        do: spawn.creature_id
  end

  describe "the rule" do
    test "leaves out what a script starts: the juice (1039, 1051), the delivery cannons (1032), the race (511) and the temple's consoles (532)" do
      for id <- [1039, 1051, 1032, 511, 532], do: assert(Challenge.starters(id) == [], "challenge #{id}")
      for cannon <- [53_718, 53_719], do: assert(Challenge.started_by(cannon) == [])
      # (The client offers the terminal on a condition of the challenge, and it is only the way to it.)
      assert Challenge.started_by(31_372) == []
    end

    test "names the starters the client offers" do
      for {id, creatures} <- @unlocked_by_starter, creature <- creatures do
        assert id in Challenge.started_by(creature), "#{creature} does not start #{id}"
        assert Challenge.unlocked_by_starter?(id), "#{id} is not unlocked by its starter"
      end

      for {id, creature} <- @started_when_unlocked do
        assert id in Challenge.started_by(creature), "#{creature} does not start #{id}"
        refute Challenge.unlocked_by_starter?(id), "#{id} would stay locked"
      end
    end

    test "keeps no other challenge locked" do
      assert for(%{id: id} <- Store.list(:challenges), Challenge.unlocked_by_starter?(id), do: id)
             |> Enum.sort() ==
               Enum.sort(Enum.map(@unlocked_by_starter ++ @unlocked_by_script, &elem(&1, 0)))
    end

    test "keeps a challenge locked only when its starter is placed" do
      placed = placed()

      for {id, creatures} <- @unlocked_by_starter ++ @unlocked_by_script do
        assert Enum.any?(creatures, &(&1 in placed)), "no starter of #{id} is placed"
      end

      for creature <- @not_placed, creature not in placed do
        assert Challenge.started_by(creature) == []
      end
    end

    test "leaves out a unit its challenge counts, one the client cannot offer and a challenge whose rows do not say what counts" do
      # The cups of "Don't Drink the Juice" (1039, 1051): their script starts it, never for a player in combat.
      for cup <- [53_779, 54_602], do: assert(Challenge.started_by(cup) == [])

      # Webwood Cocktail Party 516 counts 33691; Super Sprinter Annalia 52736 has no activate spell.
      assert Challenge.started_by(33_691) == []
      assert Challenge.started_by(52_736) == []
      # The rows of 183, 325 and 433 do not say what counts.
      for creature <- [21_202, 26_377, 29_862], do: assert(Challenge.started_by(creature) == [])
      assert Challenge.started_by(0) == []
      assert Challenge.started_by(999_999) == []
    end
  end

  describe "Experiment Escapees (703)" do
    test "entering Illium leaves it locked, and the Creature Catcher unlocks and starts it" do
      {s, _} = Challenge.zones_entered(%Challenge{}, [@illium], 0)
      refute unlocked?(s, @escapees), "unlocked: the client offers no use of the catcher"
      # Another challenge of Illium still unlocks there.
      assert unlocked?(s, 709)

      {s, out} = Challenge.event(s, use_of(@catcher), 1_000, ctx([@illium]))
      assert unlocked?(s, @escapees)
      assert s.active[@escapees].count == 0
      assert Enum.any?(out, &match?({:save, @escapees, %{unlocked_at: _}}, &1))
    end

    test "the catcher starts nothing outside Illium" do
      {s, _} = Challenge.event(%Challenge{}, use_of(@catcher), 1_000, ctx([@lightreach]))
      refute unlocked?(s, @escapees)
      refute Challenge.active?(s, @escapees)
    end

    test "walking into the circle its creatures are in does not start it" do
      info = Challenge.info(@escapees)
      {:ok, wl} = BezgelorData.get_world_location(info.indicator)
      circle = {wl.position0, wl.position1, wl.position2}

      s = walk_in(%Challenge{}, [@illium], circle)
      refute Challenge.active?(s, @escapees)
    end
  end

  describe "Back to Basic (956)" do
    @beside_her {-3009.5, -905.2, -533.8}
    @course_zones [@course, @legions_way, @illium]

    test "the walk up to Drill Sergeant Corvia does not start it, her use does" do
      {s, _} = Challenge.zones_entered(%Challenge{}, @course_zones, 0)
      assert unlocked?(s, @back_to_basic)

      s = walk_in(s, @course_zones, @beside_her)
      refute Challenge.active?(s, @back_to_basic), "started: the client offers no use of her"

      {s, _} =
        Challenge.event(s, use_of(@sergeant), 5_000, ctx(@course_zones, @beside_her))

      assert Challenge.active?(s, @back_to_basic)
    end

    test "her use starts nothing while it is on cooldown" do
      {s, _} = Challenge.zones_entered(%Challenge{}, @course_zones, 0)

      record = %{s.records[@back_to_basic] | cooldown_until: 60_000}
      s = %{s | records: Map.put(s.records, @back_to_basic, record)}

      {s, _} = Challenge.event(s, use_of(@sergeant), 5_000, ctx(@course_zones, @beside_her))
      refute Challenge.active?(s, @back_to_basic)
    end
  end

  test "Help Wanted (708) starts on the use of Sommelier Imbiron, not in place of a running one" do
    zones = [@legions_way, @illium]
    {s, _} = Challenge.zones_entered(%Challenge{}, zones, 0)

    {started, _} = Challenge.event(s, use_of(@imbiron), 1_000, ctx(zones))
    assert Challenge.active?(started, @help_wanted)

    # Another General challenge runs: it goes on.
    {s, _} = Challenge.activate(s, @back_to_basic, 1_000, %{force: true})
    {s, _} = Challenge.event(s, use_of(@imbiron), 2_000, ctx(zones))
    assert Challenge.active?(s, @back_to_basic)
    refute Challenge.active?(s, @help_wanted)
  end

  test "Hear Ye, Hear Ye (457) starts on the use of Priest Cathus Vollos, who is offered while it is locked" do
    {s, _} = Challenge.zones_entered(%Challenge{}, [@lightreach], 0)
    refute unlocked?(s, @hear_ye)

    {s, _} = Challenge.event(s, use_of(@vollos), 1_000, ctx([@lightreach]))
    assert Challenge.active?(s, @hear_ye)
  end

  # Retail: the player stands beside the torch, uses it, and the challenge comes up at 0 of 6
  # (https://www.youtube.com/watch?v=rbgoos4ydQk&t=961).
  test "Falkrin War Banners (309) starts on the use of its torch, not on the way into Bloodtalon Perch" do
    at_the_torch = {-4508.5, -857.4, -1823.5}
    {s, _} = Challenge.zones_entered(%Challenge{}, [@perch], 0)

    s = walk_in(s, [@perch], at_the_torch)
    refute unlocked?(s, @war_banners)
    refute Challenge.active?(s, @war_banners)

    {s, _} = Challenge.event(s, use_of(@torch), 3_000, ctx([@perch], at_the_torch))
    assert unlocked?(s, @war_banners)
    assert s.active[@war_banners].count == 0
  end

  test "no challenge with a placed starter starts on a walk into its start place" do
    started =
      for {id, starters} <- @unlocked_by_starter ++ @started_when_unlocked,
          {:ok, row} = Store.get_challenge(id),
          area =
            if(row.worldZoneIdRestriction > 0,
              do: row.worldZoneIdRestriction,
              else: row.worldZoneId
            ),
          location <-
            Enum.uniq([row.worldLocation2IdStartLocation, row.worldLocation2IdIndicator]),
          {:ok, wl} <- [BezgelorData.get_world_location(location)],
          {s, _} = Challenge.unlock(%Challenge{}, id, 0),
          s = walk_in(s, [area], {wl.position0, wl.position1, wl.position2}),
          Challenge.active?(s, id),
          do: {id, starters}

    assert started == []
  end

  describe "a challenge whose unit's script starts it" do
    # Holo-Visions in Western Grimvault (2121; its crashed ship is 2751), Eldan Echoes in Star-Comm Basin.
    @holo_visions 991
    @ship [2751, 2121]
    @eldan_echoes 1091
    @basin [4197]

    test "stays locked on entering its area, and the start unlocks it" do
      for {id, zones, other} <- [{@holo_visions, @ship, 994}, {@eldan_echoes, @basin, 1093}] do
        {s, _} = Challenge.zones_entered(%Challenge{}, zones, 0)
        refute unlocked?(s, id), "#{id} is unlocked: the client offers no use of its unit"
        assert unlocked?(s, other)

        {s, out} = Challenge.start_scripted(s, id, 1_000, ctx(zones))
        assert Challenge.active?(s, id)
        assert unlocked?(s, id)
        assert Enum.any?(out, &match?({:save, ^id, %{unlocked_at: _}}, &1))
      end
    end

    test "stays locked when the start is refused" do
      {s, out} = Challenge.start_scripted(%Challenge{}, @holo_visions, 1_000, ctx([@illium]))
      refute Challenge.active?(s, @holo_visions)
      refute unlocked?(s, @holo_visions)
      refute Enum.any?(out, &match?({:save, _, _}, &1))
    end
  end

  describe "a stored record" do
    defp stored(changes) do
      Map.merge(
        %{
          unlocked_at: DateTime.utc_now(),
          completion_count: 0,
          failure_count: 0,
          best_tier: 0,
          last_tier: 0,
          reward_points: 0,
          cooldown_until: nil
        },
        changes
      )
    end

    test "that the area had unlocked and that was never played is locked again" do
      s = Challenge.load(%{@escapees => stored(%{}), @back_to_basic => stored(%{})})
      refute unlocked?(s, @escapees)
      assert unlocked?(s, @back_to_basic)
    end

    test "that was finished or failed stays unlocked" do
      for played <- [%{completion_count: 1}, %{failure_count: 1}] do
        s = Challenge.load(%{@escapees => stored(played)})
        assert unlocked?(s, @escapees)
      end
    end
  end

  # The first check only notes where the player stands (far away), the second is the walk in.
  defp walk_in(s, zones, position) do
    {x, y, z} = position
    {s, _} = Challenge.arrived(s, 1_000, ctx(zones, {x + 3_000.0, y, z}))
    {s, _} = Challenge.arrived(s, 2_000, ctx(zones, position))
    s
  end
end
