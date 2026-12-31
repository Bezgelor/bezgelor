defmodule BezgelorWorld.Zone.InstanceSupervisor do
  @moduledoc """
  Dynamic supervisor for zone instances: one `BezgelorWorld.Zone.WorldSupervisor`
  per running world, each supervising that world's instances.

  Instances are keyed `{world_id, instance_id}` in `BezgelorWorld.ZoneRegistry`:
  instance 1 is a world's open-world instance; instanced worlds (dungeons,
  expeditions, raids, ...) get one instance per group or player, numbered by
  `BezgelorWorld.Instances.Manager`. Starting an instance starts its world's
  supervisor first if needed; stopping a world's last instance stops the
  world's supervisor too, so nothing is left behind.

  ## Usage

      # Start a new zone instance
      {:ok, pid} = InstanceSupervisor.start_instance(zone_id, instance_id, zone_data)

      # Stop an instance
      :ok = InstanceSupervisor.stop_instance(zone_id, instance_id)

      # List all instances
      instances = InstanceSupervisor.list_instances()
  """

  use DynamicSupervisor

  alias BezgelorWorld.Zone.{Instance, WorldSupervisor}
  alias BezgelorWorld.ProcessLookup

  require Logger

  def start_link(opts) do
    DynamicSupervisor.start_link(__MODULE__, opts, name: __MODULE__)
  end

  @impl true
  def init(_opts) do
    DynamicSupervisor.init(strategy: :one_for_one)
  end

  @doc """
  Start a new zone instance (`{:ok, pid}` of the running one if it already runs).
  """
  @spec start_instance(non_neg_integer(), non_neg_integer(), map()) ::
          {:ok, pid()} | {:error, term()}
  def start_instance(zone_id, instance_id, zone_data \\ %{}),
    do: start_instance(zone_id, instance_id, zone_data, 5)

  defp start_instance(zone_id, instance_id, zone_data, attempts) do
    child_spec =
      Supervisor.child_spec(
        {Instance, [zone_id: zone_id, instance_id: instance_id, zone_data: zone_data]},
        restart: restart(zone_data)
      )

    with {:ok, world_sup} <- world_supervisor(zone_id) do
      case DynamicSupervisor.start_child(world_sup, child_spec) do
        {:ok, pid} ->
          Logger.info("Started zone instance: zone=#{zone_id} instance=#{instance_id}")
          {:ok, pid}

        {:error, {:already_started, pid}} ->
          Logger.debug("Zone instance already running: zone=#{zone_id} instance=#{instance_id}")
          {:ok, pid}

        {:error, reason} = error ->
          Logger.error("Failed to start zone instance: #{inspect(reason)}")
          error
      end
    end
  catch
    # The world's supervisor stopped (its last instance just stopped) between
    # the lookup and the start: start it again.
    :exit, reason when attempts > 1 ->
      Logger.debug("World supervisor #{zone_id} went away (#{inspect(reason)}); retrying")
      # Its registry entry may outlive it for a moment.
      Process.sleep(20)
      start_instance(zone_id, instance_id, zone_data, attempts - 1)
  end

  # A zone that fails is started again at once, from the data of its first start. Not one with a
  # lockout (a raid): the encounters defeated since are not in that data, so their bosses would stand
  # again, with their loot. It stays down until somebody enters it, and `Instances.Manager` starts it
  # with the encounters defeated by then, as it does a saved one. A dungeon has no lockout and begins
  # anew: nothing but a boss's death opens the door behind him.
  defp restart(%{instance: %{lockout: lockout}}) when lockout not in [nil, :none], do: :temporary
  defp restart(_zone_data), do: :permanent

  defp world_supervisor(world_id) do
    case WorldSupervisor.whereis(world_id) do
      nil ->
        case DynamicSupervisor.start_child(__MODULE__, WorldSupervisor.child_spec(world_id)) do
          {:ok, pid} -> {:ok, pid}
          {:error, {:already_started, pid}} -> {:ok, pid}
          {:error, _} = error -> error
        end

      pid ->
        {:ok, pid}
    end
  end

  @doc """
  Stop a zone instance; its world's supervisor stops with its last instance.
  """
  @spec stop_instance(non_neg_integer(), non_neg_integer()) :: :ok | {:error, :not_found}
  def stop_instance(zone_id, instance_id) do
    with pid when is_pid(pid) <- ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {zone_id, instance_id}),
         world_sup when is_pid(world_sup) <- WorldSupervisor.whereis(zone_id) do
      DynamicSupervisor.terminate_child(world_sup, pid)
      Logger.info("Stopped zone instance: zone=#{zone_id} instance=#{instance_id}")
      Bezgelor.Events.emit(:zone_stopped, %{character_id: nil, world_id: zone_id, instance_id: instance_id, reason: :stopped})
      stop_empty_world(world_sup)
      :ok
    else
      _ ->
        # A raid's zone that failed and was not entered again leaves its world's supervisor.
        stop_empty_world(WorldSupervisor.whereis(zone_id))
        {:error, :not_found}
    end
  catch
    :exit, _ -> {:error, :not_found}
  end

  defp stop_empty_world(nil), do: :ok

  defp stop_empty_world(world_sup) do
    if DynamicSupervisor.count_children(world_sup).active == 0,
      do: DynamicSupervisor.terminate_child(__MODULE__, world_sup)

    :ok
  end

  @doc """
  Get or start a zone instance.

  Returns an existing instance if running, otherwise starts a new one.
  """
  @spec get_or_start_instance(non_neg_integer(), non_neg_integer(), map()) ::
          {:ok, pid()} | {:error, term()}
  def get_or_start_instance(zone_id, instance_id, zone_data \\ %{}) do
    case ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {zone_id, instance_id}) do
      nil -> start_instance(zone_id, instance_id, zone_data)
      pid -> {:ok, pid}
    end
  end

  @doc """
  List all running zone instances.
  """
  @spec list_instances() :: [{non_neg_integer(), non_neg_integer(), pid()}]
  def list_instances do
    ProcessLookup.list_with_meta(BezgelorWorld.ZoneRegistry)
    |> Enum.map(fn {{zone_id, instance_id}, pid, _meta} ->
      {zone_id, instance_id, pid}
    end)
  end

  @doc """
  List instances for a specific zone.
  """
  @spec list_instances_for_zone(non_neg_integer()) :: [{non_neg_integer(), pid()}]
  def list_instances_for_zone(zone_id) do
    list_instances()
    |> Enum.filter(fn {z_id, _i_id, _pid} -> z_id == zone_id end)
    |> Enum.map(fn {_z_id, i_id, pid} -> {i_id, pid} end)
  end

  @doc """
  Get instance count.
  """
  @spec instance_count() :: non_neg_integer()
  def instance_count do
    ProcessLookup.count(BezgelorWorld.ZoneRegistry)
  end

  @doc """
  Find the best instance to join for a zone (load balancing).

  For open world zones, returns the instance with the fewest players
  that isn't at capacity.
  """
  @spec find_best_instance(non_neg_integer(), non_neg_integer()) ::
          {:ok, non_neg_integer()} | {:error, :no_instance}
  def find_best_instance(zone_id, max_players \\ 100) do
    instances = list_instances_for_zone(zone_id)

    case instances do
      [] ->
        {:error, :no_instance}

      _ ->
        # Find instance with lowest player count under capacity
        best =
          instances
          |> Enum.map(fn {instance_id, pid} ->
            info = Instance.info(pid)
            {instance_id, info.player_count}
          end)
          |> Enum.filter(fn {_id, count} -> count < max_players end)
          |> Enum.min_by(fn {_id, count} -> count end, fn -> nil end)

        case best do
          nil -> {:error, :no_instance}
          {instance_id, _count} -> {:ok, instance_id}
        end
    end
  end

  @doc """
  List zone IDs (world_ids) that have at least one player.

  Used for AI optimization to only process creatures in zones with active players.
  Returns a MapSet of zone_ids for O(1) membership checking.
  """
  @spec list_zones_with_players() :: MapSet.t(non_neg_integer())
  def list_zones_with_players do
    # Each instance publishes its player count as its registry value, so this
    # never calls an instance (see Instance.publish_player_count/1).
    BezgelorWorld.ZoneRegistry
    |> ProcessLookup.list_with_meta()
    |> Enum.flat_map(fn
      {{zone_id, _instance_id}, _pid, count} when is_integer(count) and count > 0 -> [zone_id]
      _ -> []
    end)
    |> MapSet.new()
  end
end
