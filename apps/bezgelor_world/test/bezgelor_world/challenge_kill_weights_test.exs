defmodule BezgelorWorld.ChallengeKillWeightsTest do
  @moduledoc """
  A kill counts for a Combat challenge that is not time-tiered by the creature's XpMultiplier over the
  challenge's own scale (`designed_challenge_kill_scales.json`), and gives one medal at most. The
  recorded runs below are retail recordings read kill by kill, with the creatures the target frame or
  the name plate named. The values expected are what the client draws from this server's numbers; a
  comment gives the recording's reading where it differs. A challenge with flags 0x20 and 0x80 counts every kill as 1,
  as five recorded runs show, and one whose HUD draws CurrentCount (flag 0x40 or 0x100, or a goal of 1)
  gains at least 1 per kill (docs/design/designed-values.md).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  # 48 "Buzz Off": Combat, TargetGroup 1653 (Whimwood Buzzbings), tiers 4/6/8.
  @buzz_off 48
  @buzz_off_tg 1653
  # 1084 "Feather in Your Cap": Collect, counts kills of its reward pane's creatures (8712).
  @feathers 1084
  @feathers_pane 8712

  @spiderbot 21_975
  @hatchling 51_596
  @birther 45_809
  @barbtail 61_754
  @stinger 17_088
  @pup 35_699
  @mongrel 35_613
  @mutilator 61_755
  @alpha 35_614
  @glider 32_756
  @scientist 19_900
  @slammer 21_001

  defp running(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    {s, _} = Challenge.activate(s, id, 0, %{force: true})
    s
  end

  defp kill(s, cid, groups, weight),
    do: Challenge.event(s, {:kill, cid, groups}, 1_000, %{kill_weight: weight})

  # A creature of the challenge's target group dies to the player.
  defp slay(s, id, cid),
    do:
      Challenge.event(s, {:kill, cid, [Challenge.info(id).target]}, 1_000, %{
        kill_weight: PlayerChallenges.kill_weight(cid, nil),
        cluster_weight: PlayerChallenges.cluster_weight(cid)
      })

  # `{tiers achieved, percent of the next medal as the client draws it}` after each kill.
  defp hud(id, creatures) do
    {_, seen} =
      Enum.reduce(creatures, {running(id), []}, fn cid, {s, seen} ->
        {s, _} = slay(s, id, cid)
        {s, [shown(s, id) | seen]}
      end)

    Enum.reverse(seen)
  end

  defp shown(s, id) do
    case Challenge.entry(s, id, 1_000) do
      %{activated: false} -> :done
      e -> {e.current_tier, drawn(e)}
    end
  end

  # WildStar64.exe 0x14048f9f0, in single precision and cut.
  defp drawn(%{objective_completion: oc, goal_count: goal, current_tier: t, tier_goals: goals}) do
    inverse = f(1 / List.last(goals))
    before = f(if(t == 0, do: 0, else: Enum.at(goals, t - 1)) * inverse)
    part = f(f(f(oc * f(0.01)) - before) / f(f(goal * inverse) - before))
    trunc(f(min(max(part, 0.0), 1.0) * 100))
  end

  defp f(x) do
    <<y::float-32>> = <<x::float-32>>
    y
  end

  defp results(out),
    do:
      for(
        {:send, %ServerChallengeResult{result: r, data: d}} <- out,
        do: {ServerChallengeResult.result(r), d}
      )

  test "a kill weighs the creature's XpMultiplier" do
    assert PlayerChallenges.kill_weight(@spiderbot, 16) == 0.5
    assert_in_delta PlayerChallenges.kill_weight(@hatchling, 12), 0.2, 1.0e-6
    assert PlayerChallenges.kill_weight(@birther, 24) == 1.0
    assert PlayerChallenges.kill_weight(@barbtail, 20) == 1.75
  end

  test "a rank's cluster contribution is its own number" do
    # Fodder, Minion, Challenger, Superior; none for the difficulty 0 and an unknown creature.
    weights =
      for cid <- [46_443, 46_454, 46_444, 62_236], do: PlayerChallenges.cluster_weight(cid)

    for {got, want} <- Enum.zip(weights, [0.2, 0.3, 0.8, 1.25]),
        do: assert_in_delta(got, want, 1.0e-6)

    assert PlayerChallenges.cluster_weight(258) == nil
    assert PlayerChallenges.cluster_weight(999_999_999) == nil
  end

  test "a creature with an XpMultiplier of its own weighs that: Vishal-Dagh Alpha, a Superior" do
    assert_in_delta PlayerChallenges.kill_weight(@alpha, 22), 0.4, 1.0e-6
  end

  test "an unknown creature, one of difficulty 0 or one with an XpMultiplier of 0 has no weight and counts 1" do
    assert PlayerChallenges.kill_weight(999_999_999, 10) == nil
    # 258 "Ancient Eldan Chest": difficulty 0, no XpMultiplier of its own.
    assert PlayerChallenges.kill_weight(258, 10) == nil
    # 46412 "Dunbeak Shrieker": a critter (archetype 3), XpMultiplier 0.
    assert BezgelorWorld.CreatureProperties.property(46_412, 10, 131) == 0.0
    assert PlayerChallenges.kill_weight(46_412, 10) == nil

    {s, _} = kill(running(@buzz_off), 258, [@buzz_off_tg], nil)
    assert s.active[@buzz_off].count == 1
  end

  describe "recorded runs, kill by kill" do
    test "Bot Basher: 24, 48, 72, 96% of bronze; the fifth Grunt makes bronze with 39% of silver" do
      assert hud(206, List.duplicate(@spiderbot, 5)) ==
               [{0, 24}, {0, 48}, {0, 72}, {0, 96}, {1, 39}]
    end

    test "Lifeglade Kills: 88%, then one medal a kill with the HUD at 100% of the next" do
      assert hud(520, List.duplicate(@glider, 4)) == [{0, 88}, {1, 100}, {2, 100}, :done]
    end

    test "Bleeder of the Pack: the Mutilator passes silver and gives bronze, the Alpha counts its own 0.4" do
      # The recording's first reading is 24.
      assert hud(50, [@pup, @mongrel, @mutilator, @alpha, @pup, @pup, @pup]) ==
               [{0, 21}, {0, 93}, {1, 100}, {2, 51}, {2, 72}, {2, 93}, :done]
    end

    test "Subvert the Scientists: the third Challenger makes bronze" do
      # The recording shows 31 and 63.
      assert hud(211, List.duplicate(@scientist, 3)) == [{0, 30}, {0, 65}, {1, 0}]
    end

    test "Rootbrute Slayer: 34 and 68%, done on the third" do
      assert hud(105, List.duplicate(12_212, 3)) == [{0, 34}, {0, 68}, :done]
    end

    test "Grinding Up Gronyx: three Challengers are not yet bronze" do
      # The recording shows 25, 51 and 76.
      assert [{0, 24}, {0, 50}, {0, 77}, {1, _}] = hud(77, List.duplicate(@slammer, 4))
    end

    test "Get Off My Ship!: goals of its own, and the ranks' cluster contributions" do
      # The goals of 693 are 0 in the client's table; these are the recording's. Starblight Pest
      # (Fodder), three Skulkers (Minions), a Triturator and three Corruptors (Challengers), two Writhing Warriors
      # (Superiors). The recording shows 28 at the second and 18 of gold at the ninth.
      creatures =
        [46_443, 46_454, 46_454, 46_454, 46_470] ++
          List.duplicate(46_444, 3) ++ List.duplicate(62_236, 2)

      drawn = [
        {0, 11},
        {0, 29},
        {0, 46},
        {0, 63},
        {1, 6},
        {1, 35},
        {1, 64},
        {1, 93},
        {2, 20},
        {2, 42}
      ]

      assert Challenge.info(693).tiers == [5, 13, 29]
      assert hud(693, creatures) == drawn
      # The Exiles' twin has the same.
      assert Challenge.info(969).tiers == [5, 13, 29]
      assert hud(969, creatures) == drawn
    end

    test "Buzz Off: a Superior, then a Grunt for bronze" do
      # The recording shows 82, then 15 of silver.
      assert hud(@buzz_off, [@barbtail, @stinger]) == [{0, 84}, {1, 15}]
    end
  end

  test "kills that make exactly a goal give its medal" do
    # Arachnicide (goal 4, a Grunt counts 0.5 / 3.75): the thirtieth Grunt, not the thirty-first.
    assert [{0, 96}, :done] = 252 |> hud(List.duplicate(24_057, 30)) |> Enum.take(-2)

    # Blackheart Annihilator (430, 5/10/20, default scale): a Challenger, two Grunts and two Minions make 5.
    assert List.last(hud(430, [27_456, 27_461, 27_461, 27_669, 27_669])) == {1, 0}
  end

  test "a kill that passes a goal sends TierAchieved once, for the next medal" do
    {s, _} = slay(running(520), 520, @glider)
    {s, out} = slay(s, 520, @glider)
    assert s.active[520].tier == 1
    assert Enum.filter(results(out), &match?({9, _}, &1)) == [{9, 0}]
    {_, out} = slay(s, 520, @glider)
    assert Enum.filter(results(out), &match?({9, _}, &1)) == [{9, 1}]
  end

  test "the count sent does not pass the goal sent" do
    # 274 "Greystone Rumble": its goals are all 0, so each kill gives a medal and the goal sent is 1.
    {s, _} = slay(running(274), 274, 13_008)
    {s, _} = slay(s, 274, 13_008)
    assert %{current_tier: 2, current_count: 1, goal_count: 1} = Challenge.entry(s, 274, 1_000)
  end

  test "the GM command still passes several tiers at once" do
    {s, _} = Challenge.progress(running(520), 520, 5, 1_000)
    assert s.active[520].tier == 2
  end

  test "every other listed scale: what the client draws in its recorded run" do
    # What the client draws from this server's numbers; the recording's readings in the comments.
    runs = [
      # 14, 45 on two more; bronze and 64 of silver; silver and 77 of gold.
      {178, [19_892, 19_892, 19_892, 61_869, 61_869],
       [{0, 14}, {0, 29}, {0, 45}, {1, 64}, {2, 70}]},
      # 6, 9, 13, 16, 19 and 22 from the second kill on.
      {252, List.duplicate(24_057, 7),
       [{0, 3}, {0, 6}, {0, 9}, {0, 13}, {0, 16}, {0, 19}, {0, 22}]},
      # 33.
      {268, [24_073], [{0, 33}]},
      # 21, 56, and 75 on three at once.
      {454, [45_491, 61_533, 30_268, 30_268, 30_268],
       [{0, 19}, {0, 56}, {0, 63}, {0, 69}, {0, 75}]},
      # 10.
      {459, [31_434], [{0, 9}]},
      # 12.
      {487, [30_339], [{0, 11}]},
      # 6 to 7 points each.
      {1044, List.duplicate(51_596, 4), [{0, 6}, {0, 13}, {0, 19}, {0, 26}]},
      # 16 on two at once, 32, 39.
      {1086, [27_376, 27_376, 44_766, 27_376], [{0, 4}, {0, 12}, {0, 32}, {0, 39}]},
      # 33, 51, 68; bronze and 1, 55, 88 of silver; silver and 42, 61, 79 of gold.
      {1127, [70_509, 70_508, 70_508, 70_509, 70_510, 70_509, 71_246, 70_508, 70_508],
       [{0, 33}, {0, 48}, {0, 66}, {1, 0}, {1, 58}, {1, 91}, {2, 51}, {2, 66}, {2, 85}]},
      # 33, 42, 59 on two at once, 84, 93; bronze and 1, 65 on two at once, 85 of silver; silver and 27, 69, 93
      # of gold; gold.
      {1128,
       [
         71_237,
         70_480,
         70_480,
         70_480,
         70_478,
         70_480,
         70_480,
         70_479,
         70_478,
         70_481,
         70_479,
         70_479,
         70_478,
         70_480
       ],
       [
         {0, 39},
         {0, 48},
         {0, 53},
         {0, 59},
         {0, 84},
         {0, 93},
         {1, 0},
         {1, 40},
         {1, 65},
         {1, 85},
         {2, 27},
         {2, 69},
         {2, 93},
         :done
       ]},
      # 53.
      {1130, [70_455], [{0, 53}]}
    ]

    for {id, creatures, drawn} <- runs, do: assert({id, hud(id, creatures)} == {id, drawn})
  end

  test "a challenge no recording shows has the default scale" do
    # 111 "Grubling Gluttony".
    assert Challenge.weight_per_count(111) == 0.52
    {s, _} = kill(running(111), 0, [Challenge.info(111).target], 0.52)
    assert s.active[111].count == 1.0
  end

  test "every listed scale is a positive number of a Combat challenge, with its source" do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/designed_challenge_kill_scales.json")
    %{"challenges" => rows} = path |> File.read!() |> Jason.decode!()
    assert rows != []

    for row <- rows do
      assert row["weight_per_count"] > 0
      assert Challenge.weight_per_count(row["id"]) == row["weight_per_count"]
      assert %{type: 0, time_tiered: false, flags: flags} = Challenge.info(row["id"])
      # With both flags every kill counts 1 and the scale would do nothing.
      assert Bitwise.band(flags, 0xA0) != 0xA0
      assert row["provenance"] in ["reference", "derived", "guess"]
      assert row["basis"] =~ "https://www.youtube.com/watch?v="
    end
  end

  test "ten steps of 0.4 make exactly 4: Buzz Off's bronze" do
    weight = 0.4 * Challenge.weight_per_count(@buzz_off)

    s =
      Enum.reduce(1..10, running(@buzz_off), fn _, s ->
        {s, _} = kill(s, 17_089, [@buzz_off_tg], weight)
        s
      end)

    assert s.active[@buzz_off].count == 4.0
    assert s.active[@buzz_off].tier == 1
  end

  test "a count of 4.1 of a final 10 is 41%" do
    # 178 "Pummel the Pumera": Combat, flag 0x20, TargetGroup 5186, tiers 4/6/10.
    {s, _} = Challenge.progress(running(178), 178, 3.5, 1_000)
    {s, out} = Challenge.progress(s, 178, 0.6, 1_000)
    assert s.active[178].count == 4.1

    assert [oc] =
             for(
               {:send, %ServerChallengeUpdate{challenges: cs}} <- out,
               c <- cs,
               do: c.objective_completion
             )

    assert oc == 41
  end

  test "flags 0x20 and 0x80: every kill counts 1, a Challenger in Guardian Crusher too" do
    # 400 "Guardian Crusher": flags 0xa0, TargetGroup 3206 (Grove Guardian 28002), tier 4.
    assert PlayerChallenges.kill_weight(28_002, nil) == 1.0

    s =
      Enum.reduce(1..3, running(400), fn _, s ->
        {s, _} = slay(s, 400, 28_002)
        s
      end)

    assert s.active[400].count == 3

    {s, _} = slay(s, 400, 28_002)
    refute Map.has_key?(s.active, 400)
    assert s.records[400].completion_count == 1
  end

  test "flags 0x20 and 0x80: a Fodder counts 1 in Up in the Air" do
    # 1010 "Up in the Air": flags 0xa0, TargetGroup 8029 (Primal Essence of Air 53069), 10/15/20.
    {s, _} = slay(running(1010), 1010, 53_069)
    assert s.active[1010].count == 1
  end

  test "where the HUD draws CurrentCount a kill adds at least 1" do
    # 375 "Weed Whacker": flags 0x180, TargetGroup 3037 (Wildroot Celery 27219, Fodder), 6/12/24.
    {s, _} = slay(running(375), 375, 27_219)
    assert s.active[375].count == 1

    # 1023 "IMBUEMENT: Highland Beef": flag 0x10, TargetGroup 8154 (Highland Calf 31583, Minion),
    # a goal of 1: one calf completes it.
    {s, _} = slay(running(1023), 1023, 31_583)
    refute Map.has_key?(s.active, 1023)
    assert s.records[1023].completion_count == 1

    # A heavier kill keeps its weight.
    {s, _} = kill(running(375), 0, [3037], 1.75)
    assert_in_delta s.active[375].count, 1.75 / 0.52, 1.0e-5
  end

  test "a time-tiered Combat challenge counts a kill as 1" do
    # 244: Combat, flag 0x08 (time-tiered), TargetGroup 2494, goal 10000.
    {s, _} = kill(running(244), 0, [2494], 0.2)
    assert s.active[244].count == 1
  end

  test "a challenge of another type counts the kill as 1" do
    s = running(@feathers)
    {s, _} = kill(s, @barbtail, [@feathers_pane], 1.75)
    assert s.active[@feathers].count == 1
  end
end
