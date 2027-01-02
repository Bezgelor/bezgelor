defmodule BezgelorWorld.ChallengeTest do
  @moduledoc "The pure challenge logic on the real Challenge and ChallengeTier rows."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  # 77 "Grinding Up Gronyx": Combat, TargetGroup 2248, tiers 3/6/8, area 786 (Algoroc 13).
  @gronyx 77
  @gronyx_tg 2248
  # 1044 "Skittering Slaughter": Combat, auto-start (0x20), tiers 6/10/20, start location 42359.
  @spiders 1044
  # 47 "Supply Run": General, time-tiered (0xC): goal 1 (tier 0 = 0 -> 1), silver 90 s left, gold 120 s left.
  @supply_run 47
  # 415 "Careful Descent": General, one tier.
  @careful_descent 415
  # 410 "Flitterfly Chaser" (Everstar Grove): General, one tier of 6.
  @flitterflies 410

  defp results(out),
    do:
      for(
        {:send, %ServerChallengeResult{result: r, data: d}} <- out,
        do: {ServerChallengeResult.result(r), d}
      )

  defp updates(out),
    do: for({:send, %ServerChallengeUpdate{challenges: cs}} <- out, c <- cs, do: c)

  defp unlocked(id) do
    {s, _} = Challenge.unlock(%Challenge{}, id, 0)
    s
  end

  # What the client's copy of a challenge says when each result arrives: the banner is drawn then.
  # `[{result, activated, tier}]`.
  defp copy_at_results(out) do
    {seen, _} =
      Enum.reduce(for({:send, p} <- out, do: p), {[], %{activated: true, current_tier: nil}}, fn
        %ServerChallengeUpdate{challenges: [c]}, {seen, _} ->
          {seen, c}

        %ServerChallengeResult{result: r}, {seen, c} ->
          {[{r, c.activated, c.current_tier} | seen], c}
      end)

    Enum.reverse(seen)
  end

  defp gronyx_with(kills) do
    {s, _} = Challenge.activate(unlocked(@gronyx), @gronyx, 0, %{zones: [786]})
    {s, _} = Challenge.progress(s, @gronyx, kills, 10)
    s
  end

  test "table data: type, target, tiers, area, flags" do
    assert %{
             type: 0,
             target: @gronyx_tg,
             tiers: [3, 6, 8],
             restriction_zone: 786,
             time_tiered: false
           } = Challenge.info(@gronyx)

    assert %{type: 2, time_tiered: true, tiers: [0, 90_000, 120_000]} =
             Challenge.info(@supply_run)

    assert Challenge.goal(Challenge.info(@supply_run), 0) == 1
    assert Challenge.tiers_for(Challenge.info(@gronyx), 6) == 2
    assert Challenge.time_tiers(Challenge.info(@supply_run), 100_000) == 2
    assert Challenge.time_tiers(Challenge.info(@supply_run), 130_000) == 3
    assert Challenge.time_tiers(Challenge.info(@supply_run), 10_000) == 1
    # GameFormula 1268: 100 points per tier.
    assert Challenge.reward_points(3) == 300
  end

  test "challenge TargetGroups resolve through types 9 and 11 (Skeech Slayer: 8851 -> 2309, 8852)" do
    assert 8851 in Challenge.creature_groups(11_580)
    assert 8851 in Challenge.creature_groups(17_185)
    assert @gronyx_tg in Challenge.creature_groups(21_001)
    assert Challenge.creature_groups(999_999) == []
  end

  test "entering an area unlocks its challenges once: Update then Result Unlock" do
    {s, out} = Challenge.zones_entered(%Challenge{}, [786, 13], 0)
    assert {0, 0} in results(out)
    assert Enum.any?(updates(out), &(&1.id == @gronyx and &1.unlocked and not &1.activated))
    assert {:save, @gronyx, %{unlocked_at: _}} = Enum.find(out, &match?({:save, @gronyx, _}, &1))
    {_s, out} = Challenge.zones_entered(s, [786, 13], 10)
    refute Enum.any?(results(out), &(&1 == {0, 0}))
  end

  test "activate, tiers achieved, gold completes with rewards and a cooldown" do
    s = unlocked(@gronyx)
    {s, out} = Challenge.activate(s, @gronyx, 1_000, %{zones: [786, 13]})
    assert {1, 0} in results(out)

    assert [
             %{
               activated: true,
               goal_count: 3,
               time_total_active: 300_000,
               time_activated_dt: 300_000
             }
           ] = updates(out)

    assert {:share, @gronyx} in out

    kill = {:kill, 21_001, [@gronyx_tg]}

    {s, out} =
      Enum.reduce(1..3, {s, []}, fn _, {s, _} ->
        Challenge.event(s, kill, 2_000, %{zones: [786]})
      end)

    # Bronze reached: TierAchieved with the 0-based tier.
    assert {9, 0} in results(out)
    assert [%{current_tier: 1, current_count: 3, goal_count: 6}] = updates(out)

    {s, _} =
      Enum.reduce(1..3, {s, []}, fn _, {s, _} ->
        Challenge.event(s, kill, 3_000, %{zones: [786]})
      end)

    {s, out} =
      Enum.reduce(1..2, {s, []}, fn _, {s, _} ->
        Challenge.event(s, kill, 4_000, %{zones: [786]})
      end)

    assert {8, 2} in results(out)
    assert {:reward, @gronyx, 3, true} in out
    refute Challenge.active?(s, @gronyx)

    # The run's final count, then the cooldown state, both before Completed. The cooldown state keeps
    # the completed tier: the HUD's Complete button reads the tier from the client's copy of the
    # challenge, which it overwrites (player report 1126: 0 points).
    assert [
             %{activated: true, current_tier: 3},
             %{
               activated: false,
               on_cooldown: true,
               completion_count: 1,
               last_reward_tier: 3,
               current_tier: 3
             }
           ] =
             updates(out)

    # On cooldown now.
    {_s, out} = Challenge.activate(s, @gronyx, 5_000, %{zones: [786]})
    assert results(out) == [{11, 0}]
  end

  defp rewards(out), do: for({:reward, _id, medal, first_gold?} <- out, do: {medal, first_gold?})
  defp saves(out), do: for({:save, _id, attrs} <- out, do: attrs)

  test "each medal is paid once, when it is reached, and the run goes on (retail recordings of 2018)" do
    {s, out} = Challenge.progress(gronyx_with(0), @gronyx, 3, 1_000)
    assert rewards(out) == [{1, false}]
    assert Challenge.active?(s, @gronyx)

    # The record is saved with the medal, as if the run ended here.
    assert [%{completion_count: 1, best_tier: 1, last_tier: 1, reward_points: 100} = saved] =
             saves(out)

    assert DateTime.to_unix(saved.cooldown_until, :millisecond) == 1_000 + 1_800_000

    # The client hears of no cooldown and no completion while the run goes on.
    assert [%{activated: true, on_cooldown: false, completion_count: 0, last_reward_tier: 0}] =
             updates(out)

    {s, out} = Challenge.progress(s, @gronyx, 1, 2_000)
    assert {rewards(out), saves(out)} == {[], []}

    {s, out} = Challenge.progress(s, @gronyx, 2, 3_000)
    assert rewards(out) == [{2, false}]
    assert [%{completion_count: 1, best_tier: 2, reward_points: 200}] = saves(out)

    {s, out} = Challenge.progress(s, @gronyx, 2, 4_000)
    assert rewards(out) == [{3, true}]
    assert [%{completion_count: 1, best_tier: 3, reward_points: 300} = saved] = saves(out)
    assert DateTime.to_unix(saved.cooldown_until, :millisecond) == 4_000 + 1_800_000

    assert %{completion_count: 1, reward_points: 300, cooldown_until: 1_804_000} =
             s.records[@gronyx]
  end

  test "a step that reaches more medals pays each; a later run pays them again, its gold no longer the first" do
    {s, out} = Challenge.progress(gronyx_with(0), @gronyx, 8, 1_000)
    assert rewards(out) == [{1, false}, {2, false}, {3, true}]

    {s, _} = Challenge.activate(s, @gronyx, 2_000_000, %{zones: [786]})
    {s, out} = Challenge.progress(s, @gronyx, 8, 2_001_000)
    assert rewards(out) == [{1, false}, {2, false}, {3, false}]
    assert %{completion_count: 2, reward_points: 600} = s.records[@gronyx]
  end

  test "a record saved with a medal is what a player who left in the run finds: on cooldown, the medal kept" do
    {_s, out} = Challenge.progress(gronyx_with(0), @gronyx, 3, 1_000)
    [saved] = saves(out)
    row = Map.merge(%{unlocked_at: DateTime.utc_now(), failure_count: 0}, saved)

    s = Challenge.load(%{@gronyx => row})
    {s, out} = Challenge.activate(s, @gronyx, 5_000, %{zones: [786]})
    assert results(out) == [{11, 0}]

    assert %{on_cooldown: true, current_tier: 1, completion_count: 1} =
             Challenge.entry(s, @gronyx, 5_000)
  end

  test "given up after a medal: nothing paid, no banner, the cooldown begins; without one it may start again" do
    {s, out} = Challenge.abandon(gronyx_with(4), @gronyx, 20)
    assert results(out) == [{3, 0}]
    assert rewards(out) == []
    assert [%{completion_count: 1, last_tier: 1}] = saves(out)
    assert [%{activated: false, on_cooldown: true}] = updates(out)
    {_s, out} = Challenge.activate(s, @gronyx, 30, %{zones: [786]})
    assert results(out) == [{11, 0}]

    # (Without a medal only the try itself is kept: the challenge starts by itself no more.)
    {s, out} = Challenge.abandon(gronyx_with(2), @gronyx, 20)
    assert [%{dismissed_at: _} = saved] = saves(out)
    assert map_size(saved) == 1
    {s, _} = Challenge.activate(s, @gronyx, 30, %{zones: [786]})
    assert Challenge.active?(s, @gronyx)
  end

  test "the timer runs out: with a tier it completes (TimerExpired, then Completed); without, it fails" do
    s = unlocked(@gronyx)
    {s, _} = Challenge.activate(s, @gronyx, 0, %{})

    {s, _} =
      Enum.reduce(1..4, {s, []}, fn _, {s, _} ->
        Challenge.event(s, {:kill, 1, [@gronyx_tg]}, 10, %{})
      end)

    {s2, out} = Challenge.tick(s, 300_000, %{})
    assert [{4, 0}, {8, 0} | _] = results(out)
    # (bronze was paid when it was reached)
    assert rewards(out) == []
    refute Challenge.active?(s2, @gronyx)

    s = unlocked(@gronyx)
    {s, _} = Challenge.activate(s, @gronyx, 0, %{})
    {s, out} = Challenge.tick(s, 300_001, %{})
    assert {4, 0} in results(out)
    refute Enum.any?(out, &match?({:reward, _, _, _}, &1))
    assert s.records[@gronyx].failure_count == 1
  end

  test "a player who stands at the finish when the clock ends has reached it" do
    {:ok, l} = BezgelorData.get_world_location(Challenge.info(@supply_run).indicator)
    {s, _} = Challenge.activate(unlocked(@supply_run), @supply_run, 0, %{})
    at = s.active[@supply_run].deadline

    {done, out} = Challenge.tick(s, at, %{position: {l.position0, l.position1, l.position2}})
    assert [{8, 0}] = results(out)
    assert [_] = rewards(out)
    assert %{completion_count: 1, best_tier: 1} = done.records[@supply_run]

    {_, out} = Challenge.tick(s, at, %{position: {l.position0 + 500, l.position1, l.position2}})
    assert [{4, 0}] = results(out)
  end

  test "the clock and the area timer of a run each ask for a tick of their own" do
    s = gronyx_with(0)
    at = s.active[@gronyx].deadline
    assert Challenge.ends_within(s, at - 2_001, 2_000) == []
    assert Challenge.ends_within(s, at - 2_000, 2_000) == [at]
    assert Challenge.ends_within(s, at, 2_000) == []

    {s, _} = Challenge.tick(s, 1_000, %{zones: [13]})
    assert Challenge.ends_within(s, 9_500, 2_000) == [11_000]
  end

  test "leaving the area: a warning and the 10 s timer; coming back clears it; staying out fails" do
    s = unlocked(@gronyx)
    {s, _} = Challenge.activate(s, @gronyx, 0, %{zones: [786]})
    {s, out} = Challenge.tick(s, 1_000, %{zones: [13]})
    assert results(out) == [{12, 0}]
    assert [%{left_area: true, time_area_fail_dt: 10_000}] = updates(out)
    {s, out} = Challenge.tick(s, 2_000, %{zones: [786, 13]})
    assert results(out) == [{12, 0}]
    assert [%{left_area: false}] = updates(out)
    {s, _} = Challenge.tick(s, 3_000, %{zones: [13]})
    {_s, out} = Challenge.tick(s, 13_000, %{zones: [13]})
    assert {5, 0} in results(out)
  end

  test "the banner closes: the client knows that the run is over when its result arrives (#1403)" do
    # ChallengeDisplay starts the 15 s timer of the banner on the result, and only when no challenge is
    # activated; a later update without Activated does not make it look again.
    {_s, out} = Challenge.progress(gronyx_with(7), @gronyx, 1, 20)
    assert copy_at_results(out) == [{:completed, false, 3}]

    # A challenge of one tier: the points of the banner are bronze's (Flitterfly Chaser).
    assert %{tiers: [6]} = Challenge.info(@flitterflies)
    {s, _} = Challenge.activate(unlocked(@flitterflies), @flitterflies, 0, %{force: true})
    {_s, out} = Challenge.progress(s, @flitterflies, 6, 20)
    assert copy_at_results(out) == [{:completed, false, 1}]

    {_s, out} = Challenge.tick(gronyx_with(0), 300_000, %{})
    assert copy_at_results(out) == [{:timer_expired, false, 0}]
    {_s, out} = Challenge.tick(gronyx_with(6), 300_000, %{})
    assert copy_at_results(out) == [{:timer_expired, false, 2}, {:completed, false, 2}]

    {s, _} = Challenge.tick(gronyx_with(0), 1_000, %{zones: [13]})
    {_s, out} = Challenge.tick(s, 11_000, %{zones: [13]})
    assert copy_at_results(out) == [{:left_area, false, 0}]

    # The "out of bounds" line goes: it is hidden only by an activated challenge that is in its area.
    assert [%{activated: true, left_area: false, time_area_fail_dt: 0}, %{activated: false}] =
             updates(out)

    # Careful Descent: a harmful landing.
    {s, _} = Challenge.activate(unlocked(@careful_descent), @careful_descent, 0, %{force: true})
    {_s, out} = Challenge.fall_damaged(s, 20)
    assert copy_at_results(out) == [{:generic_fail, false, 0}]
  end

  test "an abandoned challenge has no banner: the client learns that it is over after the result" do
    # (The other way round it would draw "Failed" with a Retry button.)
    {_s, out} = Challenge.abandon(gronyx_with(4), @gronyx, 20)
    assert copy_at_results(out) == [{:abandon, true, nil}]
    assert [%{activated: false}] = updates(out)
  end

  test "the star of a time-tiered challenge is drawn from the time that was left, then the cooldown stands" do
    left = 100_000
    {s, _} = Challenge.activate(unlocked(@supply_run), @supply_run, 0, %{force: true})
    {_s, out} = Challenge.progress(s, @supply_run, 1, Challenge.duration_ms(@supply_run) - left)

    assert copy_at_results(out) == [{:completed, false, 2}]

    assert [
             %{activated: true},
             %{time_cooldown_dt: ^left},
             %{time_cooldown_dt: 1_800_000, current_tier: 2}
           ] =
             updates(out)
  end

  test "leaving the area with a medal completes the challenge with it, once" do
    {s, _} = Challenge.tick(gronyx_with(4), 1_000, %{zones: [13]})
    {s, out} = Challenge.tick(s, 11_000, %{zones: [13]})

    assert copy_at_results(out) == [{:left_area, false, 1}, {:completed, false, 1}]
    assert rewards(out) == []
    assert %{completion_count: 1, failure_count: 0, last_tier: 1} = s.records[@gronyx]

    # As a finish by the timer: the same record and cooldown, and nothing paid again.
    {timed, timed_out} = Challenge.tick(gronyx_with(4), 300_000, %{})
    assert rewards(timed_out) == []
    assert s.records[@gronyx].reward_points == timed.records[@gronyx].reward_points
    assert s.records[@gronyx].cooldown_until == 11_000 + 1_800_000
    assert timed.records[@gronyx].cooldown_until == 300_000 + 1_800_000

    # Nothing is left to pay, and the cooldown refuses a new start.
    assert {^s, []} = Challenge.tick(s, 12_000, %{zones: [13]})
    {s, out} = Challenge.activate(s, @gronyx, 13_000, %{zones: [786]})
    assert results(out) == [{11, 0}]
    refute Challenge.active?(s, @gronyx)
  end

  test "leaving the area without a medal fails, and it may be started again at once" do
    {s, _} = Challenge.tick(gronyx_with(2), 1_000, %{zones: [13]})
    {s, out} = Challenge.tick(s, 11_000, %{zones: [13]})
    refute Enum.any?(out, &match?({:reward, _, _, _}, &1))
    assert %{completion_count: 0, failure_count: 1} = s.records[@gronyx]
    assert %{on_cooldown: false, current_tier: 0} = Challenge.entry(s, @gronyx, 11_000)
    {s, _} = Challenge.activate(s, @gronyx, 12_000, %{zones: [786]})
    assert Challenge.active?(s, @gronyx)
  end

  test "a player who leaves the zone ends a run with a medal quietly: nothing sent, nothing kept" do
    # (Another world, waking at the Holo-Crypt, a logout.)
    player = %{challenges: gronyx_with(4), character_id: nil, zones: [786], connection: self()}
    state = %{zone_id: 786, player_challenges: %{1 => player, 2 => player}}

    state = PlayerChallenges.removed(state, 1)
    assert PlayerChallenges.get(state, 1) == nil
    assert Challenge.active?(PlayerChallenges.get(state, 2).challenges, @gronyx)
    refute_received _
  end

  test "a teleport leaves the medal of a challenge that cools down" do
    {s, _} = Challenge.progress(gronyx_with(6), @gronyx, 2, 1_000)

    assert %{challenges: [%{activated: false, on_cooldown: true, current_tier: 3} = c]} =
             Challenge.login_packet(s, 60_000)

    assert %{current_count: 0, goal_count: 3} = c

    # Ready again: nothing reached yet.
    assert %{challenges: [%{on_cooldown: false, current_tier: 0, last_reward_tier: 3}]} =
             Challenge.login_packet(s, 1_801_001)
  end

  test "refusals: not at the start location, outside the area, another of the type replaces" do
    s = unlocked(@spiders)
    {_s, out} = Challenge.activate(s, @spiders, 0, %{position: {0.0, 0.0, 0.0}})
    assert results(out) == [{7, 0}]

    s = unlocked(@gronyx)
    {_s, out} = Challenge.activate(s, @gronyx, 0, %{zones: [13]})
    assert results(out) == [{7, 0}]

    s = s |> Challenge.unlock(76, 0) |> elem(0)
    {s, _} = Challenge.activate(s, @gronyx, 0, %{})
    {s, out} = Challenge.activate(s, 76, 10, %{})

    assert [{3, 0}, {10, @gronyx}, {1, 0}] =
             results(out) |> Enum.sort_by(fn {r, _} -> {r != 3, r != 10} end)

    assert Challenge.active?(s, 76)
    refute Challenge.active?(s, @gronyx)
  end

  test "auto-start: a qualifying kill starts a Combat challenge with flag 0x20 and counts" do
    info = Challenge.info(@spiders)
    assert Bitwise.band(info.flags, 0x20) != 0
    s = unlocked(@spiders)
    {s, out} = Challenge.event(s, {:kill, 1, [info.target]}, 0, %{zones: [info.restriction_zone]})
    assert {1, 0} in results(out)
    assert s.active[@spiders].count == 1
  end

  test "time-tiered: reaching the goal with time left gives the tiers by the time remaining" do
    s = unlocked(@supply_run)
    {s, _} = Challenge.activate(s, @supply_run, 0, %{force: true})
    # 130 s left of its time limit (`Challenge.duration_ms/1`): silver (90 s) and gold (120 s).
    {_s, out} =
      Challenge.progress(s, @supply_run, 1, Challenge.duration_ms(@supply_run) - 130_000)

    assert {8, 2} in results(out)
  end

  test "sharing: an offer, accept starts it; an unanswered offer times out" do
    s = unlocked(@gronyx)
    {s, out} = Challenge.offered(s, @gronyx, 0x2000_0001, 0)
    assert [{:send, %{challenge_id: @gronyx, sharer_unit_id: 0x2000_0001}}] = out
    {s2, out} = Challenge.accept_shared(s, @gronyx, 10, %{zones: [786]})
    assert Challenge.active?(s2, @gronyx)
    refute {:share, @gronyx} in out

    {_s, out} = Challenge.tick(s, 30_000, %{})
    assert [{:send, %{challenge_id: @gronyx}}] = out
  end

  # 335 "Construct Crusher": Combat, one tier of 5, no flags (production report 15's follow-up).
  @construct_crusher 335

  # ObjectiveCompletion of the first entry of a written ServerChallengeUpdate: after the u32 count,
  # Id 14 and Type 4 bits and five u32 (TargetGroupId, QualifyCount, QualityTotal, CurrentCount,
  # GoalCount): 178 bits. CurrentTier is the u32 after it.
  defp written_progress(%ServerChallengeUpdate{} = packet) do
    {:ok, w} = ServerChallengeUpdate.write(packet, PacketWriter.new())
    r = PacketReader.new(PacketWriter.to_binary(w))
    {:ok, 1, r} = PacketReader.read_uint32(r)
    {:ok, _, r} = PacketReader.read_bits(r, 178)
    {:ok, objective_completion, r} = PacketReader.read_uint32(r)
    {:ok, current_tier, _} = PacketReader.read_uint32(r)
    {objective_completion, current_tier}
  end

  defp packets(out), do: for({:send, %ServerChallengeUpdate{} = p} <- out, do: p)

  test "the tracker's progress: ObjectiveCompletion is the percentage of the final goal (bez-gdfd)" do
    # The client draws a multi-kill Combat challenge's progress from ObjectiveCompletion, never from
    # CurrentCount; we sent 0 and the tracker sat at 0% the whole run.
    info = Challenge.info(@construct_crusher)
    assert %{type: 0, tiers: [5], time_tiered: false} = info
    kill = {:kill, 1, [info.target]}

    s = unlocked(@construct_crusher)
    {s, _} = Challenge.activate(s, @construct_crusher, 0, %{force: true})
    {s, _} = Challenge.event(s, kill, 1_000, %{zones: [info.restriction_zone]})
    {s, out} = Challenge.event(s, kill, 2_000, %{zones: [info.restriction_zone]})

    assert [%{current_count: 2, goal_count: 5}] = updates(out)
    assert [packet] = packets(out)
    assert written_progress(packet) == {40, 0}

    # Gronyx (tiers 3/6/8): 4 kills are 50% of the final goal; the client shows 33% of silver.
    g = unlocked(@gronyx)
    {g, _} = Challenge.activate(g, @gronyx, 0, %{zones: [786, 13]})

    {_g, out} =
      Enum.reduce(1..4, {g, []}, fn _, {g, _} ->
        Challenge.event(g, {:kill, 1, [@gronyx_tg]}, 1_000, %{zones: [786]})
      end)

    assert [packet] = packets(out)
    assert written_progress(packet) == {50, 1}

    # The completion: the full count, then the state Completed is drawn from, with the tier its points
    # come from.
    {_s, out} =
      Enum.reduce(1..3, {s, []}, fn _, {s, _} ->
        Challenge.event(s, kill, 3_000, %{zones: [info.restriction_zone]})
      end)

    sends = for {:send, p} <- out, do: p

    assert [
             %ServerChallengeUpdate{} = full,
             %ServerChallengeUpdate{} = over,
             %ServerChallengeResult{result: :completed, data: 0}
           ] = sends

    assert written_progress(full) == {100, 1}
    assert written_progress(over) == {0, 1}
  end

  # 328 "Pilfering Pearls": Collect, reward pane TargetGroup 6418 = the Seaspine Mollusk (26462), a
  # challenge object (creation type 8) that is used, never killed; one tier of 6; area 1305.
  @pearls 328
  @mollusk 26_462

  test "a Collect challenge counts the use of its challenge object (Pilfering Pearls, bez-8brj)" do
    info = Challenge.info(@pearls)
    assert %{type: 5, reward_pane: 6418, tiers: [6], restriction_zone: 1305} = info
    groups = Challenge.creature_groups(@mollusk)
    assert 6418 in groups

    s = unlocked(@pearls)
    {s, _} = Challenge.activate(s, @pearls, 0, %{force: true})
    use = {:activate, @mollusk, groups}

    {s, out} = Challenge.event(s, use, 1_000, %{zones: [1305]})
    assert [%{current_count: 1, goal_count: 6}] = updates(out)

    {s, out} =
      Enum.reduce(2..6, {s, []}, fn n, {s, _} ->
        Challenge.event(s, use, 1_000 + n, %{zones: [1305]})
      end)

    assert {8, 0} in results(out)
    assert Enum.any?(out, &match?({:reward, @pearls, 1, _}, &1))
    refute Challenge.active?(s, @pearls)
  end

  test "a Combat challenge still counts kills only, never a use of its target" do
    s = unlocked(@gronyx)
    {s, _} = Challenge.activate(s, @gronyx, 0, %{zones: [786, 13]})

    {s, out} = Challenge.event(s, {:activate, 21_001, [@gronyx_tg]}, 1_000, %{zones: [786]})
    assert out == []
    assert s.active[@gronyx].count == 0

    {s, _} = Challenge.event(s, {:kill, 21_001, [@gronyx_tg]}, 2_000, %{zones: [786]})
    assert s.active[@gronyx].count == 1
  end

  # 234 "First Strike Mine" (Algoroc): Collect, tiers 10/20/40 (bronze, silver, gold).
  @first_strike 234

  # The rank voice line the client plays for a Completed result (#1816). WildStar64.exe 0x14048e2b0,
  # case 8: nTier = Data + 1 becomes the display tier, and when the challenge is time-tiered (flag
  # 0x08) or nTier reaches its tier count, and it has more than one tier, it fires
  # ChallengeTierAchieved(nTier); ChallengeDisplay:OnChallengeTierAchievedSound plays bronze, silver
  # or gold for 1, 2 or 3 and nothing otherwise.
  defp completed_voice(info, out) do
    tiers = length(info.tiers)

    for {8, data} <- results(out) do
      n = data + 1

      if (info.time_tiered or n >= tiers) and tiers > 1,
        do: Enum.at([nil, :bronze, :silver, :gold], n),
        else: nil
    end
  end

  test "Completed announces the rank reached, not the next one (First Strike Mine, #1816)" do
    info = Challenge.info(@first_strike)
    assert %{tiers: [10, 20, 40], time_tiered: false} = info

    # Silver when the timer runs out: silver was announced by its TierAchieved; Completed says nothing.
    s = unlocked(@first_strike)
    {s, _} = Challenge.activate(s, @first_strike, 0, %{force: true})
    {s, out} = Challenge.progress(s, @first_strike, 20, 1_000)
    assert {9, 1} in results(out)
    assert rewards(out) == [{1, false}, {2, false}]
    {_s, out} = Challenge.tick(s, Challenge.duration_ms(@first_strike), %{})
    assert rewards(out) == []
    assert completed_voice(info, out) == [nil]

    # Gold reached: Completed carries the gold line.
    s = unlocked(@first_strike)
    {s, _} = Challenge.activate(s, @first_strike, 0, %{force: true})
    {_s, out} = Challenge.progress(s, @first_strike, 40, 1_000)
    assert {:reward, @first_strike, 3, true} in out
    assert completed_voice(info, out) == [:gold]

    # Time-tiered: always announced, the rank by the time left (Supply Run, 100 s left: silver).
    info = Challenge.info(@supply_run)
    s = unlocked(@supply_run)
    {s, _} = Challenge.activate(s, @supply_run, 0, %{force: true})

    {_s, out} =
      Challenge.progress(s, @supply_run, 1, Challenge.duration_ms(@supply_run) - 100_000)

    assert rewards(out) == [{2, false}]
    assert completed_voice(info, out) == [:silver]
  end

  test "login: every unlocked challenge in one ServerChallengeUpdate" do
    s =
      %Challenge{}
      |> Challenge.unlock(@gronyx, 0)
      |> elem(0)
      |> Challenge.unlock(76, 0)
      |> elem(0)

    assert %ServerChallengeUpdate{challenges: [%{id: 76}, %{id: @gronyx}]} =
             Challenge.login_packet(s, 0)
  end
end
