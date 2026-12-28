defmodule BezgelorWorld.StartUpWaitTest do
  @moduledoc """
  The world port is open before the start-up tables are built, so a player can have their zone started while
  they are. That zone waits for the tables instead of building them itself.
  """
  # Not async: every zone that loads waits for the tables of this test.
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.StartUp
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 999_731

  setup do
    # The server's own, should they still be under way.
    StartUp.await_tables()
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
  end

  test "a zone started while the tables are built loads after them" do
    test = self()

    slow = fn ->
      send(test, {:building, self()})
      receive do: (:built -> :ok)
    end

    {:ok, _} = StartUp.start([{:slow, slow}], fn -> send(test, :zones) end)
    assert_receive {:building, step}, 5_000

    {:ok, zone} = InstanceSupervisor.start_instance(@world, 1, %{name: "Early"})
    answer = Task.async(fn -> Instance.info(zone) end)
    refute Task.yield(answer, 500), "the zone loaded before the tables were built"
    refute_received :zones

    send(step, :built)
    assert %{} = Task.await(answer)
    assert_receive :zones, 5_000
  end

  test "twenty logins into one zone meanwhile: one zone, and each table built once" do
    test = self()

    slow = fn ->
      send(test, {:building, self()})
      receive do: (:built -> :ok)
    end

    {:ok, _} = StartUp.start([{:slow, slow}], fn -> :ok end)
    assert_receive {:building, step}, 5_000

    logins =
      for _ <- 1..20 do
        Task.async(fn ->
          {:ok, zone} = InstanceSupervisor.get_or_start_instance(@world, 1)
          send(test, {:started, zone})
          assert %{} = Instance.info(zone)
          zone
        end)
      end

    for _ <- 1..20, do: assert_receive({:started, _}, 5_000)
    send(step, :built)
    assert [_one] = logins |> Task.await_many(10_000) |> Enum.uniq()
    refute_received {:building, _}
  end

  test "a zone that starts later waits for nothing" do
    # No limit: it would hang here if there were anything to wait for.
    assert StartUp.await_tables(:infinity) == :ok
  end

  test "tables that take too long: the zone stops waiting and the log says so" do
    test = self()

    hangs = fn ->
      send(test, {:building, self()})
      Process.sleep(:infinity)
    end

    {:ok, _} = StartUp.start([{:hangs, hangs}], fn -> send(test, :zones) end)
    assert_receive {:building, step}, 5_000

    log = ExUnit.CaptureLog.capture_log(fn -> assert StartUp.await_tables(50) == :timeout end)
    assert log =~ "not built within 50 ms"

    ExUnit.CaptureLog.capture_log(fn ->
      Process.exit(step, :kill)
      assert_receive :zones, 5_000
    end)
  end

  test "a table that fails does not keep a zone waiting" do
    ExUnit.CaptureLog.capture_log(fn ->
      {:ok, _} = StartUp.start([{:broken, fn -> raise "no such table" end}], fn -> :ok end)
      {:ok, zone} = InstanceSupervisor.start_instance(@world, 1, %{name: "Early"})
      assert %{} = Instance.info(zone)
    end)
  end
end
