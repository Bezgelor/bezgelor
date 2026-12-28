defmodule BezgelorWorld.Zone.TickPhases do
  @moduledoc """
  Says which part of a zone tick took the time.

  The zone tick (`{:creature_tick, n, due_us}` in `Zone.Instance`, every 250 ms) is one span,
  `[:bezgelor, :zone, :tick]`, whose duration feeds the tick p95. When that p95 rises with the same
  players and creatures, the span does not say which part of the tick grew. So the tick reads the
  clock between its parts, and a tick that takes `threshold_ms/0` or longer is logged with each
  part's time:

      [ZoneSlow] zone 51/1: tick took 43.2 ms (creature_tick 31.0, units 0.4, casts 2.1, scripts 0.9,
      auras 1.2, players 2.0, loot 0.0, player_views 0.0, other 5.6; players 12, creatures 2400;
      since the last tick: view_diff 3.1 ms x40, relay 2.0 ms x310, enter 0.0 ms x0,
      other messages 5.2 ms x120) (+37 more slow ticks since the last line)

  (one line in the log) and sent as `[:bezgelor, :zone, :slow_tick]`.

  **One line per zone every 10 s.** A bad stretch is minutes of slow ticks, four a second, so a zone
  logs at most one slow tick every `log_every_ms/0` (default 10 s); the slow ticks in between get no
  line of their own and are counted on the next one ("+N more slow ticks since the last line", left
  out when there are none). When the stretch ends before the next line, the first tick after a whole
  `log_every_ms/0` with no slow tick logs the count on its own, so it isn't left until the next stretch:

      [ZoneSlow] zone 51/1: 9 more slow ticks since the last line; none for 10.1 s since

  The event is sent for every slow tick. The zone keeps the time of its last line, the count and the
  end of the last slow tick it didn't log in its state (`:slow_tick_logged_us`, `:slow_ticks_unlogged`,
  `:slow_tick_unlogged_us`).

  The parts, in the order the tick runs them:

    * `creature_tick`: the creatures' own step (`Zone.Creatures.tick/4`).
    * `units`: pets, traps, summons, tether anchors, lifts and platforms.
    * `casts`: the casts those steps returned, run (creatures', pets' and traps').
    * `scripts`: the zone's scripts and the path missions (`ScriptHooks`, `PathHooks`).
    * `auras`: periodic auras and the creatures' expired auras.
    * `players`: hoverboard riders, the players' expired auras, combat state, regeneration and
      shields; once a second the group report and resource regeneration.
    * `loot`: once a second (`Zone.Loot.tick/2`).
    * `player_views`: once a second, which players see which (`Zone.PlayerViews`), the player view diff.
    * `other`: the rest of the tick (its re-arm, the empty-zone checks), so the parts add up to the total.

  The total runs from the tick's start (the clock read that its lateness is measured from) to the end
  of its work, which is the span's duration less the few microseconds the span spends on its own stop
  metadata.

  **Since the last tick.** A player's creature view diff (`Zone.Instance.view_diff/6`), the movement
  relay (`relay_from_player/4`) and a zone entry (`enter`) are messages of their own, handled between
  two ticks, not parts of a tick. They delay the tick (its lateness) and leave garbage that a tick may
  collect, so the line also says how long the zone spent on them, and on its other messages, since the
  tick before. `Zone.SlowMessages` already times every message the zone handles; it adds each one's
  time to a counter (`SlowMessages.message_times/0`). The counts are there only while
  `Zone.SlowMessages` is on (`:zone_slow_message_ms` not nil).

  **Clean-ups.** When the zone's process had long garbage collections (over 10 ms, `count_gc_ms`) since the tick
  before, up to this tick's end, the line says how many, those of the whole heap ("full") and the small ones apart,
  and how long they took together (`Telemetry.SysMonitor.collections/1`). The process does nothing else meanwhile, so
  the time lies in whatever part of the tick, or message before it, it fell into. (The VM tells of them through a
  process of its own: one at the very end of a tick may be on the next tick's count.)

      other messages 5.2 ms x120; long clean-ups: 2 full 39 ms, 1 small 12 ms)

  Such a line now and then is normal. Line after line of them is a process that cleans its whole heap over and over.

  **Cost.** A fast tick pays ten clock reads (its start was already read), the threshold read from the
  zone's state, a look at its clean-ups (one ETS read) and, with the message counters, eight counter writes. Its state
  is returned unchanged. The threshold and the time between lines are read from the application
  environment once a second (on the idle tick) and kept in the zone's state, so
  `config :bezgelor_world, :zone_slow_tick_ms` and `:zone_slow_tick_log_every_ms` can be changed on a
  running server (`Application.put_env/3`) and take effect within a second. A nil threshold turns the
  log and the event off; a time between lines of nil or 0 logs every slow tick.
  """

  require Logger

  alias BezgelorWorld.Telemetry.{Observe, SysMonitor}
  alias BezgelorWorld.Zone.SlowMessages

  @default_threshold_ms 40
  @default_log_every_ms 10_000

  @phases [:creature_tick, :units, :casts, :scripts, :auras, :players, :loot, :player_views]

  @doc "The tick's parts, in the order the tick runs them (`other` is the rest)."
  @spec phases() :: [atom()]
  def phases, do: @phases

  @doc "The threshold in ms (`config :bezgelor_world, :zone_slow_tick_ms`, default 40); nil when off."
  @spec threshold_ms() :: non_neg_integer() | nil
  def threshold_ms,
    do: Application.get_env(:bezgelor_world, :zone_slow_tick_ms, @default_threshold_ms)

  @doc """
  The threshold in microseconds, as the zone keeps it; nil when off. A value that is not a whole number
  of ms (a typo in `Application.put_env/3`) keeps the default, 40 ms, so it can't turn the log off.
  """
  @spec threshold_us() :: non_neg_integer() | nil
  def threshold_us do
    case threshold_ms() do
      nil -> nil
      ms when is_integer(ms) and ms >= 0 -> ms * 1_000
      _ -> @default_threshold_ms * 1_000
    end
  end

  @doc """
  The shortest time between two slow-tick lines of a zone, in ms
  (`config :bezgelor_world, :zone_slow_tick_log_every_ms`, default 10000); nil or 0 logs every slow tick.
  """
  @spec log_every_ms() :: non_neg_integer() | nil
  def log_every_ms,
    do: Application.get_env(:bezgelor_world, :zone_slow_tick_log_every_ms, @default_log_every_ms)

  @doc """
  The shortest time between two lines, in microseconds, as the zone keeps it (0 when no limit). A value
  that is not a whole number of ms (a typo in `Application.put_env/3`) keeps the default, so it can't
  lift the limit during a bad stretch.
  """
  @spec log_every_us() :: non_neg_integer()
  def log_every_us do
    case log_every_ms() do
      nil -> 0
      ms when is_integer(ms) and ms >= 0 -> ms * 1_000
      _ -> @default_log_every_ms * 1_000
    end
  end

  @doc """
  The zone's state with the threshold (`:slow_tick_us`) and the time between lines (`:slow_tick_log_us`)
  read again from the application environment. The zone calls it once a second; the state is only
  changed when one of them has.
  """
  @spec refresh(map()) :: map()
  def refresh(state) do
    us = threshold_us()
    every = log_every_us()

    if Map.get(state, :slow_tick_us) === us and Map.get(state, :slow_tick_log_us) === every,
      do: state,
      else: Map.merge(state, %{slow_tick_us: us, slow_tick_log_us: every})
  end

  @doc "The clock the parts are read on: monotonic microseconds."
  @spec now_us() :: integer()
  def now_us, do: System.monotonic_time(:microsecond)

  @doc """
  The end of a tick that started at `started_us`, whose parts started at `t0` ... `t7` and whose last
  part ended at `t8` (each the `now_us/0` of that moment). Sends the tick when it took the zone's
  threshold or longer, and logs it unless the zone logged a slow tick less than `:slow_tick_log_us`
  ago (then it is counted for the next line). A tick that isn't slow logs that count on its own once
  the zone has had no slow tick for `:slow_tick_log_us` (`unlogged/2`). Then the message counters start
  again for the next tick. Returns the state, which changes only on a slow tick or that count's line.
  """
  @spec finish(
          map(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer(),
          integer()
        ) ::
          map()
  def finish(state, started_us, t0, t1, t2, t3, t4, t5, t6, t7, t8) do
    ended_us = now_us()
    total = ended_us - started_us
    times = SlowMessages.message_times()
    cleanups = cleanups()

    state =
      if slow?(state, total) do
        slow(
          state,
          ended_us,
          total,
          [t1 - t0, t2 - t1, t3 - t2, t4 - t3, t5 - t4, t6 - t5, t7 - t6, t8 - t7],
          times,
          cleanups
        )
      else
        unlogged(state, ended_us)
      end

    SlowMessages.reset_message_times(times)
    state
  end

  @cleanups_key {__MODULE__, :cleanups}

  # The process's long garbage collections since this was last asked: the measurements of `slow_tick`, nil when
  # nobody counts them. What there was before is kept in the process dictionary, written only when it changes.
  defp cleanups do
    before = Process.get(@cleanups_key, {0, 0, 0, 0})

    case SysMonitor.collections(self()) do
      nil ->
        nil

      ^before ->
        %{full_gcs: 0, full_gc_ms: 0, small_gcs: 0, small_gc_ms: 0}

      {full, full_ms, small, small_ms} = now ->
        Process.put(@cleanups_key, now)
        # Fewer than before: the counting started again.
        again? = Enum.any?(0..3, &(elem(now, &1) < elem(before, &1)))
        {f, fms, s, sms} = if again?, do: {0, 0, 0, 0}, else: before

        %{
          full_gcs: full - f,
          full_gc_ms: full_ms - fms,
          small_gcs: small - s,
          small_gc_ms: small_ms - sms
        }
    end
  end

  @doc "Is a tick of `total_us` slow in this zone (as long as its threshold or longer)?"
  @spec slow?(map(), integer()) :: boolean()
  def slow?(state, total_us) do
    case Map.get(state, :slow_tick_us) do
      threshold when is_integer(threshold) -> total_us >= threshold
      _ -> false
    end
  end

  @doc false
  # The tick's event and, at most once per `:slow_tick_log_us`, its line, from the tick's end, its total
  # and its parts' times (µs, in the order of `phases/0`). Returns the state with the line's time and
  # the count of slow ticks not logged since it.
  def slow(
        %{zone_id: zone_id, instance_id: instance_id} = state,
        ended_us,
        total_us,
        phase_us,
        times,
        cleanups \\ nil
      ) do
    other_us = total_us - Enum.sum(phase_us)
    {players, creatures} = Observe.population(state)
    messages = SlowMessages.read_message_times(times)
    unlogged = Map.get(state, :slow_ticks_unlogged, 0)

    state =
      if log?(state, ended_us) do
        Logger.warning(
          line(
            zone_id,
            instance_id,
            total_us,
            phase_us,
            players,
            creatures,
            messages,
            unlogged,
            cleanups
          )
        )

        Map.merge(state, %{slow_tick_logged_us: ended_us, slow_ticks_unlogged: 0})
      else
        Map.merge(state, %{slow_ticks_unlogged: unlogged + 1, slow_tick_unlogged_us: ended_us})
      end

    measurements =
      @phases
      |> Enum.zip(phase_us)
      |> Map.new(fn {phase, us} -> {:"#{phase}_us", us} end)
      |> Map.merge(%{duration_us: total_us, other_us: other_us})
      |> Map.merge(message_measurements(messages))
      |> Map.merge(cleanups || %{})

    :telemetry.execute(
      [:bezgelor, :zone, :slow_tick],
      measurements,
      %{zone_id: zone_id, instance_id: instance_id, players: players, creatures: creatures}
    )

    state
  end

  @doc false
  # A tick that ended at `ended_us` and wasn't slow: when the zone's slow ticks since its last line got
  # no line and none came for `:slow_tick_log_us`, their count is logged on a line of its own (which
  # counts as the zone's line for the limit). Otherwise the state, as it is.
  def unlogged(state, ended_us) do
    case Map.get(state, :slow_ticks_unlogged, 0) do
      0 ->
        state

      n ->
        quiet_us =
          case Map.get(state, :slow_tick_unlogged_us) do
            us when is_integer(us) -> ended_us - us
            _ -> 0
          end

        if quiet_us >= Map.get(state, :slow_tick_log_us, 0) do
          # In seconds, to a tenth, cut.
          Logger.warning(
            "[ZoneSlow] zone #{state.zone_id}/#{state.instance_id}: " <>
              "#{more_slow_ticks(n)} since the last line; none for #{ms(div(quiet_us, 100_000))} s since"
          )

          Map.merge(state, %{slow_tick_logged_us: ended_us, slow_ticks_unlogged: 0})
        else
          state
        end
    end
  end

  # Whether a slow tick that ended at `ended_us` gets a line: the zone's first, or one at least
  # `:slow_tick_log_us` after its last.
  defp log?(state, ended_us) do
    case Map.get(state, :slow_tick_logged_us) do
      nil -> true
      logged_us -> ended_us - logged_us >= Map.get(state, :slow_tick_log_us, 0)
    end
  end

  @doc """
  The log line. The times are in ms to a tenth, cut, not rounded; `other` is the total less the other
  parts as printed, so the printed parts add up to the printed total. `unlogged` is the zone's slow
  ticks since its last line that got no line of their own; the line counts them when there are any. `cleanups`
  are its process's long garbage collections since the tick before, named when there are any.
  """
  @spec line(
          non_neg_integer(),
          non_neg_integer(),
          integer(),
          [integer()],
          non_neg_integer(),
          non_neg_integer(),
          map() | nil,
          non_neg_integer(),
          map() | nil
        ) :: String.t()
  def line(
        zone_id,
        instance_id,
        total_us,
        phase_us,
        players,
        creatures,
        messages,
        unlogged,
        cleanups \\ nil
      ) do
    tenths = Enum.map(phase_us, &tenths/1)
    other = tenths(total_us) - Enum.sum(tenths)

    parts =
      @phases
      |> Enum.zip(tenths)
      |> Enum.map_join(", ", fn {phase, t} -> "#{phase} #{ms(t)}" end)

    "[ZoneSlow] zone #{zone_id}/#{instance_id}: tick took #{ms(tenths(total_us))} ms " <>
      "(#{parts}, other #{ms(other)}; players #{players}, creatures #{creatures}" <>
      "#{since(messages)}#{cleaned(cleanups)})#{unlogged_count(unlogged)}"
  end

  defp unlogged_count(0), do: ""
  defp unlogged_count(n), do: " (+#{more_slow_ticks(n)} since the last line)"

  defp more_slow_ticks(1), do: "1 more slow tick"
  defp more_slow_ticks(n), do: "#{n} more slow ticks"

  defp since(nil), do: ""

  defp since(m) do
    "; since the last tick: view_diff #{ms(tenths(m.view_diff_us))} ms x#{m.view_diff_count}, " <>
      "relay #{ms(tenths(m.relay_us))} ms x#{m.relay_count}, " <>
      "enter #{ms(tenths(m.enter_us))} ms x#{m.enter_count}, " <>
      "other messages #{ms(tenths(m.messages_us))} ms x#{m.messages_count}"
  end

  defp cleaned(%{full_gcs: full, small_gcs: small} = c) when full > 0 or small > 0 do
    named =
      for {n, what, ms} <- [{full, "full", c.full_gc_ms}, {small, "small", c.small_gc_ms}],
          n > 0,
          do: "#{n} #{what} #{ms} ms"

    "; long clean-ups: " <> Enum.join(named, ", ")
  end

  defp cleaned(_none), do: ""

  defp message_measurements(nil), do: %{}
  defp message_measurements(messages), do: messages

  defp tenths(us), do: div(us, 100)
  defp ms(tenths), do: "#{div(tenths, 10)}.#{rem(tenths, 10)}"
end
