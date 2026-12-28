defmodule BezgelorWorld.LiveEvents.MallRunSafetyTest do
  @moduledoc """
  Run safety: a run of the stations and the Main Event in a real SuperMall zone starts, ends, pays and
  lets the players out, also after a death, a quit, a late join, a lost Main Event and in a group; and the
  Mall Exit Portal is a way out at any time, with no command, after which a new run starts.

  What the other mall tests prove is not repeated here (`mall_run_zone_test`: one player alone, a second
  run, a group of three, a late arrival and a leaver; `mall_run_flow_test`: the portal at the greeter and
  one death at the greeter; `mall_run_paid_db_test`: restarts). Each test here plays a real zone: every
  station is won as `BezgelorWorld.MallRunStations` wins it, the Main Event's units are killed.

  A station that is "open" in a test is its first step open and not finished: the greeting done, its
  gather not made. The run pays the ColdCash of its medal (`run.reward`, by medal) to each member present
  when it completes; the test reads the medal from the zone (`Stations.medal_pay/1`).
  """
  use BezgelorWorld.ScriptCase, async: false

  setup do
    BezgelorWorld.SuperMallOpen.open()
  end

  import BezgelorWorld.ShiphandHelpers, only: [move: 3]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.MallRunStations, as: Stations
  alias BezgelorWorld.PublicEvent
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @mall 3094
  @event 679
  @cold_cash 9

  @greeter 4388
  @greeter_marker 49_197
  @entry 47_085
  @showroom 49_113
  @showroom_gather 4578
  @main 4577
  @turret 72_396
  @bots [68_469, 68_472]
  @probe 68_468
  @exit_portal 68_926
  # The portal's Yes/No cast, "Exit Mall".
  @exit_spell 78_057

  # The Doorbuster's clock: a goal whose clock costs only the bonus.
  @doorbuster 4537
  @doorbuster_clock 4559

  defp zone do
    start_zone(
      world_id: @mall,
      instance_id: 4_303,
      scripts: Stations.zone_scripts(),
      instance: %{kind: :expedition, difficulty: 0, defeated: []}
    )
  end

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

  defp objective(zone, id) do
    case running(zone) do
      nil -> nil
      e -> Enum.find(e.objective_states, &(&1.id == id))
    end
  end

  defp status(zone, id), do: (objective(zone, id) || %{})[:status]

  defp cold_cash(id), do: get_in(MemoryStore.dump(id), [:currency, @cold_cash]) || 0

  defp await_status(zone, id, status, ms \\ 8_000) do
    eventually(fn -> status(zone, id) == status end, ms) ||
      flunk(
        "objective #{id} is #{inspect(status(zone, id))}, not #{status}: #{inspect(running(zone))}"
      )
  end

  defp alive(zone, creature) do
    zone
    |> creatures_of(creature, {0.0, 0.0, 0.0}, 100_000.0)
    |> Enum.filter(&(&1.ai.state != :dead and (&1.entity.health || 0) > 0))
  end

  defp kill(zone, player, unit), do: damage(zone, unit.entity.guid, player, 100_000_000)

  defp gather(zone, players, position), do: for(p <- players, do: move(zone, p, position))

  defp clear_stage(zone, player, creatures, stage, count) do
    units =
      eventually(
        fn ->
          found = Enum.flat_map(creatures, &alive(zone, &1))
          length(found) >= count and found
        end,
        8_000
      ) || flunk("stage #{stage}: #{count} of #{inspect(creatures)} never stood")

    for unit <- units, do: kill(zone, player, unit)
    if stage != 5062, do: await_status(zone, stage, :succeeded)
  end

  defp another_player(zone, n) do
    id = 975_900_000 + n * 1_000_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {id, enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])}
  end

  # The player arrives and the greeting is done: the first station's step is the open one.
  defp arrive(zone, id, others \\ []) do
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])
    await_status(zone, @greeter, :active)
    gather(zone, [player | others], wl(@greeter_marker))
    await_status(zone, @greeter, :succeeded)
    player
  end

  defp drawn(zone), do: Stations.drawn_in_zone(zone)

  # The Ferris Wheel's two bonus goals (4488 nests, 4489 Mall Slank) are opened by its script when the gather
  # succeeds (scripts/winterfest/ferris_wheel.ex), and count toward the medal when they succeed.
  @ferris 4567
  @ferris_nests 4488
  @ferris_slank 4489

  test "the Ferris Wheel's nests and Mall Slank open at its gather and count when they succeed",
       %{id: id} do
    zone = zone()
    a = arrive(zone, id)
    before = Enum.take_while(drawn(zone), &(&1 != @ferris))
    for s <- before, do: Stations.win(zone, s, a, [])
    Stations.win(zone, @ferris, a, [])

    assert status(zone, @ferris_nests) == :active, "the nests did not open with the gather"
    assert status(zone, @ferris_slank) == :active, "the Mall Slank did not open with the gather"

    points = fn -> medal_points(zone) end
    before_points = points.()

    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_nests}])
    await_status(zone, @ferris_nests, :succeeded)
    assert :ok = trigger(zone, "Steps", :on_signal, [:succeed, {@event, @ferris_slank}])
    await_status(zone, @ferris_slank, :succeeded)

    assert points.() == before_points + 200,
           "the two goals scored #{points.() - before_points}, not 200"
  end

  defp medal_points(zone), do: Stations.run_medal(zone).points

  # The ColdCash of the run's medal, read from the zone once the run has ended (`Stations.medal_pay/1`).
  defp medal_amount(zone), do: elem(Stations.medal_pay(zone), 1)

  # The showroom's gather and the stage kills, as in the run test, up to the stage `until` (the run ends
  # when the probe dies, which `play_main_event/3` waits for).
  defp showroom(zone, players) do
    await_status(zone, @showroom_gather, :active)
    gather(zone, players, wl(@showroom))
    await_status(zone, @showroom_gather, :succeeded)
    await_status(zone, @main, :active)
  end

  defp stage_one(zone, player), do: clear_stage(zone, player, [@turret], 5060, 4)

  defp stages_two_three(zone, player) do
    clear_stage(zone, player, @bots, 5061, 2)
    clear_stage(zone, player, [@probe], 5062, 1)

    assert eventually(fn -> running(zone) == nil end, 8_000) ||
             flunk("the Main Event's last kill did not end the run: #{inspect(running(zone))}")
  end

  defp play_main_event(zone, player, others \\ []) do
    showroom(zone, [player | others])
    stage_one(zone, player)
    stages_two_three(zone, player)
  end

  defp leave_only(zone, player) do
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)
    assert running(zone) != nil, "the run ended with a player still in the mall"
  end

  defp leave(zone, player) do
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)

    assert eventually(fn -> running(zone) == nil end, 5_000) ||
             flunk("the run outlived its player: #{inspect(running(zone))}")
  end

  defp die_and_wake(zone, player) do
    assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
    _ = Instance.info(zone)
    assert {:ok, :revived} = Instance.death_admin(zone, player, :revive)
    _ = Instance.info(zone)
  end

  defp paid(id, amount, what) do
    assert eventually(fn -> cold_cash(id) == amount end, 5_000) ||
             flunk("#{what} was paid #{cold_cash(id)}, not #{amount}")
  end

  # The player uses the Mall Exit Portal as a player does (no command): the cast, the client's
  # answer, the connection told to go through it, and then the zone sees them leave.
  defp use_exit_portal(zone, player) do
    exit_unit =
      Enum.find(
        Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100_000.0, true),
        &(&1.entity.creature_id == @exit_portal)
      )

    assert exit_unit, "the zone holds no Mall Exit Portal"
    move(zone, player, exit_unit.entity.position)
    collect_packets(200)
    Instance.activate_unit(zone, player, exit_unit.entity.guid, :cast, 7)

    cast_id = portal_cast(30_000) || flunk("the Mall Exit Portal did not start its cast")

    Instance.client_side_interaction(zone, player, cast_id, 3)
    Instance.client_side_interaction(zone, player, cast_id, 1)

    assert_receive {:connection_message, {:use_portal, unit}},
                   30_000,
                   "the Mall Exit Portal did not send the player through"

    assert unit == exit_unit.entity.guid
    assert {:ok, _entity, _spell_state} = Instance.transfer_out(zone, player)
    _ = Instance.info(zone)
  end

  # The id of the portal's own cast (its Yes/No window), within `ms`. The recording connection hands a packet
  # to the test once the client's parser has read it, so after a station that sends many (the Shop's gift
  # rounds) its stream runs seconds behind the zone, and the spell starts ahead of the portal's can be the
  # station's: they are passed over.
  defp portal_cast(ms), do: portal_cast_until(System.monotonic_time(:millisecond) + ms)

  defp portal_cast_until(deadline) do
    left = max(deadline - System.monotonic_time(:millisecond), 0)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>> = data, _} ->
        if spell_of(data) == @exit_spell, do: cast_id, else: portal_cast_until(deadline)
    after
      left -> nil
    end
  end

  # ServerSpellStart: the cast's id (32 bits), then its Spell4 (18).
  defp spell_of(data) do
    {:ok, _cast, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell4, _} = PacketReader.read_bits(reader, 18)
    spell4
  end

  defp fresh_run?(zone, id) do
    player = enter(zone, connection(), id: id, position: wl(@entry), character: [level: 20])

    assert eventually(
             fn -> match?(%{status: :active, count: 0}, objective(zone, @greeter)) end,
             5_000
           ) || flunk("the new run did not start: #{inspect(running(zone))}")

    assert length(drawn(zone)) == Stations.stations_in_run(Stations.definition())
    player
  end

  setup do
    Stations.check!()
    id = 975_900_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  # ------------------------------------------------------------------------------------------
  describe "a death" do
    test "in a station: after the wake the run goes on to its end and pays in full", %{id: id} do
      zone = zone()
      player = arrive(zone, id)
      first = hd(drawn(zone))
      await_status(zone, first, :active)

      die_and_wake(zone, player)
      assert running(zone) != nil
      await_status(zone, first, :active)

      Stations.play_drawn(zone, player)
      play_main_event(zone, player)
      paid(id, medal_amount(zone), "the player who died in a station")
      assert script_errors(zone) == []
    end

    test "in the Main Event: after the wake the player goes on and the run ends and pays", %{
      id: id
    } do
      zone = zone()
      player = arrive(zone, id)
      Stations.play_drawn(zone, player)
      showroom(zone, [player])
      stage_one(zone, player)

      die_and_wake(zone, player)
      assert status(zone, @main) == :active

      stages_two_three(zone, player)
      paid(id, medal_amount(zone), "the player who died in the Main Event")
      assert script_errors(zone) == []
    end

    test "in the Main Event: the only player dies and leaves, the run ends and a new one starts",
         %{id: id} do
      zone = zone()
      player = arrive(zone, id)
      Stations.play_drawn(zone, player)
      showroom(zone, [player])

      assert {:ok, :killed} = Instance.death_admin(zone, player, :kill)
      _ = Instance.info(zone)
      leave(zone, player)

      assert cold_cash(id) == 0, "a run that was left unfinished paid"
      fresh_run?(zone, id)
      assert script_errors(zone) == []
    end

    test "one of two dies in a station and leaves: the other carries on to the end and is paid",
         %{id: id} do
      zone = zone()
      {id_b, b} = another_player(zone, 1)
      a = arrive(zone, id, [b])

      assert {:ok, :killed} = Instance.death_admin(zone, b, :kill)
      _ = Instance.info(zone)
      leave_only(zone, b)

      Stations.play_drawn(zone, a)
      play_main_event(zone, a)
      paid(id, medal_amount(zone), "the one who stayed")
      assert cold_cash(id_b) == 0, "the one who died and left was paid"
      assert script_errors(zone) == []
    end
  end

  # ------------------------------------------------------------------------------------------
  describe "a quit" do
    test "in the middle of a station: the others carry on and are paid, the one who left is not",
         %{id: id} do
      zone = zone()
      {id_b, b} = another_player(zone, 1)
      a = arrive(zone, id, [b])
      [first | _] = drawn(zone)
      Stations.win(zone, first, a, [b])

      second = Enum.at(drawn(zone), 1)
      await_status(zone, second, :active)
      leave_only(zone, b)

      for s <- tl(drawn(zone)), do: Stations.win(zone, s, a, [])
      play_main_event(zone, a)
      paid(id, medal_amount(zone), "the one who stayed")
      assert cold_cash(id_b) == 0, "a player who quit in a station was paid"
      assert script_errors(zone) == []
    end

    test "in the Main Event: the others carry on and are paid, the one who left is not", %{id: id} do
      zone = zone()
      {id_b, b} = another_player(zone, 1)
      a = arrive(zone, id, [b])
      Stations.play_drawn(zone, a, [b])
      showroom(zone, [a, b])
      stage_one(zone, a)

      leave_only(zone, b)
      stages_two_three(zone, a)

      paid(id, medal_amount(zone), "the one who stayed")
      assert cold_cash(id_b) == 0, "a player who quit in the Main Event was paid"
      assert script_errors(zone) == []
    end
  end

  # ------------------------------------------------------------------------------------------
  describe "a late join" do
    test "during the last station: paid the run's medal, as the one who was there from the start",
         %{id: id} do
      zone = zone()
      a = arrive(zone, id)
      ids = drawn(zone)
      Stations.play_drawn(zone, a, [], length(ids) - 1)

      last = List.last(ids)
      await_status(zone, last, :active)
      {id_b, b} = another_player(zone, 1)

      Stations.win(zone, last, a, [b])
      play_main_event(zone, a, [b])

      paid(id, medal_amount(zone), "the player who was there from the start")
      paid(id_b, medal_amount(zone), "the player who joined in the last station")
      assert script_errors(zone) == []
    end

    test "during the Main Event: paid the run's medal, as the one who was there from the start",
         %{id: id} do
      zone = zone()
      a = arrive(zone, id)
      Stations.play_drawn(zone, a)
      showroom(zone, [a])
      stage_one(zone, a)

      {id_b, b} = another_player(zone, 1)
      assert running(zone) != nil

      # The late player is a member of the run (the event's area takes them in on the event's tick: a
      # player who arrives seconds before the last kill is not one yet, which is a race of this test, not
      # of the run), at the showroom too.
      assert eventually(fn -> running(zone).members == 2 end, 8_000) ||
               flunk(
                 "the player who joined in the Main Event is not a member: #{running(zone).members} of 2"
               )

      move(zone, b, wl(@showroom))

      assert eventually(fn -> running(zone).members == 2 end, 3_000) ||
               flunk(
                 "the late player left the run at the showroom: #{running(zone).members} of 2"
               )

      stages_two_three(zone, a)

      paid(id, medal_amount(zone), "the player who was there from the start")
      paid(id_b, medal_amount(zone), "the player who joined in the Main Event")
      assert script_errors(zone) == []
    end
  end

  # ------------------------------------------------------------------------------------------
  describe "a goal lost" do
    # Retail pays everything at once when the last boss dies and nothing per station (the stations
    # recordings), so a run lost at the last boss pays nothing (`PublicEvent.run_completed/1` runs only
    # when the Main Event succeeds): a rule, named in designed-values.
    test "the Main Event lost: the run ends within its time, pays nobody, and lets the players out",
         %{id: id} do
      zone = zone()
      {id_b, b} = another_player(zone, 1)
      a = arrive(zone, id, [b])
      Stations.play_drawn(zone, a, [b])
      showroom(zone, [a, b])

      assert :ok = trigger(zone, "Steps", :on_signal, [:fail, {@event, @main}])

      assert eventually(fn -> running(zone) == nil end, 8_000) ||
               flunk("a lost Main Event left the run hanging: #{inspect(running(zone))}")

      Process.sleep(500)
      assert cold_cash(id) == 0 and cold_cash(id_b) == 0, "a run lost at the last boss paid"

      use_exit_portal(zone, a)
      fresh_run?(zone, id)
      assert script_errors(zone) == []
    end

    # AutoMania is not a finished station, so a run does not draw it and its gate is not played here (its gate
    # test is in `winterfest_automania_test.exs`, which opens the station itself). The Doorbuster is drawn.
    for {station, clock, name} <- [
          {@doorbuster, @doorbuster_clock, "the Doorbuster's clock"}
        ] do
      test "#{name} ran out with the count unfinished: the station goes on, is won, and the run reaches the Main Event",
           %{id: id} do
        station = unquote(station)
        clock = unquote(clock)

        # A run of two stations, whichever are open: the Ferris Wheel and the one whose clock runs out.
        original = BezgelorWorld.OpenStation.only([4567, station])
        on_exit(fn -> BezgelorWorld.OpenStation.restore(original) end)
        zone = zone()
        a = arrive(zone, id)

        # The stations before it are won, then its clock runs out as its first step opens.
        before = Enum.take_while(drawn(zone), &(&1 != station))
        for s <- before, do: Stations.win(zone, s, a, [])
        await_status(zone, station, :active)

        assert :ok = trigger(zone, "Steps", :on_signal, [:fail, {@event, clock}])
        await_status(zone, clock, :failed)

        # (the Doorbuster's win has a variant that lets its failed clock stand)
        if Map.has_key?(Stations.registry()[station], :win_late),
          do: Stations.win_late(zone, station, a, []),
          else: Stations.win(zone, station, a, [])

        after_it = Enum.drop_while(drawn(zone), &(&1 != station)) |> tl()
        for s <- after_it, do: Stations.win(zone, s, a, [])

        play_main_event(zone, a)
        {medal, amount} = Stations.medal_pay(zone)
        paid(id, amount, "a run with a late #{unquote(name)} (medal #{medal})")
        assert script_errors(zone) == []
      end
    end
  end

  # ------------------------------------------------------------------------------------------
  describe "the way out" do
    test "after a finished run the portal lets the player out with no command, and a new run starts",
         %{id: id} do
      zone = zone()
      a = arrive(zone, id)
      Stations.play_drawn(zone, a)
      play_main_event(zone, a)
      paid(id, medal_amount(zone), "the player")

      use_exit_portal(zone, a)
      assert running(zone) == nil
      fresh_run?(zone, id)
      assert script_errors(zone) == []
    end

    test "in the middle of a station, the count open: the portal lets the player out, a fresh run starts",
         %{id: id} do
      zone = zone()
      a = arrive(zone, id)
      first = hd(drawn(zone))
      await_status(zone, first, :active)

      use_exit_portal(zone, a)

      assert eventually(fn -> running(zone) == nil end, 5_000) ||
               flunk(
                 "the run outlived the player who left by the portal: #{inspect(running(zone))}"
               )

      assert cold_cash(id) == 0
      player = fresh_run?(zone, id)

      # And the fresh run plays: the greeting, then its first station.
      gather(zone, [player], wl(@greeter_marker))
      await_status(zone, @greeter, :succeeded)
      await_status(zone, hd(drawn(zone)), :active)
      assert script_errors(zone) == []
    end

    test "after a death in a station the portal still lets the player out", %{id: id} do
      zone = zone()
      a = arrive(zone, id)
      await_status(zone, hd(drawn(zone)), :active)
      assert {:ok, :killed} = Instance.death_admin(zone, a, :kill)
      assert {:ok, :revived} = Instance.death_admin(zone, a, :revive)

      use_exit_portal(zone, a)
      assert running(zone) == nil
      fresh_run?(zone, id)
      assert script_errors(zone) == []
    end
  end
end
