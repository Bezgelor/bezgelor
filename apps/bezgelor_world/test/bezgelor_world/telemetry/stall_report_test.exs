defmodule BezgelorWorld.Telemetry.StallReportTest do
  @moduledoc """
  What the server logs about a zone that stands still: two looks at its process, with function names and numbers
  and nothing about a player. The zones here are plain processes under a zone's name in the registry.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  import ExUnit.CaptureLog

  alias BezgelorWorld.Telemetry.{Alerts, StallReport, Store}

  @secret "Mirabel of Thayd"
  # The kind of the messages the zone holds, a word no other process logs.
  @kind :whisper_in_thayd

  # Zone ids no world has, one per test.
  defp zone_id, do: 900_000 + System.unique_integer([:positive])

  # A process under the zone's name in the registry that runs `fun`.
  defp stand_in(zone_id, fun) do
    test = self()

    pid =
      spawn_link(fn ->
        {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, {zone_id, 1}, 0)
        send(test, {:registered, self()})
        fun.()
      end)

    assert_receive {:registered, ^pid}, 5_000

    on_exit(fn -> Process.exit(pid, :kill) end)
    pid
  end

  # Wait until the process has scanned its messages and waits, or runs `function`.
  defp until(pid, ready?, left \\ 500) do
    cond do
      ready?.(Process.info(pid, [:status, :current_function])) ->
        :ok

      left == 0 ->
        flunk(
          "the stand-in never got there: #{inspect(Process.info(pid, [:status, :current_function]))}"
        )

      true ->
        Process.sleep(10) && until(pid, ready?, left - 1)
    end
  end

  defp waits?(info), do: info[:status] == :waiting
  defp spins?(info), do: match?({__MODULE__, :spin, 1}, info[:current_function])

  def wait_with(name) do
    receive do
      {:never, ^name} -> name
    end
  end

  def spin(n), do: spin(n + 1)

  # The report on the zone, and the log of its whole life.
  defp report(zone_id, opts) do
    capture_log(fn ->
      ref = Process.monitor(StallReport.start(zone_id, 1, opts))
      assert_receive {:DOWN, ^ref, :process, _, :normal}, 10_000
    end)
  end

  defp looks(log), do: log |> String.split("\n") |> Enum.filter(&(&1 =~ "[ZoneStall]"))

  defp reductions(line) do
    [_, n] = Regex.run(~r/reductions (\d+)/, line)
    String.to_integer(n)
  end

  test "a zone that waits: two looks name the function it waits in, and hold no argument and no message" do
    zone = zone_id()
    pid = stand_in(zone, fn -> wait_with(@secret) end)
    for _ <- 1..3, do: send(pid, {@kind, @secret})
    until(pid, &waits?/1)

    log = report(zone, between_ms: 50)

    assert [first, second] = looks(log)
    assert first =~ "zone #{zone}/1, look 1 of 2: waiting in"
    assert second =~ "look 2 of 2: waiting in"
    assert first =~ "StallReportTest.wait_with/1"
    assert first =~ "queue 3,"
    assert first =~ ~r/heap \d+ words \(old \d+\)/
    assert reductions(second) - reductions(first) < 10_000
    refute log =~ "Mirabel"
    refute log =~ to_string(@kind)
  end

  test "a zone in a loop: the reductions rise between the looks, and the stack names the loop" do
    zone = zone_id()
    zone |> stand_in(fn -> spin(0) end) |> until(&spins?/1)

    assert [first, second] = zone |> report(between_ms: 200) |> looks()
    assert first =~ "look 1 of 2: running in"
    assert first =~ "StallReportTest.spin/1"
    assert reductions(second) - reductions(first) > 10_000
  end

  test "a look that gets no answer is given up at its limit, its reader is stopped, and the report ends" do
    zone = zone_id()
    pid = stand_in(zone, fn -> wait_with(@secret) end)
    test = self()

    read = fn asked ->
      send(test, {:reader, self(), asked})
      Process.sleep(:infinity)
    end

    assert [first, second] = zone |> report(between_ms: 0, limit_ms: 500, read: read) |> looks()
    assert first =~ "look 1 of 2: the process gave no answer in 500 ms"
    assert second =~ "look 2 of 2: the process gave no answer in 500 ms"

    for _ <- 1..2 do
      assert_received {:reader, reader, ^pid}
      ref = Process.monitor(reader)
      assert_receive {:DOWN, ^ref, :process, ^reader, _}, 5_000
    end

    assert Process.alive?(pid)
  end

  test "a zone whose process has ended" do
    assert [line] = zone_id() |> report([]) |> looks()
    assert line =~ "its process has ended"
    assert StallReport.describe(nil, 2_000) == "its process has ended"
  end

  test "a frame with the arguments in the arity's place keeps only their number" do
    stack = [
      {String, :upcase, [@secret, :default], []},
      {Enum, :map, 2, [file: ~c"lib/enum.ex", line: 7]}
    ]

    info = [
      status: :running,
      current_function: {Kernel, :hd, 1},
      current_stacktrace: stack,
      message_queue_len: 0,
      reductions: 1,
      garbage_collection: [minor_gcs: 0],
      garbage_collection_info: [old_heap_size: 0],
      total_heap_size: 1
    ]

    text = StallReport.describe(info, 2_000)
    assert text =~ "stack: String.upcase/2 < Enum.map/2 (enum.ex:7)"
    refute text =~ "Mirabel"
  end

  describe "when a report is due" do
    test "once per zone in 10 minutes, and only for a stalled zone" do
      ids = [{:zone_stalled, 22, 1}, {:zone_queue, 51, 1}, :script_errors]

      assert {[{22, 1}], 0, last} = Alerts.stall_reports_due(ids, %{}, 1_000)
      assert {[], 0, ^last} = Alerts.stall_reports_due(ids, last, 600_999)

      assert {[{22, 2}], 0, both} =
               Alerts.stall_reports_due([{:zone_stalled, 22, 2}], last, 2_000)

      assert Map.keys(both) == [{22, 1}, {22, 2}]
      assert {[{22, 1}], 0, again} = Alerts.stall_reports_due(ids, last, 601_000)
      assert again == %{{22, 1} => 601_000}
    end

    test "at most 20 zones per check, and the others are counted" do
      ids = for n <- 1..50, do: {:zone_stalled, n, 1}
      assert {due, 30, last} = Alerts.stall_reports_due(ids, %{}, 0)
      assert length(due) == 20
      assert map_size(last) == 20
    end
  end

  test "the stall alarm itself starts the report, once" do
    zone = zone_id()
    before = Application.get_env(:bezgelor_world, :alerts)

    # The alarm is raised and cleared by its threshold, so nothing here depends on how fast the machine is.
    stalled_after = fn ms ->
      Application.put_env(
        :bezgelor_world,
        :alerts,
        Keyword.put(before || [], :zone_stalled_ms, ms)
      )

      Alerts.check_now()
    end

    on_exit(fn ->
      if before,
        do: Application.put_env(:bezgelor_world, :alerts, before),
        else: Application.delete_env(:bezgelor_world, :alerts)

      Store.reset()
    end)

    # Other zones and their statistics go, so this zone is not one of the last under the limit per check.
    BezgelorWorld.TestHelpers.stop_all_instances()
    Store.reset()
    zone |> stand_in(fn -> wait_with(@secret) end) |> until(&waits?/1)

    tick = %{zone_id: zone, instance_id: 1, players: 1, creatures: 0, queue_len: 0}
    :telemetry.execute([:bezgelor, :zone, :tick, :stop], %{duration: 1_000}, tick)

    log =
      capture_log(fn ->
        stalled_after.(-1)
        stalled_after.(3_600_000)
        # Raised a second time, but not reported a second time.
        stalled_after.(-1)
        Process.sleep(4_000)
      end)

    mine = log |> String.split("\n") |> Enum.filter(&(&1 =~ "zone #{zone}/1"))
    assert Enum.count(mine, &(&1 =~ "[Alert] zone #{zone}/1: no tick for")) == 2
    assert [first, second] = Enum.filter(mine, &(&1 =~ "[ZoneStall]"))
    assert first =~ "look 1 of 2: waiting in"
    assert second =~ "look 2 of 2: waiting in"
  end
end
