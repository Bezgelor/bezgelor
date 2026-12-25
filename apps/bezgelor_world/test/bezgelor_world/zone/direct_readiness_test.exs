defmodule BezgelorWorld.Zone.DirectReadinessTest do
  @moduledoc """
  A cold world can take longer to load than a direct call may take. Hold the zone
  inside load_spawns and inspect the requests already spending their call budget.
  """
  use ExUnit.Case, async: false
  @moduletag :no_client_data

  import BezgelorWorld.TestHelpers, only: [stop_zone: 1, wait_until: 1]

  alias BezgelorCore.Entity
  alias BezgelorWorld.{ProcessLookup, StartUp}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @world 999_732
  @zone {@world, 1}

  setup do
    StartUp.await_tables(:infinity)
    on_exit(fn -> stop_zone(@world) end)
  end

  defp loading_zone do
    test = self()

    hold = fn ->
      send(test, {:building, self()})
      receive do: (:built -> :ok)
    end

    {:ok, _} = StartUp.start([{:hold, hold}], fn -> :ok end)
    assert_receive {:building, step}, 5_000

    on_exit(fn ->
      send(step, :built)
      StartUp.await_tables()
    end)

    {:ok, zone} = InstanceSupervisor.start_instance(@world, 1)
    {zone, step}
  end

  # Wait until each caller has sent its first request. On a loading zone only
  # readiness requests may be queued, even if loading takes more than 10 s.
  defp requests(zone, tasks) do
    callers = Enum.map(tasks, & &1.pid)

    queued = fn ->
      {:messages, messages} = Process.info(zone, :messages)
      for {:"$gen_call", {pid, _}, request} <- messages, pid in callers, do: request
    end

    wait_until(fn -> length(queued.()) == length(callers) end)
    queued.()
  end

  test "range and info calls start only after the zone has loaded" do
    {zone, step} = loading_zone()

    tasks = [
      Task.async(fn -> Instance.creatures_in_range(@zone, {0.0, 0.0, 0.0}, 10.0) end),
      Task.async(fn -> Instance.info(@zone) end),
      Task.async(fn -> Instance.info(zone) end)
    ]

    pending = requests(zone, tasks)
    send(step, :built)
    assert [[], %{zone_id: @world}, %{zone_id: @world}] = Task.await_many(tasks, 10_000)
    refute :info in pending
    refute Enum.any?(pending, &match?({:creatures_in_range, _, _, _}, &1))
  end

  test "a creature spawn waits for readiness before starting its call budget" do
    {zone, step} = loading_zone()
    task = Task.async(fn -> Instance.spawn_creature(@zone, 1, {0.0, 0.0, 0.0}) end)
    pending = requests(zone, [task])
    send(step, :built)

    assert {:ok, guid} = Task.await(task, 10_000)
    assert is_integer(guid)
    assert pending == [:await_loaded]
  end

  test "a failed load releases both entry callers without entering the replacement" do
    {zone, step} = loading_zone()
    player = %Entity{type: :player, guid: 1}
    connection = self()

    tasks = [
      Task.async(fn -> catch_exit(Instance.enter(@zone, player, %{}, connection)) end),
      Task.async(fn -> catch_exit(Instance.enter(@zone, player, %{}, connection, %{})) end)
    ]

    pending = requests(zone, tasks)
    Process.exit(zone, :kill)
    assert [{:killed, _}, {:killed, _}] = Task.await_many(tasks)

    wait_until(fn ->
      pid = ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, @zone)
      is_pid(pid) and pid != zone
    end)

    assert {:noproc, _} = catch_exit(Instance.info(zone))
    send(step, :built)
    assert %{player_count: 0} = Instance.info(@zone)
    refute Enum.any?(pending, &(is_tuple(&1) and elem(&1, 0) == :enter))
  end

  test "a late caller gets no fresh wait for a stalled load" do
    assert {:noproc, _} = catch_exit(Instance.info(@zone))
    expired = {:loading, System.monotonic_time(:millisecond) - 1}
    {:ok, _} = Registry.register(BezgelorWorld.ZoneRegistry, @zone, expired)

    try do
      caller = Task.async(fn -> catch_exit(Instance.info(@zone)) end)
      assert {:timeout, {GenServer, :call, [_, :await_loaded, 0]}} = Task.await(caller)
      refute_received {:"$gen_call", _, :info}
    after
      Registry.unregister(BezgelorWorld.ZoneRegistry, @zone)
    end
  end

  test "a waiting caller leaves a loaded world available" do
    other = @world + 1
    on_exit(fn -> stop_zone(other) end)
    {:ok, ready} = InstanceSupervisor.start_instance(other, 1)
    assert %{zone_id: ^other} = Instance.info(ready)

    {zone, step} = loading_zone()
    caller = Task.async(fn -> Instance.info(zone) end)
    assert requests(zone, [caller]) == [:await_loaded]
    assert %{zone_id: ^other} = Instance.info({other, 1})
    send(step, :built)
    assert %{zone_id: @world} = Task.await(caller)
  end

  test "an already loaded zone gets the ordinary call straight away" do
    {:ok, zone} = InstanceSupervisor.start_instance(@world, 1)
    assert %{zone_id: @world} = Instance.info(zone)
    :ok = :sys.suspend(zone)
    task = Task.async(fn -> Instance.info(zone) end)

    try do
      assert requests(zone, [task]) == [:info]
    after
      :sys.resume(zone)
    end

    assert %{zone_id: @world} = Task.await(task)
  end
end
