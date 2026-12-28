defmodule BezgelorWorld.LiveEvents.MallRunStationDownTest do
  @moduledoc """
  A SuperMall run with one of its five stations out. A station that is taken off `run.finished` is not
  drawn: the run plays the other four, and then starts and ends like any other. Its Main Event opens, its
  pay arrives, its medal is measured against what the four stations offer, and the shoppers leave through
  the Mall Exit Portal. A station whose clock ran out, and one a game master moves on by hand
  (`/c event advance 679 <objective> 100`), leave the run going too.
  """
  use BezgelorWorld.ScriptCase, async: false

  # The mall's stations run inside the SuperMall's public event, which is off in 1.2.7 unless a test opens it;
  # the Bargain Basement (4609) and AutoMania (4526) are not in the run unless a test plays them as finished.
  setup do
    BezgelorWorld.SuperMallOpen.open()
    original = BezgelorWorld.OpenStation.open([4609, 4526])
    on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
    :ok
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorData.PublicEvents, as: Data
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.PublicEvent.{Commands, Run}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 300_000

  @mall 3094
  @event 679
  @cold_cash 9

  @entry 47_085
  @greeter 4388
  @greeter_marker 49_197
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @exit_portal 68_926

  @ferris 4567
  @ferris_captures 4566
  @shop 4603
  @shop_count 4601
  @shop_clock 4602
  @shop_ms 250_000

  # The Main Event's stages: the objective, its units and how many of them there are.
  @stages [{5060, [72_396], 4}, {5061, [68_469, 68_472], 2}, {5062, [68_468], 1}]

  # -- the run in a zone --------------------------------------------------------------------

  defp zone(definition) do
    start_zone(
      world_id: @mall,
      instance_id: 4_304,
      public_events: [definition],
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

  # The definition with station `id` taken off the list of finished ones.
  defp without(id) do
    definition = Stations.definition()
    finished = Stations.finished(definition)
    assert id in finished
    Stations.with_finished(definition, finished -- [id])
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp shopper(zone) do
    id = 977_100_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 50])}
  end

  defp running(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:running)
    |> Enum.find(&(&1.id == @event))
  end

  # The medal each character got from the run that ended last.
  defp medals(zone) do
    zone
    |> activity(:public_events)
    |> Map.get(:finished)
    |> Enum.find(&(&1.id == @event))
    |> Map.fetch!(:medals)
  end

  defp status(zone, id) do
    case running(zone) do
      nil -> nil
      e -> (Enum.find(e.objective_states, &(&1.id == id)) || %{})[:status]
    end
  end

  defp required(zone, id),
    do: Enum.find(running(zone).objective_states, &(&1.id == id)).required

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}; the run plays " <>
          "#{inspect(running(zone) && running(zone).run.sequence)}"
      )
  end

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp gather(zone, players, marker), do: for(p <- players, do: move(zone, p, wl(marker)))

  defp greet(zone, players) do
    await_status(zone, @greeter, :active)
    gather(zone, players, @greeter_marker)
    await_status(zone, @greeter, :succeeded)
  end

  defp play_main_event(zone, [player | _] = players) do
    await_status(zone, @showroom_gather, :active)
    gather(zone, players, @showroom)
    await_status(zone, @main, :active)

    for {stage, creatures, count} <- @stages do
      units = fn -> Enum.flat_map(creatures, &alive(zone, &1)) end

      eventually(fn -> length(units.()) == count end, 8_000) ||
        flunk("stage #{stage}: #{length(units.())} of its #{count} units stand")

      for unit <- units.(), do: damage(zone, unit.entity.guid, player, 100_000_000)
      if stage != 5062, do: await_status(zone, stage, :succeeded)
    end

    eventually(fn -> running(zone) == nil end, 8_000) ||
      flunk("the Main Event did not end the run: #{inspect(running(zone))}")
  end

  # Named to the zone: every step of a station, as it opens.
  defp succeed_station(zone, steps) do
    for step <- steps, objective <- step do
      await_status(zone, objective, :active)

      assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, objective}])
      await_status(zone, objective, :succeeded)
    end
  end

  # The steps of each station the zone's run drew, in its order.
  defp drawn_stations(zone, definition) do
    for id <- Stations.drawn_in_zone(zone),
        station = Enum.find(Run.stations(definition), &(Run.station_id(definition, &1) == id)),
        do: {id, station}
  end

  # What a member of the medal `tier` (1 bronze, 2 silver, 3 gold) is paid by the definition.
  defp pay_of(definition, tier),
    do: Stations.pay(definition, Enum.at([:bronze, :silver, :gold], tier - 1))

  defp paid(id, amount) do
    eventually(fn -> cold_cash(id) == amount end, 5_000) ||
      flunk("shopper #{id} was paid #{cold_cash(id)} ColdCash, not #{amount}")
  end

  # Out through the Mall Exit Portal: the unit is used, and the connection is asked to go through it.
  defp leave_by_portal(zone, player) do
    [portal] = creatures_of(zone, @exit_portal, {0.0, 0.0, 0.0}, 100_000.0)
    move(zone, player, portal.entity.position)
    Stations.caught_up(zone, player)
    Instance.activate_unit(zone, player, portal.entity.guid, :cast, 7)
    assert through?(zone, player, portal.entity.guid, 10), "the portal let nobody out"
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
  end

  # Answers the casts the shopper is shown (the mall's own units cast as well) until the portal's is done.
  defp through?(_zone, _player, _portal, 0), do: false

  defp through?(zone, player, portal, left) do
    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, player, cast_id, 3)
        Instance.client_side_interaction(zone, player, cast_id, 1)
        through?(zone, player, portal, left - 1)

      {:connection_message, {:use_portal, ^portal}} ->
        true
    after
      3_000 -> false
    end
  end

  # A time limit is over: its start is set back by that much.
  defp run_out({world_id, instance_id}, clock, ms) do
    path = [
      Access.key!(:public_events),
      Access.key!(:events),
      @event,
      Access.key!(:objectives),
      clock
    ]

    Instance.via_tuple(world_id, instance_id)
    |> GenServer.whereis()
    |> :sys.replace_state(fn state ->
      update_in(state, path, &%{&1 | activated_at: &1.activated_at - ms})
    end)
  end

  # -- the run without a zone ---------------------------------------------------------------

  @member %{guid: 1, character_id: 1, name: "Shopper", class: 1, path: 0, level: 50}

  defp start(definition) do
    {e, _} = PublicEvent.new(Data.template(@event), Run.draw(definition, 1), 0)
    {e, _} = PublicEvent.join(e, @member, 1)
    e
  end

  defp succeed(e, id), do: e |> PublicEvent.succeed(id, 10) |> elem(0)

  # Every step of the run in order, and `beside` (what opens beside each step) when `all?`.
  defp played(definition, all?) do
    e = start(definition)

    e.definition.sequence
    |> List.flatten()
    |> Enum.reduce(e, fn step, e ->
      beside =
        Map.get(definition.offers, step, []) ++ Map.get(definition.alongside, step, [])

      beside =
        if all?,
          do: for(id <- beside, id not in [@main | Enum.map(@stages, &elem(&1, 0))], do: id),
          else: []

      beside
      |> Enum.reduce(e, fn id, e ->
        e |> PublicEvent.activate(id, 10) |> elem(0) |> succeed(id)
      end)
      |> succeed(step)
    end)
  end

  test "whichever station is out, the run plays the other four and its medal is measured against them" do
    five = played(Stations.definition(), true)
    assert five.status == :success
    assert length(five.definition.run.stations) == 5

    for out <- Stations.finished(Stations.definition()) do
      definition = without(out)
      full = played(definition, true)
      name = Stations.registry()[out].name

      assert full.status == :success, "without the #{name} the run ends #{full.status}"
      assert length(full.definition.run.stations) == 4
      refute out in List.flatten(full.definition.sequence)

      assert Enum.sort(BezgelorWorld.MallRunStations.won_stations(full)) ==
               Enum.sort(Stations.finished(definition))

      # The thresholds are the definition's shares of what the four offer on top of the Main Event.
      main = full.objectives[@main].def.medal_points
      offered = PublicEvent.medal_points(full) - main

      assert full.thresholds ==
               for(share <- definition.threshold_shares, do: main + ceil(offered * share / 100)),
             "without the #{name}: #{inspect(full.thresholds)} for #{offered} points offered"

      assert PublicEvent.medal_tier(full, 0) == 3, "without the #{name} gold is out of reach"

      # No higher than a run of five asks.
      assert Enum.zip(full.thresholds, five.thresholds) |> Enum.all?(fn {a, b} -> a <= b end)

      # Playing the four stations through, with nothing beside them, is a medal.
      plain = played(definition, false)
      assert plain.status == :success
      assert PublicEvent.medal_tier(plain, 0) >= 1, "without the #{name} a full run has no medal"
    end
  end

  # -- in the zone --------------------------------------------------------------------------

  test "four stations are played from the greeter to the exit: the Main Event starts, pays, and the shoppers leave" do
    definition = without(@ferris)
    zone = zone(definition)
    {id, player} = shopper(zone)
    {id_b, friend} = shopper(zone)

    greet(zone, [player, friend])

    ids = Stations.drawn_in_zone(zone)
    assert Enum.sort(ids) == Enum.sort(Stations.finished(definition))
    assert length(ids) == 4

    for station <- ids do
      assert status(zone, @showroom_gather) == :inactive
      Stations.win(zone, station, player, [friend])
    end

    play_main_event(zone, [player, friend])

    # The medal of the same four stations played through without a zone, with every goal beside them won
    # as the zone's wins above win them: the run has won all of its points, so it is gold.
    medal = definition |> played(true) |> PublicEvent.medal_tier(0)
    assert medal == 3, "the four stations won in full are #{medal}, not gold"
    assert medals(zone) == %{id => medal, id_b => medal}
    for who <- [id, id_b], do: paid(who, pay_of(definition, medal))

    for who <- [player, friend], do: leave_by_portal(zone, who)
    assert eventually(fn -> Instance.player_count(zone) == 0 end, 5_000)
    for who <- [id, id_b], do: paid(who, pay_of(definition, medal))
    assert script_errors(zone) == []
  end

  test "a run of five whose Shop ran out of time goes on to the Main Event and pays all five" do
    definition = Stations.definition()
    zone = zone(definition)
    {id, player} = shopper(zone)
    greet(zone, [player])

    stations = drawn_stations(zone, definition)
    assert length(stations) == 5

    for {station, [gather | rest]} <- stations do
      succeed_station(zone, [gather])

      if station == @shop do
        await_status(zone, @shop_clock, :active)
        run_out(zone, @shop_clock, @shop_ms)
        await_status(zone, @shop_clock, :failed)
        assert status(zone, @shop_count) == :active, "the clock closed the Shop"
      end

      succeed_station(zone, rest)
    end

    play_main_event(zone, [player])
    assert %{^id => medal} = medals(zone)
    paid(id, pay_of(definition, medal))
    assert medal >= 1, "a run with one station out of time has no medal"

    leave_by_portal(zone, player)
    assert script_errors(zone) == []
  end

  test "a game master's advance moves a station that cannot be finished on, and the run ends and pays" do
    definition = Stations.definition()
    zone = zone(definition)
    {id, player} = shopper(zone)
    greet(zone, [player])

    for {station, steps} <- drawn_stations(zone, definition) do
      if station == @ferris do
        await_status(zone, @ferris, :active)

        for objective <- [@ferris, @ferris_captures] do
          # (a gather asks for as many shoppers as the run has, which the zone counts once a second)
          assert eventually(fn -> required(zone, objective) > 0 end, 5_000)
          said = Commands.event(["advance", "#{@event}", "#{objective}", "100"], zone, player)
          assert said =~ "Advanced", said
          await_status(zone, objective, :succeeded)
        end
      else
        succeed_station(zone, steps)
      end
    end

    play_main_event(zone, [player])
    %{^id => medal} = medals(zone)
    paid(id, pay_of(definition, medal))
    leave_by_portal(zone, player)
    assert script_errors(zone) == []
  end
end
