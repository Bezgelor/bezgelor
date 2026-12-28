defmodule BezgelorWorld.LiveEvents.MallRunPayTest do
  @moduledoc """
  What the SuperMall's run pays (retail: once, when the run is completed, by the run's medal; owner decision
  2026-12-19: "pay on every completed run, like retail", no daily limit). When the Main Event's step 4577
  succeeds, each member of the event present is paid the ColdCash of the run's medal (`run.reward`, by
  medal: gold 30, silver 20, bronze 10), one OmniBit, and the medal's bag (gold 85134, silver 85133). A
  second completed run pays again, and nothing is stored: the medal lives in the event, by character id.

  The run is the one the 679 definition draws from its finished stations (`run.finished`): as many as
  `n = min(run.draw, length(run.finished))`. The steps are the drawn run's `sequence`, succeeded in order as a
  group would, with the Main Event's stages counting the units the definition's `credit` names. The medal is
  the run's group points against its thresholds, so the expected pay is read from the medal the test's run
  reaches (`run_pay/1`), never from a number of stations. The tests about the medal and about the two
  stations a run once drew pin `run.finished` to the Bargain Basement and the Ferris Wheel Heights, because
  their numbers are those stations' own. The pay reaches the zone as `{:run_pay, guid, character_id,
  actions}`, one for each member, once; `actions` are the reward actions of `PublicEvent.Run.payout/2`.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @main 4577
  @stages [5060, 5061, 5062]

  # The two stations the medal tests pin: the Bargain Basement (its gather 4609, then the plushies
  # 4485) and the Ferris Wheel Heights (its gather 4567, then the captures 4566).
  @bargain 4609
  @ferris 4567

  @a %{guid: 0x2000_0021, character_id: 9_001, name: "Ann", class: 1, path: 0, level: 20}
  @b %{guid: 0x2000_0022, character_id: 9_002, name: "Bo", class: 2, path: 0, level: 20}
  @c %{guid: 0x2000_0023, character_id: 9_003, name: "Cy", class: 3, path: 0, level: 20}

  setup do
    Definitions.reload()

    # A station a run may draw must be one the tests know how to play (and lose, when it is timed).
    Stations.check!()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  # The definition with only the Basement and the Ferris Wheel finished: what the medal tests pin.
  defp two_stations, do: Stations.with_finished(definition(), [@bargain, @ferris])

  # How many stations a run draws, and what a member who won `won` of them and stayed to the end is
  # paid (the definition's `reward`).
  defp n(definition \\ definition()), do: Stations.stations_in_run(definition)

  # The pay of the medal the finished run has (its amounts are checked in `MallRunMedalTest`). A run without
  # a medal is paid nothing, so a test that means to see a pay fails here by name.
  defp run_pay(e) do
    tier = PublicEvent.medal_tier(e, 0)

    assert tier > 0,
           "the run has no medal: #{PublicEvent.medal_points(e)} of #{inspect(e.thresholds)}"

    Stations.actions(definition(), medal_name(tier))
  end

  defp paid(guid, cid, actions), do: {guid, cid, actions}
  defp medal_name(1), do: :bronze
  defp medal_name(2), do: :silver
  defp medal_name(3), do: :gold

  # A run drawn with `seed` and the players in it; `{event, outputs so far}`.
  defp start(seed, players, definition \\ definition()) do
    drawn = Run.draw(definition, seed)
    {e, out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

    Enum.reduce(players, {e, out}, fn p, {e, out} ->
      {e, o} = PublicEvent.join(e, p, 1)
      {e, out ++ o}
    end)
  end

  defp step({e, out}, id) do
    {e, o} = PublicEvent.succeed(e, id, 10)
    {e, out ++ o}
  end

  # The steps of the run from `from` up to, not including, the Main Event's own step.
  defp steps_before_main(e) do
    e.definition.sequence |> List.flatten() |> Enum.take_while(&(&1 != @main))
  end

  defp clear_stage({e, out}, stage, killer) do
    creatures = Map.get(definition().credit[stage] || %{}, :kill, [])
    n = Map.get(definition().counts, stage, 1)

    creatures
    |> Enum.flat_map(&List.duplicate(&1, n))
    |> Enum.with_index()
    |> Enum.reduce({e, out}, fn {creature, i}, {e, out} ->
      {e, o} = PublicEvent.unit_killed(e, 8_000_000 + i, creature, [], killer, 20 + i)
      {e, out ++ o}
    end)
  end

  defp stations_only({e, out}) do
    Enum.reduce(steps_before_main(e) -- [@main | @stages], {e, out}, &step(&2, &1))
  end

  defp finale({e, out}, killer) do
    Enum.reduce(@stages, {e, out}, &clear_stage(&2, &1, killer))
  end

  defp pays(out), do: for({:run_pay, guid, cid, pay} <- out, do: {guid, cid, pay})

  test "a solo run pays its medal once, when the run is completed" do
    {e, out} = start(424_242, [@a]) |> stations_only()

    # The stations are won, and nothing is paid yet: the pay waits for the end of the run.
    assert e.status == :active
    assert pays(out) == []

    {e, out} = finale({e, out}, @a.guid)

    stations = length(Run.draw(definition(), 424_242).stations)
    assert stations == n()

    assert e.status == :success, "the run did not complete: #{e.status}"
    assert pays(out) == [paid(@a.guid, @a.character_id, run_pay(e))]
  end

  test "a group of three is paid each, once" do
    {e, out} = start(7, [@a, @b, @c]) |> stations_only() |> finale(@a.guid)

    assert e.status == :success

    assert Enum.sort(pays(out)) ==
             Enum.sort(for p <- [@a, @b, @c], do: paid(p.guid, p.character_id, run_pay(e)))
  end

  test "a win of a station is its last step, not a kill or a step in the middle of it" do
    {e, out} = start(3, [@a])
    run = Run.draw(definition(), 3)
    [first | _] = run.stations
    [gather | rest] = Enum.map(first, &hd/1)

    # A station is won when every step of its last group has succeeded (AutoMania's last group is two
    # steps), so the final move steps the whole group.
    {middle, [_last]} = Enum.split(rest, -1)
    last = List.last(first)

    {e, out} = step({e, out}, hd(List.flatten(run.sequence)))
    {e, out} = step({e, out}, gather)

    # The gather is not the station: nothing is won yet, nor in the middle of it.
    assert Stations.won_stations(e) == []
    assert pays(out) == []

    {e, out} = Enum.reduce(middle, {e, out}, &step(&2, &1))

    assert Stations.won_stations(e) == [],
           "a step in the middle of a station was counted as a win"

    assert pays(out) == []

    {e, _out} = Enum.reduce(last, {e, out}, &step(&2, &1))
    assert Stations.won_stations(e) == [Run.station_id(run, first)]

    # A kill is progress, never a win: the Main Event's units dying pay nothing until 4577 succeeds.
    {e, out} = start(3, [@a]) |> stations_only() |> clear_stage(5060, @a.guid)
    assert e.status == :active
    assert pays(out) == []
  end

  test "someone who arrives for the Main Event is paid the run's medal, as everyone in it" do
    {e, out} = start(11, [@a]) |> stations_only()

    {e, o} = PublicEvent.join(e, @b, 20)
    {e, out} = finale({e, out ++ o}, @a.guid)

    assert e.status == :success

    assert Enum.sort(pays(out)) ==
             Enum.sort([
               paid(@a.guid, @a.character_id, run_pay(e)),
               paid(@b.guid, @b.character_id, run_pay(e))
             ])
  end

  test "someone who leaves after one station is paid nothing" do
    run = Run.draw(definition(), 5)
    [first | _] = run.stations

    {e, out} = start(5, [@a, @b])
    {e, out} = Enum.reduce(hd(run.sequence), {e, out}, &step(&2, &1))
    {e, out} = Enum.reduce(first, {e, out}, fn s, acc -> step(acc, hd(s)) end)

    {e, o} = PublicEvent.leave(e, @b.guid, :left)

    {e, out} =
      Enum.reduce(steps_before_main(e) -- [@main | @stages], {e, out ++ o}, &step(&2, &1))

    {e, out} = finale({e, out}, @a.guid)

    assert e.status == :success
    assert pays(out) == [paid(@a.guid, @a.character_id, run_pay(e))]
  end

  test "a lost run pays nothing, and neither does one that is ended without finishing" do
    {e, out} = start(8, [@a]) |> stations_only()
    {e, o} = PublicEvent.finish(e, :failure, 99)
    assert e.status == :failure
    assert pays(out ++ o) == []

    {e, out} = start(8, [@a]) |> stations_only()
    {e, o} = PublicEvent.reset(e, 99)
    assert e.status == :failure
    assert pays(out ++ o) == []
  end

  test "the run pays once: a second success of the Main Event's step pays nothing more" do
    {e, out} = start(424_242, [@a]) |> stations_only() |> finale(@a.guid)
    assert length(pays(out)) == 1
    assert e.run_paid

    # (a run that was already paid, when its last stage is cleared, pays nothing more)
    {e, out} = start(424_242, [@a]) |> stations_only() |> clear_stage(5060, @a.guid)
    {e, out} = clear_stage({e, out}, 5061, @a.guid)
    paid = %{e | run_paid: true}
    {e, out} = clear_stage({paid, out}, 5062, @a.guid)
    assert e.status == :success
    assert pays(out) == []
  end

  test "a second run the same day pays again: there is no daily limit" do
    first = Run.draw(definition(), 100)
    second = Run.draw_again(definition(), first)

    {e1, out1} = start(100, [@a]) |> stations_only() |> finale(@a.guid)
    assert pays(out1) == [paid(@a.guid, @a.character_id, run_pay(e1))]

    {e2, out2} = start(second.seed, [@a]) |> stations_only() |> finale(@a.guid)
    assert length(second.stations) == n()
    assert e1.status == :success and e2.status == :success
    assert pays(out2) == [paid(@a.guid, @a.character_id, run_pay(e2))]
  end

  # What a run draws from `definition`: its stations are the finished ones, `n` of them, each once,
  # whole, between the opening and the Main Event; across seeds they come in different orders.
  defp assert_draws_the_finished(definition) do
    finished = definition.run.finished
    expected = Stations.stations_in_run(definition)

    orders =
      for seed <- 1..40 do
        drawn = Run.draw(definition, seed)
        ids = for group <- drawn.stations, do: Run.station_id(definition, group)

        assert length(ids) == expected, "seed #{seed} drew #{inspect(ids)}, not #{expected}"
        assert ids == Enum.uniq(ids), "seed #{seed} drew a station twice: #{inspect(ids)}"
        assert ids -- finished == [], "seed #{seed} drew a station that is not finished"

        # Each station is drawn whole, and the run plays the opening, then their steps in the drawn
        # order, then the Main Event.
        steps = Enum.flat_map(drawn.stations, fn group -> Enum.map(group, &List.flatten/1) end)

        assert drawn.sequence ==
                 Enum.map(definition.run.opening, &List.flatten/1) ++
                   steps ++ Enum.map(definition.run.main_event, &List.flatten/1)

        ids
      end

    assert orders |> Enum.uniq() |> length() > 1,
           "the draw never varies: #{inspect(Enum.uniq(orders))}"

    orders
  end

  test "a run draws as many finished stations as the definition says, in any order, and pays for each" do
    definition = definition()

    assert Stations.stations_in_run(definition) ==
             min(definition.run.draw, length(definition.run.finished))

    orders = assert_draws_the_finished(definition)

    # Every finished station comes up, because the draw is by chance (a station that never came up
    # would never be paid for).
    assert orders |> List.flatten() |> Enum.uniq() |> Enum.sort() ==
             Enum.sort(definition.run.finished)

    # Every drawn station won, and nothing is paid until the run is completed: then the station
    # amount for each and the Main Event's.
    drawn = Run.draw(definition, 1)
    {e, out} = start(1, [@a]) |> stations_only()

    assert e.status == :active
    assert pays(out) == []

    assert Enum.sort(Stations.won_stations(e)) ==
             Stations.drawn_ids(definition, drawn) |> Enum.sort()

    {e, out} = finale({e, out}, @a.guid)

    assert e.status == :success, "the run did not complete: #{e.status}"
    assert pays(out) == [paid(@a.guid, @a.character_id, run_pay(e))]
  end

  test "a run with both the Basement and the Ferris Wheel finished draws both, in either order, and pays for each" do
    two = two_stations()
    assert Enum.sort(two.run.finished) == Enum.sort([@bargain, @ferris])

    orders = assert_draws_the_finished(two)
    assert orders |> Enum.uniq() |> length() == 2

    {e, out} = start(1, [@a], two) |> stations_only()

    assert e.status == :active
    assert pays(out) == []
    assert Enum.sort(Stations.won_stations(e)) == Enum.sort([@bargain, @ferris])

    {e, out} = finale({e, out}, @a.guid)

    assert e.status == :success, "the run did not complete: #{e.status}"

    # Two stations and no bonus goals score 500 points: bronze (400 to 599), as the thresholds test says.
    assert pays(out) == [paid(@a.guid, @a.character_id, Stations.actions(two, :bronze))]
  end

  # The Bargain Basement's clock is its four-minute objective (4608). The definition pins the time goal here, in
  # this test's own copy, so the run can lose the Basement on time as the game does (the definition has no time
  # goal of its own).
  @basement_clock 4608

  test "a Basement whose clock ran out is not won: the run pays the medal the other steps reach" do
    timed = put_in(two_stations(), [:run, :time_goals], %{@bargain => @basement_clock})

    {e, out} = start(424_242, [@a], timed) |> late_basement() |> finale(@a.guid)

    assert Stations.won_stations(e) == [@ferris], "the Basement is won after its clock ran out"
    refute e.objectives[4572].status == :succeeded, "the bobbleheads succeeded with none found"

    # The Main Event's 300 and the Ferris Wheel's capture step (100): nothing from the lost Basement.
    assert PublicEvent.medal_points(e) == 400
    assert pays(out) == [paid(@a.guid, @a.character_id, Stations.actions(timed, :bronze))]
  end

  describe "the end the client shows" do
    # The end packet (`ServerPublicEventEnd`, the scoreboard's "You've earned ... rewards!") carries the reward
    # tier of the medal the run pays, and the thresholds it was judged by, so the two agree.
    test "every member's end packet carries the medal the run pays, and the thresholds it was judged by" do
      {e, out} = start(424_242, [@a, @b]) |> stations_only() |> finale(@a.guid)
      assert e.status == :success

      tier = PublicEvent.medal_tier(e, 0)
      assert tier >= 1, "the run has no medal: #{PublicEvent.medal_points(e)} points"

      ends =
        for {:send, guid, %BezgelorProtocol.Packets.World.ServerPublicEventEnd{} = p} <- out,
            do: {guid, p}

      assert Enum.sort(Enum.map(ends, &elem(&1, 0))) == Enum.sort([@a.guid, @b.guid])

      for {_guid, p} <- ends do
        assert p.reward_tier == tier,
               "the end packet says tier #{p.reward_tier}, the pay is tier #{tier}"

        assert p.reward_thresholds == e.thresholds
      end

      # The pay the same run gives is that tier's actions, to each member.
      assert Enum.sort(pays(out)) ==
               Enum.sort([
                 paid(@a.guid, @a.character_id, Stations.actions(definition(), medal_name(tier))),
                 paid(@b.guid, @b.character_id, Stations.actions(definition(), medal_name(tier)))
               ])
    end
  end

  describe "the medal" do
    test "a run without any bonus is not gold, and a run with every bonus is" do
      {e, _} = start(424_242, [@a], two_stations()) |> stations_only() |> finale(@a.guid)
      assert e.status == :success

      # The two stations' steps and the Main Event: the Ferris Wheel's capture step and the
      # Bargain Basement's goal (which comes with its plushies, `succeed_with`); the bobbleheads
      # are not given, they score when found.
      least = PublicEvent.medal_points(e)
      assert least == 500, "the least run's points: #{least}"
      assert PublicEvent.medal_tier(e, 0) == 1, "the least run is bronze (#{least} points)"

      # Every bonus there is: the bobbleheads, the Ferris Wheel Heights' nests and its unique
      # Mall Slank (the stations' optional objectives).
      {e, _} = start(424_242, [@a], two_stations()) |> stations_only()
      {e, out} = Enum.reduce([4572, 4488, 4489], {e, []}, &step(&2, &1))
      {e, _out} = finale({e, out}, @a.guid)

      full = PublicEvent.medal_points(e)
      assert full == 800, "every bonus's points: #{full}"
      assert PublicEvent.medal_tier(e, 0) == 3, "no gold with every bonus (#{full} points)"
    end

    test "the run with the Basement and the Ferris Wheel has thresholds of 400, 600 and 700" do
      assert two_stations().medal == :points
      assert two_stations().threshold_shares == [20, 60, 80]

      # The Main Event's own 300 points are earned by finishing and earn no medal; on top of them the
      # run offers the Basement's goal and bobbleheads (100 each) and the Ferris Wheel's capture step
      # and two optional goals (100 each, the two goals opened by its script): 500 points, of which
      # bronze needs a fifth, silver three fifths and gold 80 per cent (our choice inside the recorded bracket).
      {e, _} = start(424_242, [@a], two_stations())
      assert e.objectives[@main].def.medal_points == 300
      assert e.thresholds == [400, 600, 700]
    end

    # The medal of a run that played `goals` (objective ids succeeded on top of its stations in time).
    defp medal_after(run, goals) do
      {e, out} = Enum.reduce(goals, run, &step(&2, &1))
      {e, _out} = finale({e, out}, @a.guid)
      assert e.status == :success
      {PublicEvent.medal_points(e), PublicEvent.medal_tier(e, 0)}
    end

    test "each goal moves the medal as the thresholds say (the Basement and the Ferris Wheel pinned)" do
      in_time = fn -> start(424_242, [@a], two_stations()) |> stations_only() end

      assert {500, 1} = medal_after(in_time.(), [])
      assert {600, 2} = medal_after(in_time.(), [4572])
      assert {600, 2} = medal_after(in_time.(), [4488])
      assert {700, 3} = medal_after(in_time.(), [4572, 4488])
      assert {800, 3} = medal_after(in_time.(), [4572, 4488, 4489])
    end

    # A Basement whose four minutes (4608) ran out before its plushies were gathered: its goal does not score.
    defp late_basement(run) do
      run
      |> elem(0)
      |> steps_before_main()
      |> Enum.reduce(run, fn id, acc ->
        {e, out} = step(acc, id)

        if id == @bargain do
          {e, o} = PublicEvent.fail(e, 4608, 15)
          {e, out ++ o}
        else
          {e, out}
        end
      end)
    end

    test "a late Basement scores nothing: the other goals make 700, gold at 80% of the pool, and one less is silver" do
      late = fn -> start(424_242, [@a], two_stations()) |> late_basement() end

      # The Main Event's 300 and the Ferris Wheel's capture step: the Basement's 100 is not there.
      assert {400, 1} = medal_after(late.(), [])

      # The pool is 500 bonus points (the Basement's 100 and its bobbleheads' 100 among them): without the
      # Basement's 100 the run keeps 400 of 500, which is 80%, the gold share (thresholds 400, 600, 700).
      assert {700, 3} = medal_after(late.(), [4572, 4488, 4489])
      assert {600, 2} = medal_after(late.(), [4572, 4488])
    end

    test "a longer run has higher thresholds, and finishing alone is no medal at any length" do
      one = two_stations()
      five = put_in(one, [:run, :finished], nil)

      thresholds = fn definition ->
        drawn = Run.draw(definition, 1)
        {e, _} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
        {length(drawn.stations), e.thresholds}
      end

      assert {2, [b1, _, g1]} = thresholds.(one)
      assert {5, [b5, _, g5]} = thresholds.(five)
      assert g5 > g1 and b5 > b1
      assert b1 > 300 and b5 > 300, "the Main Event's 300 points alone are a medal"
    end
  end
end
