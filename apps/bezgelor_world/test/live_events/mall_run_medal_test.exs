defmodule BezgelorWorld.LiveEvents.MallRunMedalTest do
  @moduledoc """
  What a completed SuperMall run pays, by its medal (`run.reward` in the 679 definition, read by
  `BezgelorWorld.PublicEvent.Run.payout/2`): ColdCash gold 30, silver 20, bronze 10 (bronze is a guess),
  one OmniBit for every medal, and the medal's bag: gold the Winterfest Bonus Bag (85134), silver the
  Winterfest Promotional Pack (85133), bronze none.

  The pay is once, when the run is completed, to each member present then. The tests play a run of
  each seed in `@seeds`, win bonus goals until the run reaches the medal the test asks for, and check the
  pay the zone is given (`{:run_pay, guid, character_id, actions}`).
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}

  @event 679
  @main 4577
  @stages [5060, 5061, 5062]
  @seeds [11, 22, 33]

  @a %{guid: 0x2000_0031, character_id: 9_101, name: "Ann", class: 1, path: 0, level: 20}
  @b %{guid: 0x2000_0032, character_id: 9_102, name: "Bo", class: 2, path: 0, level: 20}

  setup do
    Definitions.reload()
    :ok
  end

  defp definition, do: Definitions.get(@event)

  defp start(seed, players) do
    drawn = Run.draw(definition(), seed)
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

  defp steps_before_main(e) do
    e.definition.sequence |> List.flatten() |> Enum.take_while(&(&1 != @main))
  end

  defp stations_only({e, out}) do
    Enum.reduce(steps_before_main(e) -- [@main | @stages], {e, out}, &step(&2, &1))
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

  defp finale({e, out}, killer), do: Enum.reduce(@stages, {e, out}, &clear_stage(&2, &1, killer))

  defp pays(out), do: for({:run_pay, guid, cid, actions} <- out, do: {guid, cid, actions})

  # The actions a member of the medal `tier` is paid (what the zone is handed).
  defp expected(tier), do: Run.payout(definition(), tier)

  # Succeeds the bonus goals still open, one at a time, until the run's medal is `target`.
  # The goals the stations' scripts open (the engine-only test runs no scripts): the Ferris Wheel's nests and
  # Mall Slank open when its gather succeeds (scripts/winterfest/ferris_wheel.ex:30-36), and the Doorbuster's
  # clock opens when a store step is active (scripts/winterfest/doorbuster.ex:107-109).
  defp script_goals({e, out}) do
    e = if status_of(e, 4567) == :succeeded, do: activate_all(e, [4488, 4489]), else: e
    e = if status_of(e, 4502) in [:active, :succeeded], do: activate_all(e, [4559]), else: e
    {e, out}
  end

  defp status_of(e, id) do
    case e.objectives[id] do
      nil -> nil
      o -> o.status
    end
  end

  defp activate_all(e, ids) do
    Enum.reduce(ids, e, fn id, e ->
      if status_of(e, id) == :inactive do
        {e2, _out} = PublicEvent.activate(e, id, 0)
        e2
      else
        e
      end
    end)
  end

  # Plays the open bonus goals until the run has `target`, repeating the pass: a goal that opens when another
  # succeeds is tried in the next pass. A goal that would lift the run past `target` is skipped (one goal can
  # carry a run from bronze to gold), so the run stops at the medal asked for.
  defp play_to_medal({e, out}, target) do
    {e2, out2} = Enum.reduce(open_bonus(e), {e, out}, &try_goal(&2, &1, target))

    cond do
      PublicEvent.medal_tier(e2, 0) >= target -> {e2, out2}
      PublicEvent.medal_points(e2) == PublicEvent.medal_points(e) -> {e2, out2}
      true -> play_to_medal({e2, out2}, target)
    end
  end

  defp open_bonus(e) do
    e.objectives
    |> Enum.filter(fn {_id, o} ->
      o.def.category in [:optional, :challenge] and (o.def.medal_points || 0) > 0 and
        o.status == :active
    end)
    |> Enum.map(&elem(&1, 0))
    |> Enum.sort()
  end

  defp try_goal({e, out}, id, target) do
    cond do
      PublicEvent.medal_tier(e, 0) >= target ->
        {e, out}

      true ->
        {e2, out2} = step({e, out}, id)
        if PublicEvent.medal_tier(e2, 0) > target, do: {e, out}, else: {e2, out2}
    end
  end

  # Plays a run of `seed` to at least medal `target` (bonus goals only add points), completes it, and
  # returns {the medal the run has, the pay the zone is handed}.
  defp played(seed, target) do
    {e, out} = start(seed, [@a]) |> stations_only() |> script_goals() |> play_to_medal(target)
    {e, out} = finale({e, out}, @a.guid)
    assert e.status == :success, "seed #{seed}: the run did not complete: #{e.status}"
    {PublicEvent.medal_tier(e, 0), pays(out), e}
  end

  defp medal_info(e),
    do: "#{PublicEvent.medal_points(e)} points, thresholds #{inspect(e.thresholds)}"

  test "a gold run pays each member 30 ColdCash, an OmniBit and the Bonus Bag, once, on every seed" do
    for seed <- @seeds do
      {tier, pay, e} = played(seed, 3)

      unplayed =
        for {id, o} <- e.objectives,
            o.def.category in [:optional, :challenge],
            (o.def.medal_points || 0) > 0,
            o.status != :succeeded,
            do: {id, o.def.medal_points, o.status}

      assert tier == 3,
             "seed #{seed}: no gold, the run has medal #{tier} (#{medal_info(e)}); bonus goals not succeeded: #{inspect(unplayed)}"

      assert pay == [{@a.guid, @a.character_id, expected(3)}], "seed #{seed}: gold pay"
    end
  end

  test "a run of at least silver pays its medal's amount, on every seed" do
    # The stations alone can carry a run past silver on some draws (seed 11: 1,200 points against 1,180 for
    # gold), so a silver run is not drawn on every seed; the pay is checked for the medal each run has.
    for seed <- @seeds do
      {tier, pay, e} = played(seed, 2)
      assert tier >= 2, "seed #{seed}: below silver, the run has medal #{tier} (#{medal_info(e)})"

      assert pay == [{@a.guid, @a.character_id, expected(tier)}],
             "seed #{seed}: pay of medal #{tier}"
    end
  end

  test "a run pays the amount of the medal it has, and nothing without one, on every seed" do
    for seed <- @seeds do
      {tier, pay, e} = played(seed, 1)
      expected_pay = if tier == 0, do: [], else: [{@a.guid, @a.character_id, expected(tier)}]

      assert pay == expected_pay,
             "seed #{seed}: medal #{tier} (#{medal_info(e)}) paid #{inspect(pay)}"
    end
  end

  # Every draw of the open stations: the run's steps and the Main Event with no bonus goal. Such a run has no
  # medal below bronze (the thresholds are 20, 60 and 80 percent of the bonus points, and the Main Event's 300 is
  # over the bronze threshold); a draw that ends below bronze would be reported here by its seed.
  test "a run that finishes every station and the Main Event, and no bonus goal, is at least bronze, on every draw" do
    below =
      Enum.flat_map(1..300, fn seed ->
        {e, _out} = start(seed, [@a]) |> stations_only() |> finale(@a.guid)
        tier = PublicEvent.medal_tier(e, 0)
        if tier < 1, do: [{seed, tier, medal_info(e)}], else: []
      end)

    assert below == [], "draws below bronze: #{inspect(Enum.take(below, 5))}"
  end

  # Every subset of `list` of `k` elements, in order.
  defp combos(_list, 0), do: [[]]
  defp combos([], _k), do: []
  defp combos([h | t], k), do: for(c <- combos(t, k - 1), do: [h | c]) ++ combos(t, k)

  test "every combination of up to five finished stations, played with no bonus goal, is at least bronze" do
    finished = definition().run.finished
    subsets = for k <- 1..min(5, length(finished)), c <- combos(finished, k), do: c

    assert subsets != [], "the definition finishes no station"

    below =
      Enum.flat_map(subsets, fn combo ->
        drawn = Run.draw(put_in(definition(), [:run, :finished], combo), 1)

        assert length(drawn.stations) == length(combo),
               "#{inspect(combo)} drew #{length(drawn.stations)}"

        {e, out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
        {e, o} = PublicEvent.join(e, @a, 1)
        {e, _out} = {e, out ++ o} |> stations_only() |> finale(@a.guid)
        tier = PublicEvent.medal_tier(e, 0)

        if tier < 1, do: [{combo, tier, medal_info(e)}], else: []
      end)

    assert below == [], "combinations below bronze: #{inspect(Enum.take(below, 3))}"
  end

  # The Ferris Wheel Heights alone, with its goals in `hold` held to the finish (`hold_unless_failed` of the run's
  # own definition, a copy: definition 679 is not changed). `scripts?` runs the stations' scripts, which open the
  # nests and succeed the Mall Slank (the finale's clear takes it); without them the nests stay closed. A held goal
  # that is active when the Main Event ends succeeds in `finish_out`, after the medal's own steps.
  defp ferris_alone(hold, scripts?) do
    drawn = Run.draw(put_in(definition(), [:run, :finished], [4_567]), 1)
    drawn = Map.put(drawn, :hold_unless_failed, hold)
    {e, out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)
    {e, o} = PublicEvent.join(e, @a, 1)

    {e, out} = {e, out ++ o} |> stations_only()
    {e, out} = if scripts?, do: script_goals({e, out}), else: {e, out}
    {e, out} = finale({e, out}, @a.guid)
    assert e.status == :success, "the run did not complete: #{e.status}"
    {e, out}
  end

  test "a goal held to the finish counts in the medal the run ends with: 500 points is silver, 600 with the held nest is gold" do
    # Thresholds [360, 480, 540] = 300 + 20, 60 and 80 percent of 300 (the Ferris Wheel's capture, nests and
    # Mall Slank, 100 each, are the drawn pool's bonus points). The Main Event's 300 and the capture's 100, and
    # with the scripts the Mall Slank's 100 (the finale takes it):
    # 500, silver. The nest 4488 held to the finish adds 100: 600, gold.
    {silver, out_silver} = ferris_alone([], true)
    assert PublicEvent.medal_points(silver) == 500
    assert silver.thresholds == [360, 480, 540]
    assert PublicEvent.medal_tier(silver, 0) == 2

    assert pays(out_silver) == [
             {@a.guid, @a.character_id,
              [
                {:run_currency, 9, 20},
                {:account_currency, 6, 1, {:public_event, @event}},
                {:item, 85_133, 1}
              ]}
           ]

    {gold, out_gold} = ferris_alone([4_488], true)
    assert PublicEvent.medal_points(gold) == 600
    assert PublicEvent.medal_tier(gold, 0) == 3

    assert pays(out_gold) == [
             {@a.guid, @a.character_id,
              [
                {:run_currency, 9, 30},
                {:account_currency, 6, 1, {:public_event, @event}},
                {:item, 85_134, 1}
              ]}
           ]
  end

  test "without the scripts the Ferris run is bronze: 400 points, the capture and the Main Event only" do
    {bronze, out_bronze} = ferris_alone([], false)
    assert PublicEvent.medal_points(bronze) == 400
    assert PublicEvent.medal_tier(bronze, 0) == 1

    assert pays(out_bronze) == [
             {@a.guid, @a.character_id,
              [
                {:run_currency, 9, 10},
                {:account_currency, 6, 1, {:public_event, @event}},
                {:item, 85_133, 1}
              ]}
           ]
  end

  test "gold pays the Bonus Bag, and silver and bronze the Promotional Pack, one each" do
    bags = fn tier ->
      for {:item, id, count} <- Run.payout(definition(), tier), do: {id, count}
    end

    assert bags.(3) == [{85_134, 1}]
    assert bags.(2) == [{85_133, 1}]
    assert bags.(1) == [{85_133, 1}]
  end

  test "each medal pays exactly the recorded amounts" do
    assert Run.payout(definition(), 3) ==
             [
               {:run_currency, 9, 30},
               {:account_currency, 6, 1, {:public_event, @event}},
               {:item, 85_134, 1}
             ]

    assert Run.payout(definition(), 2) ==
             [
               {:run_currency, 9, 20},
               {:account_currency, 6, 1, {:public_event, @event}},
               {:item, 85_133, 1}
             ]

    assert Run.payout(definition(), 1) ==
             [
               {:run_currency, 9, 10},
               {:account_currency, 6, 1, {:public_event, @event}},
               {:item, 85_133, 1}
             ]

    assert Run.payout(definition(), 0) == []
  end

  test "a second completed run pays again, the same amount" do
    for seed <- @seeds do
      {tier, first, _e} = played(seed, 1)
      assert first == [{@a.guid, @a.character_id, expected(tier)}]

      second_draw = Run.draw_again(definition(), Run.draw(definition(), seed))
      {e, out} = start(second_draw.seed, [@a]) |> stations_only() |> play_to_medal(tier)
      {e, out} = finale({e, out}, @a.guid)

      assert e.status == :success

      assert pays(out) == [{@a.guid, @a.character_id, expected(PublicEvent.medal_tier(e, 0))}],
             "seed #{seed}: second run, medal #{PublicEvent.medal_tier(e, 0)} (#{medal_info(e)})"
    end
  end

  test "a member who joins for the Main Event is paid the run's medal" do
    {e, out} = start(22, [@a]) |> stations_only()
    {e, o} = PublicEvent.join(e, @b, 20)
    {e, out} = finale({e, out ++ o}, @a.guid)

    assert e.status == :success

    assert Enum.sort(pays(out)) ==
             Enum.sort([
               {@a.guid, @a.character_id, expected(PublicEvent.medal_tier(e, 0))},
               {@b.guid, @b.character_id, expected(PublicEvent.medal_tier(e, 0))}
             ])
  end

  test "a member who left before the end is not paid" do
    {e, out} = start(33, [@a, @b]) |> stations_only()
    {e, o} = PublicEvent.leave(e, @b.guid, :left)
    {e, out} = finale({e, out ++ o}, @a.guid)

    assert e.status == :success
    assert pays(out) == [{@a.guid, @a.character_id, expected(PublicEvent.medal_tier(e, 0))}]
  end

  test "a lost or abandoned run pays nothing" do
    {e, out} = start(11, [@a]) |> stations_only()
    {e, o} = PublicEvent.finish(e, :failure, 99)
    assert e.status == :failure
    assert pays(out ++ o) == []

    {e, out} = start(11, [@a]) |> stations_only()
    {_e, o} = PublicEvent.reset(e, 99)
    assert pays(out ++ o) == []
  end

  test "a Signature account's run ColdCash is a quarter more, rounded down (the recordings: 20 gives 25, 30 gives 37)" do
    assert Run.signature(20) == 25
    assert Run.signature(30) == 37
    assert Run.signature(10) == 12
  end

  # The five recorded retail runs: each run's points on the retail
  # scale (the Main Event's 300 and 1,500 bonus points, 1,800 in all) and the medal the recording shows.
  # The 80% rule (bronze 20, silver 60, gold 80 of the bonus) is applied to that scale.
  @recorded [
    {"A", 1700, 3},
    {"I", 1700, 3},
    {"C", 1400, 2},
    {"B", 1300, 2},
    {"E", 1200, 2},
    {"E", 1400, 2}
  ]

  defp medal_of(points, [b, s, g]), do: Enum.count([b, s, g], &(points >= &1))

  # Arithmetic on a hypothetical pool of 1,500 points (the retail scale), not a run of the code: it checks
  # the shares and the medal of each recorded run on that scale.
  test "arithmetic only: on a hypothetical 1,500-point retail scale each recorded run is in its recorded medal" do
    retail = [300 + div(1500 * 20, 100), 300 + div(1500 * 60, 100), 300 + div(1500 * 80, 100)]
    assert retail == [600, 1200, 1500]

    for {run, points, medal} <- @recorded do
      assert medal_of(points, retail) == medal,
             "recorded run #{run} (#{points} of 1,800) should be medal #{medal} on the retail scale"
    end
  end

  test "a run's thresholds count the stations it drew: six finished and five drawn give the thresholds of the five" do
    six = [4_609, 4_567, 4_603, 4_537, 4_526, 4_616]
    finished6 = put_in(definition(), [:run, :finished], six)
    drawn = Run.draw(finished6, 3)
    assert length(drawn.run.stations) == 5

    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

    bonus =
      for id <- Run.scoring_ids(drawn),
          id != @main,
          reduce: 0,
          do: (sum -> sum + e.objectives[id].def.medal_points)

    assert e.thresholds == [
             300 + ceil_share(bonus, 20),
             300 + ceil_share(bonus, 60),
             300 + ceil_share(bonus, 80)
           ]

    # The sixth finished station was not drawn, so none of its steps is scored. Run.pool/1 gives the finished
    # stations of the whole pool, each as a group of steps; the undrawn one is the group whose id is not drawn.
    drawn_ids = for group <- drawn.run.stations, do: Run.station_id(drawn, group)

    undrawn =
      for group <- Run.pool(drawn),
          id = Run.station_id(drawn, group),
          id not in drawn_ids,
          do: group

    assert length(undrawn) == 1, "the sixth finished station is not drawn: #{inspect(undrawn)}"
    undrawn_steps = undrawn |> List.flatten()

    assert Enum.all?(undrawn_steps, &(&1 not in Run.scoring_ids(drawn))),
           "an undrawn station scores: #{inspect(undrawn_steps)}"
  end

  test "a run's thresholds are 20, 60 and 80 percent of its drawn stations' points over the Main Event's 300" do
    for seed <- @seeds do
      drawn = Run.draw(definition(), seed)
      {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

      # (the drawn stations' points, from the client's medalPointValue rows, without the Main Event's)
      bonus =
        for id <- Run.scoring_ids(drawn),
            id != @main,
            reduce: 0,
            do: (sum -> sum + e.objectives[id].def.medal_points)

      assert e.objectives[@main].def.medal_points == 300
      gold = 300 + ceil_share(bonus, 80)
      assert e.thresholds == [300 + ceil_share(bonus, 20), 300 + ceil_share(bonus, 60), gold]
      assert PublicEvent.tier(e, gold) == 3
      assert PublicEvent.tier(e, gold - 1) == 2
      assert PublicEvent.tier(e, 300) == 0, "the Main Event alone is no medal"
    end
  end

  # A share of a pool, rounded up (`PublicEvent.run_thresholds/1`).
  defp ceil_share(bonus, percent), do: div(bonus * percent + 99, 100)

  test "a share of a pool that is not a whole number of points rounds up, not down" do
    drawn = Run.draw(definition(), hd(@seeds))
    {e, _out} = PublicEvent.new(BezgelorData.PublicEvents.template(@event), drawn, 0)

    # One point more on a drawn bonus goal makes the pool 1 point past a multiple of 5, so 20% is not whole:
    # 20% of 26 is 5.2 (rounds up to 6, floors to 5).
    [id | _] = for id <- Run.scoring_ids(drawn), id != @main, do: id

    e = %{
      e
      | objectives:
          Map.update!(e.objectives, id, fn o ->
            %{o | def: %{o.def | medal_points: o.def.medal_points + 1}}
          end)
    }

    bonus =
      for id <- Run.scoring_ids(drawn),
          id != @main,
          reduce: 0,
          do: (sum -> sum + e.objectives[id].def.medal_points)

    assert rem(bonus * 20, 100) != 0,
           "the pool #{bonus} is whole at 20%, the case does not differ"

    [bronze, silver, gold] = PublicEvent.run_thresholds(e)
    assert bronze == 300 + ceil_share(bonus, 20)
    assert bronze == 300 + div(bonus * 20, 100) + 1
    assert silver == 300 + ceil_share(bonus, 60)
    assert gold == 300 + ceil_share(bonus, 80)
  end

  # A station's goals are in the pool when the station is drawn (its own goals, and the ones it alongside or
  # offers), and in no other: a run that did not draw the station scores none of them.
  @station_goals %{4609 => [4608], 4567 => [4488, 4489], 4603 => [4602], 4537 => [4559]}

  test "the pool is the drawn stations' goals: no goal of a station the run did not draw counts" do
    for seed <- 1..30, reduce: :ok do
      :ok ->
        drawn = Run.draw(definition(), seed)
        drawn_ids = for group <- drawn.run.stations, do: Run.station_id(drawn, group)
        pool = Run.scoring_ids(drawn)

        for {station, goals} <- @station_goals do
          if station in drawn_ids do
            for id <- goals,
                do:
                  assert(
                    id in pool,
                    "seed #{seed}: goal #{id} of drawn #{station} is not in the pool"
                  )
          else
            for id <- goals,
                do:
                  refute(
                    id in pool,
                    "seed #{seed}: goal #{id} of undrawn #{station} is in the pool"
                  )
          end
        end

        :ok
    end
  end
end
