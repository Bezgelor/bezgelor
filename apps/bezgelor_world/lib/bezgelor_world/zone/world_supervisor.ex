defmodule BezgelorWorld.Zone.WorldSupervisor do
  @moduledoc """
  The zone instances of one world (`BezgelorWorld.Zone.Instance`): the open
  world's instance 1, or a dungeon's, expedition's or raid's instances, one per
  group or player (`BezgelorWorld.Instances`).

  One per running world, started on demand under
  `BezgelorWorld.Zone.InstanceSupervisor` and registered in
  `BezgelorWorld.WorldRegistry` by world id. It is the failure domain of a
  world: an instance that keeps crashing takes down its world's supervisor
  (and that world's other instances), never another world. A raid's instance is
  not started again here (`InstanceSupervisor.start_instance/3`). It is `:temporary`:
  the next entry starts it again. It stops itself when its last instance stops
  (`InstanceSupervisor.stop_instance/2`), so an instanced world that nobody is
  in leaves no process behind.
  """

  use DynamicSupervisor

  @registry BezgelorWorld.WorldRegistry

  @doc false
  def child_spec(world_id) do
    %{
      id: {__MODULE__, world_id},
      start: {__MODULE__, :start_link, [world_id]},
      type: :supervisor,
      restart: :temporary
    }
  end

  @doc "Start the supervisor of `world_id`."
  def start_link(world_id),
    do: DynamicSupervisor.start_link(__MODULE__, world_id, name: via(world_id))

  @doc "The supervisor of `world_id` if it runs, else nil."
  @spec whereis(non_neg_integer()) :: pid() | nil
  def whereis(world_id) do
    case Registry.lookup(@registry, world_id) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  @doc "Running world supervisors: `[{world_id, pid}]`."
  @spec list() :: [{non_neg_integer(), pid()}]
  def list, do: Registry.select(@registry, [{{:"$1", :"$2", :_}, [], [{{:"$1", :"$2"}}]}])

  defp via(world_id), do: {:via, Registry, {@registry, world_id}}

  @impl true
  def init(_world_id), do: DynamicSupervisor.init(strategy: :one_for_one, max_restarts: 3, max_seconds: 5)
end
