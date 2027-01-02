defmodule BezgelorWorld.TelemetryTest do
  @moduledoc """
  Foundation F9: the metric definitions, the tick spans, the metrics store and
  the alert rules.
  """
  use BezgelorDb.DataCase
  @moduletag no_client_data: :database

  alias BezgelorWorld.Telemetry, as: WorldTelemetry
  alias BezgelorWorld.Telemetry.{Alerts, Observe, Store}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor}

  # How long a new zone may take to finish its first tick. The first zone a run starts builds the
  # shared tables while it loads and in its first tick, which takes seconds on a small machine. The
  # wait ends with the event.
  @first_tick_ms 30_000

  setup do
    # A sample lists every running zone: those of earlier tests go first, then their statistics.
    BezgelorWorld.TestHelpers.stop_all_instances()
    Store.reset()
    :ok
  end

  describe "metrics/0" do
    test "defines the gameplay, performance and VM metrics, with unique names" do
      metrics = WorldTelemetry.metrics()
      names = Enum.map(metrics, &Enum.join(&1.name, "."))

      assert Enum.all?(metrics, &is_struct(&1))
      assert names == Enum.uniq(names)

      for required <- ~w(
            bezgelor.session.world_entered.count
            bezgelor.combat.cast.count
            bezgelor.combat.damage_dealt.amount
            bezgelor.combat.kill.count
            bezgelor.combat.death.count
            bezgelor.quest.completed.count
            bezgelor.loot.drop.count
            bezgelor.mail.sent.count
            bezgelor.chat.message.count
            bezgelor.duel.started.count
            bezgelor.script.error.count
            bezgelor.spell.effect.unhandled.count
            bezgelor.zone.tick.stop.duration
            bezgelor.zone.creature_tick.stop.duration
            bezgelor.zone.population.players
            bezgelor.zone.population.queue_len
            bezgelor.zone.population.lateness_p95_ms
            bezgelor.zone.population.lateness_max_ms
            bezgelor.connection.queues.max
            bezgelor_db.repo.query.total_time
            bezgelor.packet.encode.duration
            vm.memory.total
            vm.total_run_queue_lengths.total
            bezgelor.vm.system.process_count
            bezgelor.vm.system.schedulers_online
          ) do
        assert required in names, "missing metric #{required}"
      end
    end

    test "gameplay metrics are on the event stream's names (one taxonomy)" do
      stream = MapSet.new(Bezgelor.Events.Taxonomy.telemetry_events())

      for name <- ~w(bezgelor.quest.completed.count bezgelor.combat.kill.count bezgelor.chat.message.count
                     bezgelor.session.world_entered.count bezgelor.combat.damage_dealt.amount bezgelor.mail.sent.count) do
        metric = Enum.find(WorldTelemetry.metrics(), &(Enum.join(&1.name, ".") == name))
        assert metric.event_name in stream, "#{name} is not a stream event"
      end
    end

    test "summaries convert native time to milliseconds" do
      tick = Enum.find(WorldTelemetry.metrics(), &(Enum.join(&1.name, ".") == "bezgelor.zone.tick.stop.duration"))

      assert tick.unit == :millisecond
      assert tick.tags == [:zone_id]
    end
  end

  describe "span wrappers" do
    setup do
      id = "tel-test-#{System.unique_integer([:positive])}"
      test = self()

      :telemetry.attach_many(
        id,
        [
          [:bezgelor, :zone, :tick, :start],
          [:bezgelor, :zone, :tick, :stop],
          [:bezgelor, :zone, :tick, :exception],
          [:bezgelor, :zone, :creature_tick, :stop]
        ],
        fn event, measurements, meta, _ -> send(test, {:event, event, measurements, meta}) end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)
    end

    test "zone_tick/2 emits start and stop with the zone's population and queue" do
      state = %{
        zone_id: 7,
        instance_id: 2,
        players: MapSet.new([1, 2, 3]),
        zone_creatures: %{creatures: %{10 => :a, 11 => :b}}
      }

      assert {:noreply, ^state} = Observe.zone_tick(state, fn -> {:noreply, state} end)

      assert_received {:event, [:bezgelor, :zone, :tick, :start], _, %{zone_id: 7, instance_id: 2}}

      assert_received {:event, [:bezgelor, :zone, :tick, :stop], %{duration: duration},
                       %{zone_id: 7, instance_id: 2, players: 3, creatures: 2, queue_len: queue_len}}

      assert duration >= 0
      assert is_integer(queue_len)
    end

    test "zone_tick/3 reports the tick's lateness; zone_tick/2 reports it unknown" do
      state = %{zone_id: 7, instance_id: 2}

      assert {:noreply, ^state} = Observe.zone_tick(state, 1_234, fn -> {:noreply, state} end)
      assert_received {:event, [:bezgelor, :zone, :tick, :stop], _, %{zone_id: 7, lateness_us: 1_234}}

      assert {:noreply, ^state} = Observe.zone_tick(state, fn -> {:noreply, state} end)
      assert_received {:event, [:bezgelor, :zone, :tick, :stop], _, %{zone_id: 7, lateness_us: nil}}
    end

    test "a zone's tick carries its due time; lateness is the start minus the due time; the old message still ticks" do
      zone_id = System.unique_integer([:positive])
      {:ok, pid} = InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Lateness Zone"})
      on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)

      # A zone's first ticks are its warm-up: they add no lateness sample (the zone is settling, not late).
      assert_receive {:event, [:bezgelor, :zone, :tick, :stop], _, %{zone_id: ^zone_id, lateness_us: nil}},
                     @first_tick_ms

      # A tick that was due 80 ms ago is at least 80 ms late.
      send(pid, {:creature_tick, 1_000, System.monotonic_time(:microsecond) - 80_000})
      assert receive_lateness(zone_id, &(is_integer(&1) and &1 >= 80_000))

      # The zone's own ticks know when they were due: after the warm-up a tick reports its lateness.
      send(pid, {:creature_tick, 12, System.monotonic_time(:microsecond)})
      assert receive_lateness(zone_id, &(is_integer(&1) and &1 >= 0))
      send(pid, {:creature_tick, 11, System.monotonic_time(:microsecond) - 900_000})
      assert receive_lateness(zone_id, &is_nil/1)

      # The old form (no due time) still runs a tick; its lateness is unknown.
      send(pid, {:creature_tick, 1_001})
      assert receive_lateness(zone_id, &is_nil/1)
    end

    test "zone_tick/2 emits an exception event and re-raises" do
      state = %{zone_id: 1, instance_id: 1}

      assert_raise RuntimeError, "boom", fn -> Observe.zone_tick(state, fn -> raise "boom" end) end
      assert_received {:event, [:bezgelor, :zone, :tick, :exception], _, %{zone_id: 1}}
    end

    test "creature_tick/2 returns the result and reports the casts" do
      assert {:cs, [:a, :b]} = Observe.creature_tick(5, fn -> {:cs, [:a, :b]} end)
      assert_received {:event, [:bezgelor, :zone, :creature_tick, :stop], _, %{zone_id: 5, casts: 2}}
    end

    test "a running zone instance emits both tick spans and the store records them" do
      zone_id = System.unique_integer([:positive])
      {:ok, _pid} = InstanceSupervisor.start_instance(zone_id, 1, %{id: zone_id, name: "Telemetry Zone"})
      on_exit(fn -> InstanceSupervisor.stop_instance(zone_id, 1) end)

      assert_receive {:event, [:bezgelor, :zone, :tick, :stop], %{duration: _},
                      %{zone_id: ^zone_id, instance_id: 1}},
                     @first_tick_ms

      assert_receive {:event, [:bezgelor, :zone, :creature_tick, :stop], _, %{zone_id: ^zone_id}}, 2_000

      # The zone still answers: the span wrapper changed no behaviour.
      _ = Instance.info({zone_id, 1})

      assert %{zone_id: ^zone_id, ticks: ticks} =
               Enum.find(Store.zone_stats(), &(&1.zone_id == zone_id))

      assert ticks >= 1
    end
  end

  # Waits up to 2 s for a stop event of `zone_id` whose lateness satisfies `ok?`.
  defp receive_lateness(zone_id, ok?) do
    receive do
      {:event, [:bezgelor, :zone, :tick, :stop], _, %{zone_id: ^zone_id, lateness_us: late}} ->
        if ok?.(late), do: true, else: receive_lateness(zone_id, ok?)
    after
      2_000 -> false
    end
  end

  describe "Store" do
    test "records tick lateness and computes its p95 and max; ticks without it leave it out" do
      for ms <- 1..100 do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(2, :millisecond, :native)},
          %{zone_id: 19, instance_id: 1, lateness_us: ms * 1_000}
        )
      end

      # The old message form: no lateness. It counts as a tick, not as a lateness sample.
      :telemetry.execute(
        [:bezgelor, :zone, :tick, :stop],
        %{duration: System.convert_time_unit(2, :millisecond, :native)},
        %{zone_id: 19, instance_id: 1, lateness_us: nil}
      )

      assert [z] = Enum.filter(Store.zone_stats(), &(&1.zone_id == 19))
      assert z.ticks == 101
      assert z.lateness_samples == 100
      assert_in_delta z.lateness_p95_ms, 95.0, 0.01
      assert_in_delta z.lateness_max_ms, 100.0, 0.01

      :telemetry.execute(
        [:bezgelor, :zone, :tick, :stop],
        %{duration: 1},
        %{zone_id: 20, instance_id: 1}
      )

      assert [%{lateness_samples: 0, lateness_p95_ms: +0.0, lateness_max_ms: +0.0}] =
               Enum.filter(Store.zone_stats(), &(&1.zone_id == 20))
    end

    test "the poller's zone.population carries the lateness p95 and max, and the rollup keeps them" do
      id = "tel-pop-#{System.unique_integer([:positive])}"
      test = self()

      :telemetry.attach(id, [:bezgelor, :zone, :population], fn _, m, meta, _ -> send(test, {:pop, m, meta}) end, nil)
      on_exit(fn -> :telemetry.detach(id) end)

      for ms <- [10, 20, 30] do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: 1},
          %{zone_id: 21, instance_id: 1, lateness_us: ms * 1_000}
        )
      end

      BezgelorWorld.Telemetry.Poller.zones()

      assert_receive {:pop, %{lateness_p95_ms: p95, lateness_max_ms: max}, %{world_id: 21}}
      assert_in_delta p95, 30.0, 0.01
      assert_in_delta max, 30.0, 0.01

      fields = Bezgelor.Events.Taxonomy.fetch(:zone_population).rollup.fields
      assert :lateness_p95_ms in fields
      assert :lateness_max_ms in fields
    end

    test "records zone ticks and computes percentiles from the ring" do
      for ms <- 1..100 do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(ms, :millisecond, :native)},
          %{zone_id: 9, instance_id: 1, players: 4, creatures: 12, queue_len: 3}
        )
      end

      assert [z] = Enum.filter(Store.zone_stats(), &(&1.zone_id == 9))
      assert z.players == 4
      assert z.creatures == 12
      assert z.queue_len == 3
      assert z.ticks == 100
      assert z.samples == 100
      assert_in_delta z.p50_ms, 50.0, 0.01
      assert_in_delta z.p95_ms, 95.0, 0.01
      assert_in_delta z.max_ms, 100.0, 0.01
      assert_in_delta z.last_ms, 100.0, 0.01
      assert Store.counters().zone_ticks == 100
    end

    test "the ring keeps the last 256 ticks" do
      for ms <- 1..300 do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(ms, :millisecond, :native)},
          %{zone_id: 10, instance_id: 1}
        )
      end

      z = Enum.find(Store.zone_stats(), &(&1.zone_id == 10))
      assert z.samples == 256
      assert z.ticks == 300
      assert_in_delta z.max_ms, 300.0, 0.01
    end

    test "counts the gameplay events" do
      exec = &:telemetry.execute/3
      emit = &Bezgelor.Events.emit/2

      emit.(:session_world_entered, %{character_id: 1})
      emit.(:session_world_entered, %{character_id: 2})
      emit.(:combat_cast, %{character_id: 1, world_id: 1})
      emit.(:combat_damage_dealt, %{character_id: 1, amount: 40, world_id: 1})
      emit.(:combat_damage_dealt, %{character_id: 1, amount: 2, world_id: 1})
      emit.(:combat_kill, %{character_id: 1, creature_id: 5, world_id: 1})
      emit.(:combat_death, %{character_id: 1, world_id: 1})
      emit.(:quest_completed, %{character_id: 1, quest_id: 9})
      exec.([:bezgelor, :loot, :drop], %{count: 3}, %{})
      emit.(:mail_sent, %{character_id: 1, credits: 0, items: 0})
      exec.([:bezgelor, :mail, :admin_sent], %{count: 4}, %{})
      emit.(:chat_message, %{character_id: 1, channel: 4, length: 3})
      emit.(:duel_started, %{character_id: 1})
      emit.(:script_error, %{world_id: 1})
      exec.([:bezgelor, :spell, :effect, :unhandled], %{count: 1}, %{type: 99})

      c = Store.counters()
      assert c.logins == 2
      assert c.casts == 1
      assert c.damage == 42
      assert c.damage_hits == 2
      assert c.kills == 1
      assert c.deaths == 1
      assert c.quests_completed == 1
      assert c.loot_drops == 3
      assert c.mail_sent == 5
      assert c.chat_lines == 1
      assert c.duels == 1
      assert c.script_errors == 1
      assert c.unhandled_effects == 1
    end

    test "samples go into a history and counter rates are differences" do
      # The store takes a sample of its own on a timer, and one may fall before, between or after the test's own
      # two. A sample is keyed by its millisecond, so each of these waits a few ms to stand apart from the next.
      periodic = fn ->
        _ = Store.sample_now()
        Process.sleep(5)
      end

      periodic.()
      first = Store.sample_now()
      assert %{counters: %{logins: 0}, zones: [], vm: %{processes: p}} = first
      assert p > 0

      Process.sleep(20)
      periodic.()
      :telemetry.execute([:bezgelor, :script, :error], %{count: 1}, %{})
      :telemetry.execute([:bezgelor, :script, :error], %{count: 1}, %{})
      second = Store.sample_now()
      Process.sleep(5)
      periodic.()

      # Look for the test's own two samples among the others.
      history = Store.history(10)
      assert first in history and second in history
      from_first = Enum.drop_while(history, &(&1 != first))
      assert second in from_first, "the second sample comes after the first"
      mine = Enum.take(from_first, Enum.find_index(from_first, &(&1 == second)) + 1)
      assert length(mine) >= 3, "the sample between them is in the history"
      assert Store.latest().at >= second.at

      rate = Store.rate_per_minute(mine, :script_errors)
      # 2 errors over (second.at - first.at) ms
      assert_in_delta rate, 2 * 60_000 / (second.at - first.at), 0.001
      assert Store.rate_per_minute([first], :script_errors) == nil
      assert Store.rate_per_minute([], :script_errors) == nil
    end

    test "percentiles of an empty ring are zero" do
      assert Store.percentiles([]) == {0, 0, 0}
      assert Store.percentiles([5]) == {5, 5, 5}
    end
  end

  describe "combat on the event stream (Zone.EventHooks)" do
    test "hits, kills and deaths emit the stream's combat events" do
      import Bezgelor.Events.TestHelpers
      subscribe([:combat_damage_dealt, :combat_damage_taken, :combat_kill, :combat_death])

      cs = Creatures.new(1)
      {{:ok, cguid}, cs} = Creatures.spawn(cs, 2, {10.0, 10.0, 10.0})

      state = %{
        zone_id: 1,
        instance_id: 1,
        zone_creatures: cs,
        player_info: %{100 => %{character: %{id: 42}}, 101 => %{character: %{id: 43}}}
      }

      alias BezgelorWorld.Zone.EventHooks
      EventHooks.creature_damaged(state, 100, cguid, 7)
      assert_received {:event, :combat_damage_dealt, %{character_id: 42, amount: 7, zone_id: 1, target_type: :creature}}

      # A creature's hit is not damage dealt by a player.
      EventHooks.creature_damaged(state, cguid, cguid, 7)
      refute_received {:event, :combat_damage_dealt, _}

      EventHooks.killed(state, 100, [100, 101], %{creature_id: 2, level: 3, faction: 281})
      assert_received {:event, :combat_kill, %{character_id: 42, participant_character_ids: [42, 43], creature_id: 2}}

      EventHooks.player_damaged(state, 100, cguid, 30)
      assert_received {:event, :combat_damage_taken, %{character_id: 42, amount: 30, source_type: :creature, spell4_id: nil}}

      # (with the spell that did it, when one did)
      EventHooks.player_damaged(state, 100, cguid, 30, 36_864)
      assert_received {:event, :combat_damage_taken, %{amount: 30, spell4_id: 36_864}}

      EventHooks.died(state, 100, cguid)
      assert_received {:event, :combat_death, %{character_id: 42, killer_type: :creature}}
    end
  end

  describe "Alerts" do
    @settings [
      zone_tick_p95_ms: 100,
      zone_tick_min_samples: 20,
      zone_stalled_ms: 5_000,
      script_errors_per_min: 5
    ]

    defp zone(overrides) do
      Map.merge(
        %{zone_id: 1, instance_id: 1, samples: 100, p50_ms: 5.0, p95_ms: 10.0, max_ms: 20.0, age_ms: 100},
        Map.new(overrides)
      )
    end

    test "a healthy zone raises nothing" do
      assert Alerts.evaluate([zone([])], [], @settings) == []
    end

    test "a slow tick p95 raises a warning" do
      assert [%{rule: :zone_tick_p95, severity: :warning, id: {:zone_tick_p95, 1, 1}} = alert] =
               Alerts.evaluate([zone(p95_ms: 140.0)], [], @settings)

      assert alert.message =~ "zone 1/1"
      assert alert.message =~ "140.0 ms"
      assert alert.threshold == 100
    end

    test "the lateness and queue rules have designed defaults" do
      s = Alerts.settings()
      assert s[:zone_tick_lateness_p95_ms] == 50
      assert s[:zone_tick_lateness_max_ms] == 250
      assert s[:zone_queue_len] == 100
      assert s[:zone_queue_clear_len] == 50
    end

    @lateness_settings @settings ++
                         [
                           zone_tick_lateness_p95_ms: 50,
                           zone_tick_lateness_max_ms: 250,
                           zone_queue_len: 100,
                           zone_queue_clear_len: 50
                         ]

    test "a late tick p95 raises a warning; at or under the threshold it clears" do
      late = zone(lateness_p95_ms: 80.0, lateness_max_ms: 120.0, lateness_samples: 100)

      assert [%{rule: :zone_tick_lateness, severity: :warning, id: {:zone_tick_lateness, 1, 1}} = alert] =
               Alerts.evaluate([late], [], @lateness_settings)

      assert alert.message =~ "zone 1/1"
      assert alert.message =~ "80.0 ms"
      assert alert.threshold == 50

      assert Alerts.evaluate([%{late | lateness_p95_ms: 50.0}], [], @lateness_settings) == []
      assert Alerts.evaluate([%{late | lateness_p95_ms: 10.0}], [], @lateness_settings) == []
      # Too few lateness samples (a zone that only ever got the old message) raise nothing.
      assert Alerts.evaluate([%{late | lateness_samples: 5}], [], @lateness_settings) == []
    end

    test "a tick that started a whole period late raises a warning" do
      missed = zone(lateness_p95_ms: 10.0, lateness_max_ms: 310.0, lateness_samples: 100)

      assert [%{rule: :zone_tick_missed, severity: :warning, id: {:zone_tick_missed, 1, 1}} = alert] =
               Alerts.evaluate([missed], [], @lateness_settings)

      assert alert.message =~ "310.0 ms"
      assert alert.threshold == 250
      assert Alerts.evaluate([%{missed | lateness_max_ms: 250.0}], [], @lateness_settings) == []
    end

    test "a long zone message queue raises over 100 and clears under 50 (hysteresis)" do
      assert [%{rule: :zone_queue, severity: :warning, id: {:zone_queue, 1, 1} = id} = alert] =
               Alerts.evaluate([zone(queue_len: 296)], [], @lateness_settings)

      assert alert.message =~ "296"
      assert alert.threshold == 100

      # Not active yet: at or under 100 does not raise.
      assert Alerts.evaluate([zone(queue_len: 100)], [], @lateness_settings) == []
      assert Alerts.evaluate([zone(queue_len: 70)], [], @lateness_settings) == []

      # Active: it keeps firing down to 50, and clears under 50.
      active = MapSet.new([id])
      assert [%{rule: :zone_queue}] = Alerts.evaluate([zone(queue_len: 70)], [], @lateness_settings, active)
      assert [%{rule: :zone_queue}] = Alerts.evaluate([zone(queue_len: 50)], [], @lateness_settings, active)
      assert Alerts.evaluate([zone(queue_len: 49)], [], @lateness_settings, active) == []
    end

    test "too few tick samples do not raise" do
      assert Alerts.evaluate([zone(p95_ms: 500.0, samples: 5)], [], @settings) == []
    end

    test "a stalled zone is critical" do
      assert [%{rule: :zone_stalled, severity: :critical}] =
               Alerts.evaluate([zone(age_ms: 9_000)], [], @settings)
    end

    test "script errors per minute over the threshold" do
      history = [
        %{at: 0, counters: %{script_errors: 0}},
        %{at: 60_000, counters: %{script_errors: 9}}
      ]

      assert [%{rule: :script_errors, id: :script_errors, value: 9.0}] = Alerts.evaluate([], history, @settings)

      calm = [%{at: 0, counters: %{script_errors: 0}}, %{at: 60_000, counters: %{script_errors: 5}}]
      assert Alerts.evaluate([], calm, @settings) == []
    end

    defp writes(overrides) do
      Map.merge(
        %{queued: 0, oldest_ms: 0, lag: %{samples: 0, p95_ms: 0, max_ms: 0}, recent_drops: []},
        Map.new(overrides)
      )
    end

    @write_settings [write_behind_lag_ms: 5_000, write_behind_drop_window_ms: 600_000]

    test "saving player progress: quiet when the queue keeps up" do
      quiet = writes(queued: 3, oldest_ms: 400)
      assert Alerts.write_behind_alerts(quiet, DateTime.utc_now(), @write_settings) == []
    end

    test "saving player progress lags: the oldest queued write or the p95 lag over the threshold" do
      now = DateTime.utc_now()

      old = writes(queued: 40, oldest_ms: 6_200)

      assert [%{rule: :write_behind_lag, severity: :warning, value: 6_200} = alert] =
               Alerts.write_behind_alerts(old, now, @write_settings)

      assert alert.threshold == 5_000
      assert alert.message =~ "oldest queued write 6200 ms"

      lagging = writes(lag: %{samples: 100, p95_ms: 7_000, max_ms: 9_000})

      assert [%{rule: :write_behind_lag, value: 7_000}] =
               Alerts.write_behind_alerts(lagging, now, @write_settings)
    end

    test "a dropped write raises a warning for the window, then clears" do
      now = DateTime.utc_now()

      drop = %{
        at: DateTime.add(now, -120, :second),
        character_id: 42,
        what: "inventory (2 changes)",
        tag: :inventory,
        reason: ":disk_full"
      }

      assert [%{rule: :write_behind_dropped, severity: :warning, value: 1} = alert] =
               Alerts.write_behind_alerts(writes(recent_drops: [drop]), now, @write_settings)

      assert alert.message =~ "1 dropped write(s) in the last 10 minutes"
      assert alert.message =~ "inventory (2 changes) for character 42: :disk_full"

      later = DateTime.add(now, 600, :second)
      assert [] = Alerts.write_behind_alerts(writes(recent_drops: [drop]), later, @write_settings)
    end

    test "check_now/0 raises once per episode, logs a warning and clears" do
      # Alerts raised by earlier tests stay active until the next check; clear their sources,
      # then let a check retire them, so this test starts from none. A session's test leaves the
      # saves of its logout queued; without its database connection each is tried for 3 s, then
      # dropped, and two in a row pass the 5 s of the lag alert. Wait for the queue to empty.
      BezgelorDb.WriteBehind.flush_all()
      Store.reset()
      BezgelorDb.WriteBehind.Stats.reset()
      BezgelorWorld.Telemetry.Abuse.reset()
      Alerts.check_now()
      assert [] = Alerts.active()

      for _ <- 1..30 do
        :telemetry.execute(
          [:bezgelor, :zone, :tick, :stop],
          %{duration: System.convert_time_unit(400, :millisecond, :native)},
          %{zone_id: 424_242, instance_id: 1}
        )
      end

      # The zone must be a running instance for its alerts to count.
      {:ok, _} = InstanceSupervisor.start_instance(424_242, 1, %{id: 424_242, name: "Alert Zone"})
      on_exit(fn -> InstanceSupervisor.stop_instance(424_242, 1) end)

      test = self()
      id = "alert-raised-#{System.unique_integer([:positive])}"

      :telemetry.attach(id, [:bezgelor, :alert, :raised], fn _, _, meta, _ -> send(test, {:raised, meta}) end, nil)
      on_exit(fn -> :telemetry.detach(id) end)

      log =
        ExUnit.CaptureLog.capture_log([level: :warning], fn ->
          assert [%{rule: :zone_tick_p95}] = Alerts.check_now()
          # The second check is the same episode.
          assert [%{rule: :zone_tick_p95}] = Alerts.check_now()
        end)

      assert [%{rule: :zone_tick_p95, id: {:zone_tick_p95, 424_242, 1}}] = Alerts.active()
      assert log =~ "[Alert] zone 424242/1"
      assert length(String.split(log, "[Alert] zone 424242/1")) == 2
      assert_received {:raised, %{rule: :zone_tick_p95}}
      refute_received {:raised, _}

      Store.reset()
      assert [] = Alerts.check_now()
      assert [] = Alerts.active()
    end
  end
end
