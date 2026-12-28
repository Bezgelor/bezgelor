defmodule BezgelorWorld.Telemetry.SysMonitorTest do
  @moduledoc """
  The VM's long garbage collections and scheduler stalls are named, with the zone they belong to,
  so one shared stall can be told from one zone's own collection.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import BezgelorWorld.TestHelpers, only: [flush_collections: 0, wait_until: 1]
  import ExUnit.CaptureLog

  alias BezgelorWorld.Telemetry.SysMonitor

  describe "monitor_options/1" do
    test "only the events with a threshold" do
      assert SysMonitor.monitor_options(
               long_gc_ms: 100,
               long_schedule_ms: 50,
               large_heap_words: nil
             ) ==
               [long_gc: 100, long_schedule: 50]

      assert SysMonitor.monitor_options(long_gc_ms: 0, long_schedule_ms: nil, large_heap_words: 9) ==
               [large_heap: 9]

      assert SysMonitor.monitor_options(
               long_gc_ms: nil,
               long_schedule_ms: nil,
               large_heap_words: nil
             ) == []
    end

    test "collections are told from the lower of the two thresholds" do
      assert SysMonitor.monitor_options(long_gc_ms: 100, count_gc_ms: 10) == [long_gc: 10]
      assert SysMonitor.monitor_options(long_gc_ms: 5, count_gc_ms: 10) == [long_gc: 5]
      assert SysMonitor.monitor_options(long_gc_ms: nil, count_gc_ms: 10) == [long_gc: 10]
      assert SysMonitor.monitor_options(long_gc_ms: 100, count_gc_ms: 0) == [long_gc: 100]
    end
  end

  describe "describe/1" do
    test "a zone instance is named by its zone" do
      parent = self()

      pid =
        spawn_link(fn ->
          {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {51, 4242}, nil)
          send(parent, :registered)
          Process.sleep(:infinity)
        end)

      assert_receive :registered
      assert SysMonitor.describe(pid) == "zone 51/4242"
    end

    test "another process by its registered name, else its initial call" do
      assert SysMonitor.describe(Process.whereis(BezgelorWorld.Telemetry)) =~
               "BezgelorWorld.Telemetry"

      pid = spawn_link(fn -> Process.sleep(:infinity) end)
      assert SysMonitor.describe(pid) =~ "erlang"
    end
  end

  describe "the monitor" do
    @tag timeout: 60_000
    test "a collection past the threshold is logged with its zone and sent as telemetry" do
      parent = self()
      handler = "sys-monitor-test-#{System.unique_integer([:positive])}"

      :telemetry.attach(
        handler,
        [:bezgelor, :sysmon, :long_gc],
        fn _event, measurements, metadata, _ ->
          send(parent, {:long_gc, measurements, metadata})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      # The monitor is one per node: take it for this test, and give it back after.
      previous = :erlang.system_monitor()
      on_exit(fn -> restore(previous) end)

      {:ok, monitor} =
        SysMonitor.start_link(
          name: :sys_monitor_test,
          enabled: true,
          long_gc_ms: 5,
          long_schedule_ms: nil,
          large_heap_words: nil
        )

      zone =
        spawn_link(fn ->
          {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {51, 4243}, nil)
          # A heap of several million words with live data, so a full sweep copies it.
          data = for i <- 1..3_000_000, do: {i, i}
          send(parent, :ready)

          receive do
            :sweep ->
              :erlang.garbage_collect()
              send(parent, {:swept, length(data)})
          end

          Process.sleep(:infinity)
        end)

      assert_receive :ready, 30_000

      log =
        capture_log(fn ->
          for _ <- 1..5, do: :erlang.garbage_collect(zone)

          assert_receive {:long_gc, %{duration_ms: ms, heap_words: words},
                          %{name: "zone 51/4243"}},
                         10_000

          assert ms >= 5
          assert words > 0
        end)

      assert log =~ "[SysMon] long_gc zone 51/4243:"
      GenServer.stop(monitor)
    end

    @tag timeout: 60_000
    test "collections too short for a line are counted for their process, full and small ones apart" do
      parent = self()
      previous = :erlang.system_monitor()
      on_exit(fn -> restore(previous) end)
      assert SysMonitor.collections(self()) == nil

      {:ok, monitor} =
        SysMonitor.start_link(
          name: :sys_monitor_test,
          enabled: true,
          long_gc_ms: 60_000,
          count_gc_ms: 1,
          long_schedule_ms: nil
        )

      busy =
        spawn(fn ->
          data = for i <- 1..3_000_000, do: {i, i}
          send(parent, :ready)
          collect(parent, data)
        end)

      assert_receive :ready, 30_000
      # The list was built with collections of its own: count from here.
      flush_collections()
      {full, full_ms, small, _} = SysMonitor.collections(busy)

      log =
        capture_log(fn ->
          for _ <- 1..3 do
            send(busy, {:collect, :major})
            assert_receive :collected, 10_000
          end

          flush_collections()
        end)

      assert {full_now, full_ms_now, ^small, _} = SysMonitor.collections(busy)
      assert full_now == full + 3
      assert full_ms_now >= full_ms + 3
      refute log =~ "[SysMon]"

      # After a full collection the next small one moves the whole list into the old heap.
      send(busy, {:collect, :minor})
      assert_receive :collected, 10_000
      flush_collections()
      assert {^full_now, _, small_now, small_ms} = SysMonitor.collections(busy)
      assert small_now == small + 1 and small_ms >= 1

      assert SysMonitor.collections(self()) == {0, 0, 0, 0}

      # A process that is gone is forgotten.
      ref = Process.monitor(busy)
      Process.exit(busy, :kill)
      assert_receive {:DOWN, ^ref, :process, _, _}
      wait_until(fn -> SysMonitor.collections(busy) == {0, 0, 0, 0} end)
      GenServer.stop(monitor)
    end

    test "a monitor that is told of no collections says that nobody counts" do
      previous = :erlang.system_monitor()
      on_exit(fn -> restore(previous) end)

      {:ok, monitor} =
        SysMonitor.start_link(
          name: :sys_monitor_test,
          enabled: true,
          long_gc_ms: nil,
          count_gc_ms: nil,
          long_schedule_ms: 60_000
        )

      assert SysMonitor.collections(self()) == nil
      GenServer.stop(monitor)
    end

    test "a monitor that was running before it counted says that nobody counts, not that there was nothing" do
      info = [timeout: 150, heap_size: 1, old_heap_size: 1, old_heap_block_size: 0]
      state = %{previous: :undefined}

      log =
        capture_log(fn ->
          assert SysMonitor.handle_info({:monitor, self(), :long_gc, info}, state) ==
                   {:noreply, state}
        end)

      assert log =~ "[SysMon] long_gc"
      assert SysMonitor.collections(self()) == nil
    end
  end

  # Keeps its large list alive and collects its garbage when told to.
  defp collect(parent, data) do
    receive do
      {:collect, type} ->
        :erlang.garbage_collect(self(), type: type)
        send(parent, :collected)
        collect(parent, data)

      :length ->
        length(data)
    end
  end

  defp restore({pid, options}) when is_pid(pid), do: :erlang.system_monitor(pid, options)
  defp restore(_none), do: :erlang.system_monitor(:undefined)
end
