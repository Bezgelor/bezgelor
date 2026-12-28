defmodule BezgelorWorld.MallRunStations.Steps do
  @moduledoc false
  # Succeeds a step the test names, as a station's own test does for a step that is played elsewhere
  # (the Ferris Wheel's twenty captures carry a 4 s cooldown each). Called as
  # `trigger(zone, "Steps", :on_signal, [:succeed | :fail, {event, objective}])`.
  use BezgelorWorld.Script

  @impl true
  def on_signal(:succeed, {event, objective}, _ctx),
    do: [{:public_event, :succeed, event, objective}]

  # A goal the test makes fail (a clock that is too long to wait for), as a run does when it runs out.
  def on_signal(:fail, {event, objective}, _ctx),
    do: [{:public_event, :fail, event, objective}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.MallRunStations do
  @moduledoc """
  How the SuperMall's tests play the stations of a run. Definition 679's `run.finished` says which
  stations a run may draw, and a run draws `min(run.draw, length(run.finished))` of them in a random
  order; the tests that play a run follow what was drawn, so a station joining `finished` needs no
  edit of those tests. What a test cannot know without help is how to play a station, and that is
  this registry: **a station id => what plays it**.

  Each entry is a map:

    * `:name` - what the station is called in a failure message.
    * `:scripts` - the zone scripts the station needs besides the mall's map script
      (`{:map, [3094], Module, nil}` entries), so the zone the test starts has them.
    * `:win` - `fn zone, player, others -> :ok end` plays the station in a real zone, the way a
      player does (the walks, the uses, the kills), until the station is won. `player` is the one
      who plays and `others` are the other members of the group, who stand at every marker with
      them. The station's own first step is open when it is called.
    * `:lose` - only for a station with a time goal (`run.time_goals`): `fn {event, out} -> {event,
      out} end` plays the station in a `BezgelorWorld.PublicEvent` to the loss the game gives it
      (the time runs out) and then on to the step that lets the run go on, so the station is not
      won and the run is. A station without a time goal cannot be lost by time and has none.

  Leaving the zone and dying are not station-specific: the tests do them to the player directly.

  A station in `finished` without an entry makes `check!/1` fail with the message that says what
  to add: a station cannot join the draw without a way to win it (and to lose it, when it is timed)
  in a real zone.
  """
  import ExUnit.Assertions

  import BezgelorWorld.ScriptCase, only: [activity: 2, creatures_of: 4, eventually: 2, trigger: 4]
  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Definitions, Run}
  alias BezgelorCore.TimeScale
  alias BezgelorWorld.Zone.Instance

  @event 679
  @mall 3094
  # The greeter's place, far from the Bargain Basement (a step over 20 m is a relocation).
  @far_from_the_store {560.9, -908.1, 119.0}

  @path "apps/bezgelor_world/test/support/mall_run_stations.ex"

  # -- what a test asks ------------------------------------------------------------------

  @doc "The mall's world id."
  def mall, do: @mall

  @doc "The definition of the run, as the game loads it."
  def definition, do: Definitions.get(@event)

  @doc """
  The same definition with `run.finished` replaced: for a test that is about particular stations
  (their medal points, their order), not about whatever the pool holds today.
  """
  def with_finished(definition, finished), do: put_in(definition, [:run, :finished], finished)

  @doc "How many stations a run of `definition` draws: `min(run.draw, length(run.finished))`."
  def stations_in_run(definition) do
    run = definition.run
    min(run.draw || length(run.finished), length(run.finished))
  end

  @doc """
  What a member is paid for a completed run of `medal` (`:gold`, `:silver` or `:bronze`): the reward
  actions `BezgelorWorld.PublicEvent.Run.payout/2` gives, read from `run.reward`. The medal is the run's
  group medal, so a member who arrived late gets the same actions.
  """
  def actions(definition, medal) when medal in [:gold, :silver, :bronze],
    do: BezgelorWorld.PublicEvent.Run.payout(definition, tier(medal))

  @doc "The ColdCash a run of `medal` pays (`run.reward`, by medal)."
  def pay(definition, medal) when medal in [:gold, :silver, :bronze],
    do: definition.run.reward[Atom.to_string(medal)]

  defp tier(:bronze), do: 1
  defp tier(:silver), do: 2
  defp tier(:gold), do: 3

  @doc """
  The medal the run in `zone` has, as the zone's summary shows it (`PublicEvent.summary/2`, `run_medal`):
  `%{tier, points, thresholds}`, tier 0 when the run has no medal. It is read from the running event or the
  finished one, which the zone keeps as its last summary until it is restarted, so call it before a restart.
  """
  def run_medal(zone) do
    list = activity(zone, :public_events)

    case Enum.find(list.running ++ list.finished, &(&1.id == @event)) do
      %{run_medal: %{} = medal} -> medal
      other -> flunk("no run medal for the event: #{inspect(other && Map.keys(other))}")
    end
  end

  @doc """
  The medal the run in `zone` has and what a member is paid for it: `{medal, amount}`, `medal` `:bronze`,
  `:silver` or `:gold`, `amount` the ColdCash of `run.reward` for that medal. Read this, not a number, so a
  test follows the stations the run drew.
  """
  def medal_pay(zone) do
    %{tier: tier} = medal = run_medal(zone)

    if tier < 1,
      do:
        flunk(
          "the run has no medal: #{medal.points} points, thresholds #{inspect(medal.thresholds)}"
        )

    medal_name = Enum.at([:bronze, :silver, :gold], tier - 1)
    {medal_name, pay(definition(), medal_name)}
  end

  # The bonus goals of the drawn stations that a player wins in a zone: the Ferris Wheel Heights' nests and
  # Mall Slank (opened by its gather), and the Shop's and the Doorbuster's time goals (settled by their wins).
  @bonus_goals [4488, 4489, 4602, 4559]

  @doc """
  The bonus goals a player wins in a run, as the stations' own tests win them: each one that is open is
  succeeded (a step played elsewhere, as `trigger/4` does for the Ferris Wheel's nests). Returns each goal's
  status after, so a test asserts the goals were won, not only asked for.
  """
  def win_bonuses(zone) do
    for goal <- @bonus_goals do
      if objective_status(zone, goal) == :active,
        do: assert(:ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, goal}]))

      {goal, objective_status(zone, goal)}
    end
  end

  defp objective_status(zone, id) do
    case Enum.find(activity(zone, :public_events).running, &(&1.id == @event)) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  @doc """
  The stations of the drawn run `e` (a `PublicEvent` with a run) that are won: every objective of the station's last
  step has succeeded, and its time goal (`run.time_goals`) has not failed. A station whose clock ran out is won
  when its steps are (the clock costs only its bonus). Returns station ids in the drawn order.
  """
  def won_stations(e) do
    statuses = Map.new(e.objectives, fn {id, o} -> {id, o.status} end)

    for group <- e.definition.run.stations,
        station = Run.station_id(e.definition, group),
        Run.station_done?(e.definition, station, statuses),
        not timed_out?(e, station, statuses),
        do: station
  end

  defp timed_out?(e, station, statuses) do
    case Run.time_goal(e.definition, station) do
      nil -> false
      goal -> Map.get(statuses, goal) == :failed
    end
  end

  @doc "The station ids a run of `definition` may draw."
  def finished(definition), do: definition.run.finished

  @doc "The station ids in the order the drawn run plays them (`drawn.stations`, `Run.draw/2`)."
  def drawn_ids(definition, drawn),
    do: for(group <- drawn.stations, do: Run.station_id(definition, group))

  @doc """
  A seed whose drawn run holds a station with a time goal (`run.time_goals`), with that station's
  id: the run a test needs to lose a station by time. Fails when no seed up to 2000 does.
  """
  def seed_with_timed_station(definition) do
    timed = timed_stations(definition)

    found =
      Enum.find_value(1..2_000, fn seed ->
        ids = drawn_ids(definition, Run.draw(definition, seed))

        case Enum.find(ids, &(&1 in timed)) do
          nil -> nil
          id -> {seed, id}
        end
      end)

    found ||
      flunk(
        "no seed up to 2000 draws a station with a time goal (time goals: #{inspect(timed)}, " <>
          "finished: #{inspect(finished(definition))})"
      )
  end

  @doc "The finished stations that are timed (`run.time_goals`)."
  def timed_stations(definition),
    do: Enum.filter(finished(definition), &(Run.time_goal(definition, &1) != nil))

  # -- the guard --------------------------------------------------------------------------

  @doc """
  Fails, naming each one, when a finished station has no player in the registry (or a timed one has
  no loss). Every test that plays a run calls it first.
  """
  def check!(definition \\ definition()) do
    missing = Enum.reject(finished(definition), &Map.has_key?(registry(), &1))

    if missing != [] do
      flunk(
        Enum.map_join(missing, "\n", fn id ->
          "add a player for station #{id} to MallRunStations (#{@path}): " <>
            "it is in the definition's `run.finished` and a run may draw it, but no test can win it " <>
            "in a real zone (an entry needs :name, :scripts and :win)"
        end)
      )
    end

    timeless =
      for id <- timed_stations(definition), not is_function(registry()[id][:lose], 1), do: id

    if timeless != [] do
      flunk(
        Enum.map_join(timeless, "\n", fn id ->
          "add a loss for station #{id} to MallRunStations (#{@path}): " <>
            "it has a time goal in `run.time_goals`, so a run can lose it, and no test can (a :lose entry)"
        end)
      )
    end

    :ok
  end

  @doc "The zone scripts a zone that plays runs of `definition` needs."
  def zone_scripts(extra \\ []) do
    check!()

    stations =
      for id <- finished(definition()), script <- registry()[id].scripts, uniq: true, do: script

    [{:map, [@mall], BezgelorWorld.Scripts.ProtostarWinterfestMapScript, nil}] ++
      stations ++ [{:map, [@mall], BezgelorWorld.MallRunStations.Steps, nil}] ++ extra
  end

  # -- playing in a zone ------------------------------------------------------------------

  @doc "The stations the zone's running run drew, in the order it plays them."
  def drawn_in_zone(zone) do
    finished = finished(definition())
    for [first | _] <- running(zone).run.sequence, first in finished, do: first
  end

  @doc """
  Waits until the player's test connection has handed over everything the zone has sent it, and drops
  those packets (each accepted by the client). The connection has the client's parser read every packet
  before it passes it on, so after a station that sends many (the Doorbuster's gifts, the Shop's) it runs
  seconds behind the zone, and a moment without a packet (`collect_packets/1`) does not mean that it has
  caught up. A marker sent behind the zone's packets does.
  """
  def caught_up(zone, player, ms \\ 60_000) do
    {world_id, instance_id} = zone

    # The zone answers after what the test asked of it before, so those packets are ahead of the marker.
    state = Instance.via_tuple(world_id, instance_id) |> GenServer.whereis() |> :sys.get_state()
    marker = {:caught_up, make_ref()}
    send(state.player_info[player].connection, marker)
    await_marker(marker, System.monotonic_time(:millisecond) + ms)
  end

  defp await_marker(marker, deadline) do
    receive do
      {:connection_message, ^marker} ->
        :ok

      {:sent, opcode, _data, verdict} ->
        assert verdict == :ok, "#{opcode} rejected by the client: #{inspect(verdict)}"
        await_marker(marker, deadline)
    after
      max(deadline - System.monotonic_time(:millisecond), 0) ->
        flunk("the test's connection is still behind the zone")
    end
  end

  @doc "Plays station `id` to a win in `zone`."
  def win(zone, id, player, others \\ []) do
    check!()
    registry()[id].win.(zone, player, others)
  end

  @doc """
  Plays station `id` to a win after its clock ran out (the caller has failed the clock): only a station
  whose clock costs only the bonus has this variant (`:win_late` of its entry).
  """
  def win_late(zone, id, player, others \\ []) do
    check!()
    registry()[id].win_late.(zone, player, others)
  end

  @doc "Plays the stations the run drew, the first `count` of them (all by default), in the drawn order."
  def play_drawn(zone, player, others \\ [], count \\ :all) do
    ids = drawn_in_zone(zone)

    assert length(ids) == stations_in_run(definition()),
           "the run drew #{inspect(ids)}, not #{stations_in_run(definition())} stations"

    assert ids -- finished(definition()) == [], "the run drew a station that is not finished"
    assert ids == Enum.uniq(ids), "the run drew a station twice: #{inspect(ids)}"

    ids = if count == :all, do: ids, else: Enum.take(ids, count)
    for id <- ids, do: win(zone, id, player, others)
    ids
  end

  # -- playing in an event (no zone) ------------------------------------------------------

  @doc """
  Loses the timed station `id` in an event that has played the steps before it: `{event, out}` in,
  `{event, out}` out. The steps of the stations drawn before it are the caller's.
  """
  def lose({_e, _out} = acc, id) do
    check!()
    registry()[id].lose.(acc)
  end

  # -- the registry -----------------------------------------------------------------------

  @doc "The registry: station id => what plays it."
  def registry do
    %{
      # The Bargain Basement: the gather in front of the store, then forty plushies, each taken by
      # running through it (they float and do not flee). Its clock (4608) costs only its bonus, so the
      # station has no time goal and no loss.
      4609 => %{
        name: "Bargain Basement",
        scripts: [{:map, [@mall], BezgelorWorld.Scripts.Winterfest.BargainBasement, nil}],
        win: &win_bargain/3
      },
      # The Ferris Wheel Heights: the gather at its marker opens the station's objectives; the
      # capture step is named to the zone (the captures are played in the station's own test).
      4567 => %{
        name: "Ferris Wheel Heights",
        scripts: [
          {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisWheel, nil},
          {:map, [@mall], BezgelorWorld.Scripts.Winterfest.FerrisSlanks, nil}
        ],
        win: &win_ferris/3
      },
      # AutoMania: the gather inside the store (WorldLocation2 48958), then one player's pass over the
      # six mount displays (the step counts six). The 210 s gate (4527) costs only its bonus, so the
      # station has no time goal and no loss.
      4526 => %{
        name: "AutoMania",
        scripts: [{:public_event, [@event], BezgelorWorld.Scripts.Winterfest.AutoMania, nil}],
        win: &win_automania/3
      },
      # The Shop Till You Drop: the gather at the store's marker opens the station. The player carries
      # gifts off the shop floor to the drop-off chest in rounds, and eighty units banked is the win. Its
      # 250 s goal is a bonus: when it runs out the station goes on, so the lose plays a clock out with
      # the count unmet and then the station to its eighty.
      4603 => %{
        name: "Shop Till You Drop",
        scripts: [
          {:public_event, [@event], BezgelorWorld.Scripts.Winterfest.ShopTillYouDrop, nil}
        ],
        win: &win_shop/3,
        lose: &lose_shop/1
      },
      # The Doorbuster: the gather at the stores, then each store's door broken, fifteen of its presents
      # broken and their gifts taken. Its clock (4559) costs only its bonus, so the station has no time goal
      # and no loss.
      4537 => %{
        name: "Doorbuster",
        scripts: [{:map, [@mall], BezgelorWorld.Scripts.Winterfest.Doorbuster, nil}],
        win: &win_doorbuster/3,
        win_late: &win_doorbuster_late/3
      },
      # The Chain Store: the gather in its volume opens the store; the fourteen trinkets are used where
      # they stand, while the chains sweep the room. It has a five-minute goal, so it can be lost by time.
      4615 => %{
        name: "Chain Store",
        scripts: [{:map, [@mall], BezgelorWorld.Scripts.Winterfest.ChainStore, nil}],
        win: &win_chain/3,
        lose: &lose_chain/1
      }
    }
  end

  @automania_gather 4526
  @automania_marker 48_958
  @automania_displays 4568
  @automania_chua 5102
  @automania_display_ids [68_507, 68_508, 68_509, 68_510, 68_511, 68_513]

  defp win_automania(zone, player, others) do
    await_status(zone, @automania_gather, :active)
    gather(zone, [player | others], wl(@automania_marker))
    await_status(zone, @automania_gather, :succeeded)
    await_status(zone, @automania_displays, :active)

    # The store's bots are level 50: the players are given health the fight cannot take.
    for p <- [player | others],
        do: Instance.update_entity(zone, p, &%{&1 | health: 5_000_000, max_health: 5_000_000})

    units =
      for id <- @automania_display_ids,
          c <- creatures_of(zone, id, wl(@automania_marker), 60.0),
          do: c.entity.guid

    assert length(units) == 6, "the store holds #{length(units)} of the six displays"

    for {unit, n} <- Enum.with_index(units, 1) do
      Instance.activate_unit(zone, player, unit, :cast, 1)

      assert eventually(fn -> count(zone, @automania_displays) == n end, 5_000) ||
               flunk("display #{n} did not count: #{inspect(running(zone))}")
    end

    await_status(zone, @automania_displays, :succeeded, 15_000)
    await_status(zone, @automania_chua, :succeeded)
    :ok
  end

  defp count(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:count]
    end
  end

  @bargain_gather 4609
  @bargain_marker 49_199
  @plushies 4485
  @plushie 68_341
  @four_minutes 4608

  @chain_gather 4615
  @chain_marker 49_273
  @chain_station 4479
  @chain_timer 4539
  @trinket 68_214

  @ferris_gather 4567
  @ferris_marker 49_035
  @ferris_captures 4566

  @shop_gather 4603
  @shop_count 4601
  @shop_timer 4602
  @shop_marker {530.16, -908.09, 273.74}
  @shop_light 68_832
  @shop_chest 68_855
  @shop_target 80
  @shop_round 12

  @doorbuster_gather 4537
  @doorbuster_marker 48_965
  @doorbuster_clock 4559
  @first_store 4502
  # Each store's step, its door and its presents, in the order they open.
  @doorbuster_stores [
    {4502, 68_250, 68_190},
    {4503, 68_329, 68_373},
    {4504, 68_331, 68_374},
    {4505, 68_333, 68_375}
  ]

  defp win_bargain(zone, player, others) do
    await_status(zone, @bargain_gather, :active)
    gather(zone, [player | others], wl(@bargain_marker))
    await_status(zone, @bargain_gather, :succeeded)
    await_status(zone, @plushies, :active)

    plushies = alive(zone, @plushie)
    assert length(plushies) >= 40, "only #{length(plushies)} Golden Plushies stand in the store"

    for unit <- Enum.take(plushies, 40) do
      # From far away: a step over 20 m counts only where it ends, so no other plushie is taken on the way.
      move(zone, player, @far_from_the_store)
      move(zone, player, unit.entity.position)
    end

    await_status(zone, @plushies, :succeeded, 15_000)

    assert status(zone, @four_minutes) == :succeeded,
           "the four minutes were not met: #{inspect(running(zone))}"

    :ok
  end

  defp win_ferris(zone, player, others) do
    await_status(zone, @ferris_gather, :active)
    gather(zone, [player | others], wl(@ferris_marker))
    await_status(zone, @ferris_gather, :succeeded)
    await_status(zone, @ferris_captures, :active)

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_captures}])
    await_status(zone, @ferris_captures, :succeeded)
    :ok
  end

  # The group stands at the store's marker, the gather succeeds, and the player banks eighty gifts in
  # rounds of twelve. A gift comes back after its regrowth, so the regrowth is shortened for the
  # station's turn (a designed 10 s is a tenth of a second here) and the factor is put back after it.
  defp win_shop(zone, player, others) do
    await_status(zone, @shop_gather, :active)
    gather(zone, [player | others], @shop_marker)
    await_status(zone, @shop_gather, :succeeded)
    await_status(zone, @shop_count, :active)

    with_regrowth(100, fn -> bank_shop(zone, player) end)

    await_status(zone, @shop_count, :succeeded, 15_000)
    await_status(zone, @shop_timer, :succeeded)
    :ok
  end

  defp bank_shop(zone, player) do
    banked = objective_count(zone, @shop_count)

    if banked < @shop_target do
      gifts =
        eventually(fn -> alive(zone, @shop_light) != [] end, 5_000) &&
          Enum.take(alive(zone, @shop_light), min(@shop_round, @shop_target - banked))

      gifts || flunk("no light gift came back to the shop floor: #{inspect(running(zone))}")

      for gift <- gifts, do: take_gift(zone, player, gift)

      chest = hd(creatures_of(zone, @shop_chest, {0.0, 0.0, 0.0}, 100_000.0))
      move(zone, player, chest.entity.position)
      Instance.activate_unit(zone, player, chest.entity.guid, :plain)

      await_count(zone, @shop_count, banked + length(gifts))
      bank_shop(zone, player)
    end
  end

  # Walks to a gift and uses it; the gift is gone from the floor once it is picked up.
  defp take_gift(zone, player, gift) do
    move(zone, player, gift.entity.position)
    Instance.activate_unit(zone, player, gift.entity.guid, :plain)

    gone = fn ->
      not Enum.any?(alive(zone, @shop_light), &(&1.entity.guid == gift.entity.guid))
    end

    eventually(gone, 5_000) ||
      flunk("gift #{gift.entity.guid} stayed on the shop floor after its pickup")
  end

  defp with_regrowth(factor, fun) do
    previous = TimeScale.factor()
    TimeScale.put_factor!(factor)

    try do
      fun.()
    after
      TimeScale.put_factor!(previous)
    end
  end

  # The Shop as retail plays a clock out: the gather is done, the 250 s bonus runs out with the count
  # still unmet (the bonus is lost, and nothing else), and the station goes on to its eighty, which the
  # run needs. The count is brought up by hand here (the shoppers' own banking is the zone test's).
  defp lose_shop({e, out}) do
    {e, out} = step({e, out}, @shop_gather)
    {e, o} = PublicEvent.fail(e, @shop_timer, 15)
    count = e.objectives[@shop_count].count

    assert count < @shop_target,
           "the Shop's clock ran out with its count met (#{count} of #{@shop_target}): " <>
             "a loss is a clock out before the eighty"

    {e, o2} = PublicEvent.advance(e, @shop_count, @shop_target - count, 15)

    {e, o3} =
      if e.objectives[@shop_count].status == :active,
        do: PublicEvent.succeed(e, @shop_count, 15),
        else: {e, []}

    {e, out ++ o ++ o2 ++ o3}
  end

  defp win_doorbuster(zone, player, others), do: play_doorbuster(zone, player, others, false)

  # The same station with its clock (4559) failed first: it costs only the bonus, so the station is
  # still won. Only this variant lets the clock stand failed at the end.
  defp win_doorbuster_late(zone, player, others), do: play_doorbuster(zone, player, others, true)

  defp play_doorbuster(zone, player, others, late?) do
    await_status(zone, @doorbuster_gather, :active)
    gather(zone, [player | others], wl(@doorbuster_marker))
    await_status(zone, @doorbuster_gather, :succeeded)

    for {step, door, present} <- @doorbuster_stores do
      await_status(zone, step, :active)

      # The clock opens eight seconds after the first store does, while a store is open (the script's own
      # timer, `Scripts.Winterfest.Doorbuster`): a player meets it there, so the run waits for it too. The late
      # variant has its clock failed already, so it does not wait.
      if step == @first_store and not late?,
        do: await_status(zone, @doorbuster_clock, :active, 15_000)

      for unit <- alive(zone, door), do: break(zone, player, unit)

      presents = alive(zone, present)
      assert length(presents) >= 15, "only #{length(presents)} presents stand in store #{step}"

      for unit <- Enum.take(presents, 15) do
        break(zone, player, unit)
        Instance.loot(zone, player, :vacuum)
      end

      await_status(zone, step, :succeeded)
    end

    if late?,
      do:
        assert(status(zone, @doorbuster_clock) == :failed, "the late clock did not stay failed"),
      else: refute(status(zone, @doorbuster_clock) == :failed)

    :ok
  end

  defp win_chain(zone, player, others) do
    await_status(zone, @chain_gather, :active)
    gather(zone, [player | others], wl(@chain_marker))
    await_status(zone, @chain_gather, :succeeded)
    await_status(zone, @chain_station, :active)

    trinkets = zone |> alive(@trinket) |> Enum.take(14)
    assert length(trinkets) == 14, "only #{length(trinkets)} trinkets stand in the store"

    for {unit, n} <- Enum.with_index(trinkets, 1), do: use_trinket(zone, player, unit, n, 3)

    await_status(zone, @chain_station, :succeeded, 15_000)
    :ok
  end

  # A catch can interrupt a collect under way: the member goes back to the trinket and collects it again.
  defp use_trinket(zone, _player, _unit, n, 0),
    do: flunk("trinket #{n} did not count: #{inspect(running(zone))}")

  defp use_trinket(zone, player, unit, n, tries) do
    move(zone, player, unit.entity.position)
    Instance.activate_unit(zone, player, unit.entity.guid, :cast)

    if eventually(fn -> count(zone, @chain_station) == n end, 4_000),
      do: :ok,
      else: use_trinket(zone, player, unit, n, tries - 1)
  end

  # The Chain Store run out of time as the game plays it: the gather is done, the five minutes fail, and
  # the station's script then succeeds the count (4479) so the run can go on, not won.
  defp lose_chain({e, out}) do
    {e, out} = step({e, out}, @chain_gather)
    {e, o} = PublicEvent.fail(e, @chain_timer, 15)
    step({e, out ++ o}, @chain_station)
  end

  # -- small helpers (the tests' own, in one place) ----------------------------------------

  defp step({e, out}, id) do
    {e, o} = PublicEvent.succeed(e, id, 10)
    {e, out ++ o}
  end

  # A player goes to a unit and breaks it.
  defp break(zone, player, unit) do
    move(zone, player, unit.entity.position)
    Instance.damage_creature(zone, unit.entity.guid, player, 100_000_000)
  end

  defp gather(zone, players, position), do: for(p <- players, do: move(zone, p, position))

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp objective_count(zone, id) do
    case running(zone) do
      nil -> 0
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:count] || 0
    end
  end

  defp await_count(zone, id, n, ms \\ 8_000) do
    eventually(fn -> objective_count(zone, id) == n end, ms) ||
      flunk(
        "objective #{id} counts #{objective_count(zone, id)}, not #{n}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end
end
