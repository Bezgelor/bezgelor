defmodule BezgelorWorld.Zone.TickPhasesTest do
  @moduledoc """
  A slow zone tick is logged with the time of each of its parts (`Zone.TickPhases`): on production zone
  51/1's tick p95 sits near 10 ms, then rises to 35 to 50 ms for 5 to 15 minutes with the same players and
  creatures, and the tick's span does not say which part grew. The zone itself is tested in
  `slow_tick_test.exs`; these tests drive `TickPhases.finish/11` with clock readings they choose.
  """
  # Not async: the threshold and the runtime settings are in the application and OS environment.
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import BezgelorWorld.TestHelpers, only: [flush_collections: 0]
  import ExUnit.CaptureLog
  require Logger

  alias BezgelorWorld.Zone.{SlowMessages, TickPhases}

  @runtime Path.expand("../../../../../config/runtime.exs", __DIR__)

  setup do
    for {key, var} <- [
          zone_slow_tick_ms: "ZONE_SLOW_TICK_MS",
          zone_slow_tick_log_every_ms: "ZONE_SLOW_TICK_LOG_EVERY_MS"
        ] do
      before = Application.get_env(:bezgelor_world, key, :unset)
      env = System.get_env(var)

      on_exit(fn ->
        if before == :unset,
          do: Application.delete_env(:bezgelor_world, key),
          else: Application.put_env(:bezgelor_world, key, before)

        if env, do: System.put_env(var, env), else: System.delete_env(var)
      end)

      System.delete_env(var)
    end

    :ok
  end

  # Sends the test the slow ticks of `from`: a handler runs in the process that ticked, and a zone another
  # test left running ticks too.
  defp attach(from \\ self()) do
    me = self()
    id = "tick-phases-test-#{System.unique_integer([:positive])}"

    :telemetry.attach(
      id,
      [:bezgelor, :zone, :slow_tick],
      fn _event, measurements, metadata, _ ->
        if self() == from, do: send(me, {:slow_tick, measurements, metadata})
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(id) end)
  end

  # A zone's state as the tick sees it: 3 players, 5 creatures, the threshold in ms (nil: off), at most
  # one line every 10 s, no line yet.
  defp zone(threshold_ms) do
    %{
      zone_id: 51,
      instance_id: 1,
      players: MapSet.new([1, 2, 3]),
      zone_creatures: %{creatures: Map.new(1..5, &{&1, %{}})},
      slow_tick_us: threshold_ms && threshold_ms * 1_000,
      slow_tick_log_us: 10_000_000,
      slow_tick_logged_us: nil,
      slow_ticks_unlogged: 0,
      slow_tick_unlogged_us: nil
    }
  end

  # A tick that started `total_us` ago, whose parts took `parts_us` (µs, in the order of
  # `TickPhases.phases/0`) after `lead_us` of other work.
  defp finish(state, total_us, parts_us, lead_us \\ 1_000) do
    started = TickPhases.now_us() - total_us
    [t0 | _] = stamps = Enum.scan([started + lead_us | parts_us], &(&1 + &2))
    [^t0, t1, t2, t3, t4, t5, t6, t7, t8] = stamps
    TickPhases.finish(state, started, t0, t1, t2, t3, t4, t5, t6, t7, t8)
  end

  # What this process logs while `fun` runs. A capture holds every process's lines, and the server's own
  # processes (Friends, say) log whenever they like.
  defp own_log(fun) do
    [metadata: [:pid], format: "\x1e$metadata$message"]
    |> capture_log(fun)
    |> String.split("\x1e", trim: true)
    |> Enum.filter(&String.starts_with?(&1, "pid=#{:erlang.pid_to_list(self())}"))
    |> Enum.join()
  end

  @slow_parts [31_000, 400, 2_100, 900, 1_200, 2_000, 0, 50]

  test "a slow tick is logged with each part's time and the zone's players and creatures" do
    attach()
    log = capture_log(fn -> finish(zone(40), 45_000, @slow_parts) end)

    assert log =~
             ~r/\[ZoneSlow\] zone 51\/1: tick took 45\.\d ms \(creature_tick 31\.0, units 0\.4, casts 2\.1, scripts 0\.9, auras 1\.2, players 2\.0, loot 0\.0, player_views 0\.0, other \d+\.\d; players 3, creatures 5\)/

    assert_receive {:slow_tick, m, %{zone_id: 51, instance_id: 1, players: 3, creatures: 5}}

    assert %{creature_tick_us: 31_000, units_us: 400, casts_us: 2_100, scripts_us: 900} = m
    assert %{auras_us: 1_200, players_us: 2_000, loot_us: 0, player_views_us: 50} = m
    assert m.duration_us >= 45_000
    # Not counting messages in this process: no message figures.
    refute Map.has_key?(m, :view_diff_us)
    # The zone's first slow line: no earlier slow ticks to count.
    refute log =~ "more slow tick"
  end

  test "the checks for no log line see this process's lines and no other's" do
    log =
      own_log(fn ->
        Task.await(Task.async(fn -> Logger.error("from another process") end))
        finish(zone(40), 45_000, @slow_parts)
      end)

    assert log =~ "[ZoneSlow] zone 51/1"
    refute log =~ "from another process"
  end

  test "a fast tick logs nothing and sends nothing" do
    attach()

    log =
      own_log(fn ->
        state = zone(40)
        assert finish(state, 8_000, [5_000, 100, 100, 100, 100, 100, 0, 0]) === state
      end)

    assert log == ""
    refute_received {:slow_tick, _, _}
  end

  test "a tick just under the threshold is fast, one at it is slow" do
    attach()
    # The tick's end is read inside finish/11, after this call: a tick that started 39 ms ago is
    # a few microseconds longer by then, still under 40.
    capture_log(fn -> finish(zone(40), 39_000, [10_000, 0, 0, 0, 0, 0, 0, 0]) end)
    refute_received {:slow_tick, _, _}

    capture_log(fn -> finish(zone(40), 40_000, [10_000, 0, 0, 0, 0, 0, 0, 0]) end)
    assert_received {:slow_tick, %{duration_us: us}, _}
    assert us >= 40_000
  end

  test "the threshold is the shortest slow tick" do
    assert TickPhases.slow?(zone(40), 40_000)
    refute TickPhases.slow?(zone(40), 39_999)
    assert TickPhases.slow?(zone(0), 0)
    refute TickPhases.slow?(zone(nil), 10_000_000)
    refute TickPhases.slow?(%{}, 10_000_000)
  end

  test "off when the threshold is nil" do
    attach()
    log = own_log(fn -> finish(zone(nil), 500_000, @slow_parts) end)
    assert log == ""
    refute_received {:slow_tick, _, _}
  end

  test "the parts add up to the total: exactly in the event, to the tenth of a ms in the line" do
    attach()

    for seed <- 1..40 do
      :rand.seed(:exsss, {seed, seed, seed})
      parts = for _ <- TickPhases.phases(), do: :rand.uniform(9_999) - 1
      lead = :rand.uniform(3_000)
      total = Enum.sum(parts) + lead + :rand.uniform(3_000)

      log = capture_log(fn -> finish(zone(0), total, parts, lead) end)
      assert_received {:slow_tick, m, _}

      named = for phase <- TickPhases.phases(), do: Map.fetch!(m, :"#{phase}_us")
      assert named == parts
      assert Enum.sum(named) + m.other_us == m.duration_us
      # The other work: the lead before the first part, the rest after the last one.
      assert m.other_us >= total - Enum.sum(parts)

      [_, printed_total, printed_parts] = Regex.run(~r/tick took (\d+\.\d) ms \(([^;]*);/, log)
      tenths = fn s -> s |> String.replace(".", "") |> String.to_integer() end

      sum =
        ~r/ (\d+\.\d)/
        |> Regex.scan(printed_parts)
        |> Enum.map(fn [_, t] -> tenths.(t) end)
        |> Enum.sum()

      assert sum == tenths.(printed_total), "seed #{seed}: #{log}"
      # Each printed part is its time cut to the tenth.
      assert printed_parts =~
               "creature_tick #{div(hd(parts), 1_000)}.#{rem(div(hd(parts), 100), 10)},"
    end
  end

  test "the threshold and the time between lines are read again from the application environment" do
    Application.put_env(:bezgelor_world, :zone_slow_tick_ms, 25)
    Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, 3_000)
    state = TickPhases.refresh(zone(40))
    assert state.slow_tick_us == 25_000
    assert state.slow_tick_log_us == 3_000_000
    assert TickPhases.refresh(state) === state

    Application.put_env(:bezgelor_world, :zone_slow_tick_ms, nil)
    assert TickPhases.refresh(state).slow_tick_us == nil

    Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, 0)
    assert TickPhases.refresh(state).slow_tick_log_us == 0
    # nil: no limit, as 0.
    Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, nil)
    assert TickPhases.refresh(state).slow_tick_log_us == 0

    Application.delete_env(:bezgelor_world, :zone_slow_tick_ms)
    Application.delete_env(:bezgelor_world, :zone_slow_tick_log_every_ms)
    assert %{slow_tick_us: 40_000, slow_tick_log_us: 10_000_000} = TickPhases.refresh(state)
  end

  describe "at most one line per zone every :zone_slow_tick_log_every_ms" do
    defp lines(log), do: length(Regex.scan(~r/tick took/, log))

    test "a second slow tick within the time gets no line, is counted and is still sent" do
      attach()

      log =
        capture_log(fn ->
          state = finish(zone(40), 45_000, @slow_parts)
          assert_received {:slow_tick, _, _}
          assert %{slow_ticks_unlogged: 0, slow_tick_logged_us: logged} = state
          assert is_integer(logged)

          state = finish(state, 46_000, @slow_parts)
          assert_received {:slow_tick, %{duration_us: us}, _}
          assert us >= 46_000
          assert %{slow_ticks_unlogged: 1, slow_tick_logged_us: ^logged} = state

          state = finish(state, 47_000, @slow_parts)
          assert_received {:slow_tick, _, _}
          assert state.slow_ticks_unlogged == 2

          # A fast tick in between changes nothing.
          assert finish(state, 1_000, [0, 0, 0, 0, 0, 0, 0, 0]) === state
          refute_received {:slow_tick, _, _}
        end)

      assert lines(log) == 1
      assert log =~ "tick took 45."
      refute log =~ "tick took 46."
    end

    test "the first slow tick after the time gets a line with the count of the ones before" do
      attach()

      capture_log(fn ->
        state = finish(zone(40), 45_000, @slow_parts)
        state = finish(state, 45_000, @slow_parts)
        state = finish(state, 45_000, @slow_parts)
        assert state.slow_ticks_unlogged == 2
        # The last line 10 s ago.
        state = %{state | slow_tick_logged_us: state.slow_tick_logged_us - 10_000_000}
        send(self(), {:state, state})
      end)

      assert_received {:state, state}

      log = capture_log(fn -> send(self(), {:state, finish(state, 48_000, @slow_parts)}) end)
      assert_received {:state, state}
      assert lines(log) == 1

      assert log =~
               ~r/tick took 48\.\d ms \(creature_tick .*\) \(\+2 more slow ticks since the last line\)$/m

      assert state.slow_ticks_unlogged == 0

      # The count starts again from this line.
      log =
        own_log(fn ->
          state = finish(state, 45_000, @slow_parts)
          assert state.slow_ticks_unlogged == 1
        end)

      assert log == ""
    end

    test "a line is due exactly the time after the last one" do
      state = %{zone(40) | slow_tick_logged_us: 0, slow_tick_log_us: 10_000_000}
      parts = [1_000, 0, 0, 0, 0, 0, 0, 0]

      log =
        own_log(fn -> send(self(), TickPhases.slow(state, 9_999_999, 45_000, parts, nil)) end)

      assert log == ""
      assert_received %{slow_ticks_unlogged: 1, slow_tick_logged_us: 0}

      log =
        capture_log(fn ->
          send(self(), TickPhases.slow(state, 10_000_000, 45_000, parts, nil))
        end)

      assert lines(log) == 1
      assert_received %{slow_ticks_unlogged: 0, slow_tick_logged_us: 10_000_000}
    end

    test "a stretch that ends before the next line: its count is logged once no slow tick came for the time" do
      parts = [1_000, 0, 0, 0, 0, 0, 0, 0]
      # A line at 0 s, then slow ticks to 2.5 s that got none.
      state =
        Enum.reduce(1..10, %{zone(40) | slow_tick_logged_us: 0}, fn i, state ->
          capture_log(fn ->
            send(self(), TickPhases.slow(state, i * 250_000, 45_000, parts, nil))
          end)

          assert_received %{slow_ticks_unlogged: ^i} = state
          state
        end)

      # Quiet for just under 10 s after the last slow tick: nothing yet.
      log = own_log(fn -> send(self(), TickPhases.unlogged(state, 12_499_999)) end)
      assert log == ""
      assert_received ^state

      # Quiet for 10 s: the count on a line of its own, which counts as the zone's line.
      log = capture_log(fn -> send(self(), TickPhases.unlogged(state, 12_500_000)) end)

      assert log =~
               ~r/\[ZoneSlow\] zone 51\/1: 10 more slow ticks since the last line; none for 10\.0 s since$/m

      assert_received %{slow_ticks_unlogged: 0, slow_tick_logged_us: 12_500_000} = state

      # Logged once: the next quiet tick says nothing, and a slow tick within 10 s of that line gets no
      # line of its own.
      assert own_log(fn -> send(self(), TickPhases.unlogged(state, 30_000_000)) end) == ""
      assert_received ^state

      log =
        own_log(fn ->
          send(self(), TickPhases.slow(state, 13_000_000, 45_000, parts, nil))
        end)

      assert log == ""
      assert_received %{slow_ticks_unlogged: 1}
    end

    test "a fast tick in the middle of a stretch doesn't log the count" do
      # The last line 12 s ago, the last slow tick 1 s ago: the stretch goes on, its next slow tick
      # gets the line with the parts.
      state = %{
        zone(40)
        | slow_tick_logged_us: 0,
          slow_ticks_unlogged: 40,
          slow_tick_unlogged_us: 11_000_000
      }

      assert own_log(fn -> send(self(), TickPhases.unlogged(state, 12_000_000)) end) == ""
      assert_received ^state
    end

    test "a tick that isn't slow logs the count from finish/11" do
      ago = TickPhases.now_us() - 10_000_000

      state = %{
        zone(40)
        | slow_tick_logged_us: ago - 5_000_000,
          slow_ticks_unlogged: 7,
          slow_tick_unlogged_us: ago
      }

      log =
        capture_log(fn ->
          send(self(), finish(state, 8_000, [5_000, 100, 100, 100, 100, 100, 0, 0]))
        end)

      assert log =~ ~r/: 7 more slow ticks since the last line; none for 10\.\d s since$/m
      assert_received %{slow_ticks_unlogged: 0}
    end

    test "the count on a slow tick's line: 1 more slow tick, 2 more slow ticks" do
      parts = [1_000, 0, 0, 0, 0, 0, 0, 0]

      assert TickPhases.line(51, 1, 45_000, parts, 3, 5, nil, 1) =~
               ~r/\) \(\+1 more slow tick since the last line\)$/

      assert TickPhases.line(51, 1, 45_000, parts, 3, 5, nil, 2) =~
               ~r/\) \(\+2 more slow ticks since the last line\)$/
    end

    test "the count on a line of its own: 1 more slow tick, 2 more slow ticks" do
      for {n, count} <- [{1, "1 more slow tick"}, {2, "2 more slow ticks"}] do
        state = %{
          zone(40)
          | slow_tick_logged_us: 0,
            slow_ticks_unlogged: n,
            slow_tick_unlogged_us: 1_000_000
        }

        log = capture_log(fn -> TickPhases.unlogged(state, 11_000_000) end)

        assert log =~
                 ~r/\[ZoneSlow\] zone 51\/1: #{count} since the last line; none for 10\.0 s since$/m
      end
    end

    test "a threshold that isn't a whole number of ms keeps the default" do
      for typo <- [2.5, "10000", -1, :ten] do
        Application.put_env(:bezgelor_world, :zone_slow_tick_ms, typo)
        assert TickPhases.threshold_us() == 40_000, inspect(typo)
      end

      Application.put_env(:bezgelor_world, :zone_slow_tick_ms, nil)
      assert TickPhases.threshold_us() == nil
    end

    test "a time between lines that isn't a whole number of ms keeps the default" do
      for typo <- [2.5, "10000", -1, :ten] do
        Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, typo)
        assert TickPhases.log_every_us() == 10_000_000, inspect(typo)
      end

      Application.put_env(:bezgelor_world, :zone_slow_tick_log_every_ms, nil)
      assert TickPhases.log_every_us() == 0
    end

    test "with no limit every slow tick gets a line" do
      log =
        capture_log(fn ->
          state = %{zone(40) | slow_tick_log_us: 0}
          state = finish(state, 45_000, @slow_parts)
          state = finish(state, 45_000, @slow_parts)
          finish(state, 45_000, @slow_parts)
        end)

      assert lines(log) == 3
      refute log =~ "more slow tick"
    end
  end

  describe "the messages between two ticks" do
    # A process that handles messages as a zone does: with Zone.SlowMessages' debug function and its
    # message counters, and a tick that ends with TickPhases.finish/11.
    defmodule Zoneish do
      use GenServer

      def init(state) do
        BezgelorWorld.Zone.SlowMessages.count_messages()
        {:ok, state}
      end

      def handle_call({_tag, ms}, _from, state), do: {:reply, Process.sleep(ms), state}
      def handle_cast({_tag, ms}, state), do: {:noreply, Process.sleep(ms) && state}

      # What a zone with a large state holds, and a collection of all of it.
      def handle_info({:hold, n}, state),
        do: {:noreply, Map.put(state, :held, for(i <- 1..n, do: {i, i}))}

      def handle_info(:log_again, state), do: {:noreply, %{state | slow_tick_logged_us: nil}}
      def handle_info(:clean_up, state), do: {:noreply, :erlang.garbage_collect() && state}

      def handle_info({:creature_tick, ms, to}, state) do
        started = BezgelorWorld.Zone.TickPhases.now_us() - ms * 1_000

        state =
          BezgelorWorld.Zone.TickPhases.finish(
            state,
            started,
            started,
            started,
            started,
            started,
            started,
            started,
            started,
            started,
            started
          )

        send(to, :ticked)
        {:noreply, state}
      end
    end

    setup do
      before = Application.get_env(:bezgelor_world, :zone_slow_message_ms, :unset)
      Application.put_env(:bezgelor_world, :zone_slow_message_ms, 250)

      on_exit(fn ->
        if before == :unset,
          do: Application.delete_env(:bezgelor_world, :zone_slow_message_ms),
          else: Application.put_env(:bezgelor_world, :zone_slow_message_ms, before)
      end)

      {:ok, pid} =
        GenServer.start_link(Zoneish, zone(40), debug: SlowMessages.debug_options(51, 1))

      on_exit(fn -> Process.alive?(pid) && GenServer.stop(pid) end)
      %{zone: pid}
    end

    test "a slow tick says how long the zone spent on view diffs, relays, entries and the rest since the tick before",
         %{zone: zone} do
      attach(zone)
      :ok = GenServer.call(zone, {:view_diff, 3})
      :ok = GenServer.call(zone, {:view_diff, 3})
      GenServer.cast(zone, {:relay_from_player, 2})
      :ok = GenServer.call(zone, {:enter, 4})
      :ok = GenServer.call(zone, {:update_entity, 5})

      log =
        capture_log(fn ->
          send(zone, {:creature_tick, 45, self()})
          assert_receive :ticked
        end)

      assert_receive {:slow_tick, m, _}
      assert %{view_diff_count: 2, relay_count: 1, enter_count: 1, messages_count: 1} = m
      assert m.view_diff_us >= 6_000 and m.relay_us >= 2_000
      assert m.enter_us >= 4_000 and m.messages_us >= 5_000

      assert log =~
               ~r/since the last tick: view_diff \d+\.\d ms x2, relay \d+\.\d ms x1, enter \d+\.\d ms x1, other messages \d+\.\d ms x1\)$/m
    end

    test "each tick starts the counts again, and the tick is not counted as a message", %{
      zone: zone
    } do
      attach(zone)
      :ok = GenServer.call(zone, {:view_diff, 1})
      GenServer.cast(zone, {:relay_from_player, 1})
      :ok = GenServer.call(zone, {:enter, 1})
      :ok = GenServer.call(zone, {:update_entity, 1})

      capture_log(fn ->
        send(zone, {:creature_tick, 45, self()})
        assert_receive :ticked

        assert_receive {:slow_tick,
                        %{view_diff_count: 1, relay_count: 1, enter_count: 1, messages_count: 1},
                        _}

        # A fast tick reads nothing but still starts the counts again.
        :ok = GenServer.call(zone, {:view_diff, 1})
        GenServer.cast(zone, {:relay_from_player, 1})
        :ok = GenServer.call(zone, {:enter, 1})
        :ok = GenServer.call(zone, {:update_entity, 1})
        send(zone, {:creature_tick, 0, self()})
        assert_receive :ticked
        refute_received {:slow_tick, _, _}

        send(zone, {:creature_tick, 45, self()})
        assert_receive :ticked
        assert_receive {:slow_tick, m, _}

        zeros =
          Map.new(
            ~w(view_diff_us view_diff_count relay_us relay_count enter_us enter_count messages_us messages_count)a,
            &{&1, 0}
          )

        assert Map.take(m, Map.keys(zeros)) == zeros
      end)
    end

    test "a slow tick names the long clean-ups of its process since the tick before, and only those",
         %{zone: zone} do
      previous = :erlang.system_monitor()

      on_exit(fn ->
        case previous do
          {pid, options} when is_pid(pid) -> :erlang.system_monitor(pid, options)
          _ -> :erlang.system_monitor(:undefined)
        end
      end)

      monitor =
        {BezgelorWorld.Telemetry.SysMonitor,
         name: :tick_phases_sys_monitor,
         enabled: true,
         long_gc_ms: nil,
         count_gc_ms: 1,
         long_schedule_ms: nil}

      start_supervised!(monitor)

      attach(zone)
      send(zone, {:hold, 3_000_000})

      tick = fn ms ->
        # The zone has done what it was sent before (its state is too large to ask for).
        :ok = GenServer.call(zone, {:update_entity, 0}, 30_000)
        flush_collections()

        capture_log(fn ->
          send(zone, {:creature_tick, ms, self()})
          assert_receive :ticked, 10_000
        end)
      end

      # Whatever building the list took is counted up to this tick.
      tick.(45)
      assert_receive {:slow_tick, _, _}

      # Nothing since: nothing named.
      refute tick.(45) =~ "clean-ups"
      assert_receive {:slow_tick, %{full_gcs: 0, full_gc_ms: 0, small_gcs: 0, small_gc_ms: 0}, _}

      send(zone, :clean_up)
      send(zone, :clean_up)
      tick.(0)
      refute_received {:slow_tick, _, _}
      # They were the fast tick's, not this one's.
      refute tick.(45) =~ "clean-ups"
      assert_receive {:slow_tick, %{full_gcs: 0}, _}

      send(zone, :clean_up)
      send(zone, :clean_up)
      send(zone, :log_again)

      assert tick.(45) =~
               ~r/other messages \d+\.\d ms x\d+; long clean-ups: 2 full \d+ ms(, \d+ small \d+ ms)?\)/

      assert_receive {:slow_tick, %{full_gcs: 2, full_gc_ms: ms}, _}
      assert ms >= 2

      # A monitor that starts again counts from nothing: what it says then is all new, never less than nothing.
      :ok = stop_supervised(BezgelorWorld.Telemetry.SysMonitor)
      start_supervised!(monitor)
      send(zone, :clean_up)
      tick.(45)
      assert_receive {:slow_tick, %{full_gcs: 1, full_gc_ms: ms, small_gc_ms: small_ms}, _}
      assert ms >= 1 and small_ms >= 0
    end

    test "a line with small clean-ups only names no full ones" do
      cleanups = %{full_gcs: 0, full_gc_ms: 0, small_gcs: 3, small_gc_ms: 41}
      line = TickPhases.line(51, 1, 45_000, List.duplicate(0, 8), 3, 5, nil, 0, cleanups)
      assert line =~ "; long clean-ups: 3 small 41 ms)"
    end

    test "no counts while Zone.SlowMessages is off" do
      Application.put_env(:bezgelor_world, :zone_slow_message_ms, nil)

      {:ok, pid} =
        GenServer.start_link(Zoneish, zone(40), debug: SlowMessages.debug_options(51, 1))

      attach(pid)

      log =
        capture_log(fn ->
          send(pid, {:creature_tick, 45, self()})
          assert_receive :ticked
        end)

      assert_receive {:slow_tick, m, _}
      refute Map.has_key?(m, :view_diff_count)
      assert log =~ "tick took"
      refute log =~ "since the last tick"
      GenServer.stop(pid)
    end
  end

  describe "ZONE_SLOW_TICK_MS" do
    defp runtime_value do
      @runtime
      |> Config.Reader.read!(env: :dev, target: :host)
      |> get_in([:bezgelor_world])
      |> List.wrap()
      |> Keyword.fetch(:zone_slow_tick_ms)
    end

    test "unset, the runtime config leaves the built setting alone" do
      assert runtime_value() == :error
    end

    test "a number of milliseconds, or off, sets it when the server starts" do
      System.put_env("ZONE_SLOW_TICK_MS", "30")
      assert runtime_value() == {:ok, 30}

      System.put_env("ZONE_SLOW_TICK_MS", " Off ")
      assert runtime_value() == {:ok, nil}
    end

    test "a value that is not understood stops the start" do
      System.put_env("ZONE_SLOW_TICK_MS", "fast")
      assert_raise RuntimeError, ~r/ZONE_SLOW_TICK_MS is not a whole number/, &runtime_value/0
    end
  end

  describe "ZONE_SLOW_TICK_LOG_EVERY_MS" do
    defp log_every_value do
      @runtime
      |> Config.Reader.read!(env: :dev, target: :host)
      |> get_in([:bezgelor_world])
      |> List.wrap()
      |> Keyword.fetch(:zone_slow_tick_log_every_ms)
    end

    test "unset, the runtime config leaves the built setting alone" do
      assert log_every_value() == :error
    end

    test "a number of milliseconds, or off, sets it when the server starts" do
      System.put_env("ZONE_SLOW_TICK_LOG_EVERY_MS", "2500")
      assert log_every_value() == {:ok, 2_500}

      System.put_env("ZONE_SLOW_TICK_LOG_EVERY_MS", "0")
      assert log_every_value() == {:ok, 0}

      System.put_env("ZONE_SLOW_TICK_LOG_EVERY_MS", " OFF")
      assert log_every_value() == {:ok, nil}
    end

    test "a value that is not understood stops the start" do
      System.put_env("ZONE_SLOW_TICK_LOG_EVERY_MS", "10s")

      assert_raise RuntimeError,
                   ~r/ZONE_SLOW_TICK_LOG_EVERY_MS is not a whole number/,
                   &log_every_value/0
    end
  end
end
