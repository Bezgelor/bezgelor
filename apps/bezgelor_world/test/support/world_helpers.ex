defmodule BezgelorWorld.TestHelpers do
  @moduledoc """
  Helpers for tests that start zone instances.

  Zone instances live in a global registry under a global supervisor, so a test that
  asserts on "all running instances" must start from a known state: `stop_all_instances/0`
  ends every instance the instance manager lists, stops every zone and waits until the registry
  shows none. An earlier test's sessions can leave either behind. (Stopping an instance
  is synchronous, but the registry drops the dead process's entry a moment later; a
  test reading it straight away saw the stale entry.)
  """

  import ExUnit.Assertions, only: [flunk: 1]

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @doc "Ends every instance and stops every zone, and waits until no zone is registered."
  @spec stop_all_instances() :: :ok
  def stop_all_instances do
    # First out of the instance manager's list (`Instances.list/0`), which outlives the zone's process.
    for %{key: key} <- Instances.list(), do: Instances.force_reset(key)

    for {zone_id, instance_id, pid} <- InstanceSupervisor.list_instances(), Process.alive?(pid) do
      ref = Process.monitor(pid)
      InstanceSupervisor.stop_instance(zone_id, instance_id)

      receive do
        {:DOWN, ^ref, :process, ^pid, _reason} -> :ok
      after
        5_000 -> flunk("zone instance #{zone_id}/#{instance_id} did not stop")
      end
    end

    wait_until(fn -> InstanceSupervisor.list_instances() == [] end)
  end

  @doc """
  For this test the creatures only swing: none has an ability, so none knocks the player down in the middle of a
  cast (the server rightly refuses a press then, cast result 158). A creature keeps the abilities it had at its first
  fight, so those of a `zone` that an earlier test left running are cleared too. Call it before the player is in the
  zone.
  """
  @spec creatures_only_swing({non_neg_integer(), non_neg_integer()}) :: :ok
  def creatures_only_swing({world_id, instance_id} = zone) do
    BezgelorData.CreatureAbilities.put_index(%{})
    ExUnit.Callbacks.on_exit(fn -> BezgelorData.CreatureAbilities.reload() end)

    if Enum.any?(InstanceSupervisor.list_instances(), &match?({^world_id, ^instance_id, _}, &1)) do
      for c <- Instance.creatures_in_range(zone, {0.0, 0.0, 0.0}, 100_000.0, true), is_map_key(c, :profile) do
        Instance.update_creature(zone, c.entity.guid, &Map.delete(&1, :profile))
      end
    end

    :ok
  end

  @doc """
  Stops the zone `instance_id` of `world_id` if one is running, and waits until it is gone. Starting a zone
  that already runs returns the running one, with whatever an earlier test left in it: a test that plays in a
  world under its usual instance id calls this first.
  """
  @spec stop_zone(non_neg_integer(), non_neg_integer()) :: :ok
  def stop_zone(world_id, instance_id \\ 1) do
    running? = fn ->
      Enum.any?(InstanceSupervisor.list_instances(), fn {world, instance, _pid} ->
        {world, instance} == {world_id, instance_id}
      end)
    end

    if running?.(), do: InstanceSupervisor.stop_instance(world_id, instance_id)
    wait_until(fn -> not running?.() end)
  end

  @doc """
  Polls `fun` until it returns true (default 2 s, every 10 ms); flunks otherwise.
  Use it for state that settles asynchronously instead of sleeping a fixed time.
  """
  @spec wait_until((-> boolean()), non_neg_integer()) :: :ok
  def wait_until(fun, timeout \\ 2_000) do
    deadline = System.monotonic_time(:millisecond) + timeout
    do_wait(fun, deadline)
  end

  @doc "Does `fun` come true within `timeout` ms? For an assertion with a message of its own (`wait_until/2` flunks)."
  def soon?(fun, timeout \\ 2_000),
    do: soon_by?(fun, System.monotonic_time(:millisecond) + timeout)

  defp soon_by?(fun, deadline) do
    cond do
      fun.() ->
        true

      System.monotonic_time(:millisecond) > deadline ->
        false

      true ->
        Process.sleep(20)
        soon_by?(fun, deadline)
    end
  end

  @doc """
  Waits until the running `Telemetry.SysMonitor` has counted every garbage collection there was before this call. The
  VM hands them on in order through a process of its own, so one made here comes after them.
  """
  def flush_collections do
    parent = self()

    {pid, ref} =
      spawn_monitor(fn ->
        list = for i <- 1..2_000_000, do: {i, i}
        :erlang.garbage_collect()
        send(parent, {:kept, length(list)})
        Process.sleep(:infinity)
      end)

    wait_until(
      fn -> BezgelorWorld.Telemetry.SysMonitor.collections(pid) not in [nil, {0, 0, 0, 0}] end,
      30_000
    )

    Process.exit(pid, :kill)
    receive do: ({:DOWN, ^ref, :process, _, _} -> :ok)
  end

  @doc """
  The calling process has `character_id` in a test, and another one selects it: says that it stands by, as a
  connection does (`BezgelorProtocol.EntryHandover`), and keeps all it had, for a test of what a replaced
  connection's late message comes to: nothing. (One that does not answer is ended.)
  """
  @spec stand_by(integer()) :: :ok
  def stand_by(character_id) do
    receive do
      {:stand_down, pid, ^character_id} ->
        send(pid, {:standing_by, self(), character_id, []})
        :ok
    after
      5_000 -> flunk("nobody asked for character #{character_id}")
    end
  end

  defp do_wait(fun, deadline) do
    cond do
      fun.() ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("condition not reached in time")

      true ->
        Process.sleep(10)
        do_wait(fun, deadline)
    end
  end
end
