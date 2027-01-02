defmodule BezgelorWorld.Zone.SpawnDefs do
  @moduledoc """
  The spawn definitions of an open world, built once per node and kept in `:persistent_term`,
  so the zones of that world point at one stored list instead of each holding its own copy.

  Why: a zone process keeps every creature's `spawn_def` (position, rotation, stat overrides,
  patrol waypoints) for as long as the creature lives, and the garbage collector copies that
  live data on every collection. A term in `:persistent_term` is never copied by the collector.
  In a large world (Alizar, world 51) the definitions are a large share of the zone's live
  data, and nearly all of it never changes after spawn.

  How it is used (`Zone.Creatures.load_spawns/2`): when a zone loads its world's spawns, it asks
  `fetch/2` for the stored list. The first zone of a world on this node has it built, in a
  short-lived worker process. A zone that gets `:uncached` (the cache is off, the data is being
  loaded, the build failed or took too long) runs today's load path. The zone runs every
  per-spawn step on both paths (`Zone.Creatures.spawn_from_definitions/2`); on a stored
  definition those steps return their input unchanged, so a creature is the same whichever
  path it came from, and the list being complete or not decides only how much is saved.

  The key is `{{BezgelorWorld.Zone.SpawnDefs, world_id}, generation, entity_types}`. `generation/0`
  names the data load, the code that builds the list and the settings it reads, so a data reload,
  a hot code load or a changed setting gives a new key. `entity_types` are the creatures the
  zone sends as another entity type (`Zone.InstanceHooks.entity_types/1`):
  the list is built with them, as the zone's own load applies them before its per-spawn steps. A key a running zone may use is never replaced
  or erased: replacing or erasing a `:persistent_term` key makes the VM copy the old value into
  every process that still points at it. Old keys stay until the next restart; `prune/0` is for
  tests and empty servers.

  Off with `config :bezgelor_world, spawn_def_cache: false`, which the tests use.
  """

  use GenServer

  require Logger

  alias BezgelorWorld.Zone.Creatures

  # How long a zone waits for a build before it loads its spawns itself.
  @build_timeout 60_000

  # The modules whose code shapes the stored list (`build/1`): a change to any of them gives a
  # new key. Their md5, as `BezgelorWorld.CreatureProperties` versions its kept values.
  @code_modules [
    __MODULE__,
    BezgelorWorld.Zone.Creatures,
    BezgelorWorld.Zone.SpawnOverlap,
    BezgelorWorld.Zone.SingleUnits,
    BezgelorWorld.Zone.VisibilityGates,
    BezgelorWorld.Zone.Platforms,
    BezgelorWorld.Zone.Lifts,
    BezgelorWorld.Zone.VehicleSeats,
    BezgelorWorld.Zone.SceneProps,
    BezgelorWorld.Quest.BurnedUnits,
    BezgelorWorld.Quest.ChecklistIndex,
    BezgelorWorld.Quest.Decontamination,
    BezgelorWorld.Quest.RiggedDrills,
    BezgelorWorld.Lore.DatacubeSpawns,
    BezgelorWorld.DesignedSpawns,
    BezgelorWorld.PropBindings,
    BezgelorWorld.Vendor,
    BezgelorWorld.CreatureProperties,
    BezgelorWorld.Faction,
    BezgelorWorld.Quest.Relations,
    BezgelorData,
    BezgelorData.Names,
    BezgelorData.Paths,
    BezgelorData.SingleUnits,
    BezgelorData.Tradeskills,
    BezgelorData.Store
  ]

  @type value :: %{defs: [map()], designed: non_neg_integer()}

  @doc false
  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  The stored spawn list of `world_id` with the creatures of `entity_types`
  (`%{creature_id => entity_type}`) sent as those types (`%{defs: defs, designed: count}`), built
  first if this node has none for the current generation, or `:uncached`: the caller then loads
  the spawns itself.
  """
  @spec fetch(non_neg_integer(), %{non_neg_integer() => non_neg_integer()} | nil) ::
          {:ok, value()} | :uncached
  def fetch(world_id, entity_types \\ %{}) do
    types = entity_types || %{}

    with true <- enabled?(),
         generation when generation != nil <- generation() do
      case :persistent_term.get(key(world_id, generation, types), nil) do
        nil -> request(world_id, generation, types)
        value -> {:ok, value}
      end
    else
      _ -> :uncached
    end
  end

  defp request(world_id, generation, types) do
    case GenServer.call(__MODULE__, {:build, world_id, generation, types}, @build_timeout) do
      :ok ->
        case :persistent_term.get(key(world_id, generation, types), nil) do
          nil -> :uncached
          value -> {:ok, value}
        end

      {:error, :no_spawn_data} ->
        :uncached

      {:error, reason} ->
        Logger.warning(
          "[Spawns] world #{world_id}: stored spawn list not built (#{inspect(reason)}), loading it here"
        )

        :uncached
    end
  catch
    :exit, reason ->
      Logger.warning(
        "[Spawns] world #{world_id}: stored spawn list not built (#{inspect(reason)}), loading it here"
      )

      :uncached
  end

  @doc "Is the stored spawn list used (`config :bezgelor_world, :spawn_def_cache`)?"
  @spec enabled?() :: boolean()
  def enabled?, do: Application.get_env(:bezgelor_world, :spawn_def_cache, true) != false

  @doc """
  What the stored list of a world depends on: `{data, code, settings}`, or `nil` while the data
  is being loaded (`BezgelorData.Derived.generation/0`). `code` is a hash of the md5 of the
  modules that build the list, `settings` the values of the settings the build reads (the
  switches of the designed spawns and `:scene_props_unit_objects`).
  """
  @spec generation() :: term() | nil
  def generation do
    case BezgelorData.Derived.generation() do
      nil -> nil
      data -> {data, code_version(), settings()}
    end
  end

  defp code_version do
    @code_modules
    |> Enum.map(&{&1, &1.module_info(:md5)})
    |> :erlang.phash2()
  end

  defp settings do
    for setting <- BezgelorWorld.DesignedSpawns.switches() ++ [:scene_props_unit_objects],
        do: {setting, Application.get_env(:bezgelor_world, setting)}
  end

  @doc false
  # The first element is a tuple on purpose: `BezgelorCore.HotLoad` erases the `{Module, ...}` keys
  # of a module it loads, and erasing a list copies it into every zone that uses it. This key
  # already changes with the code, so it needs no clearing.
  def key(world_id, generation, entity_types \\ %{}),
    do: {{__MODULE__, world_id}, generation, entity_types}

  @doc """
  The spawn list of `world_id` as it is stored: `Zone.Creatures.world_spawn_defs/1` without the
  overlapping spawns (`Zone.SpawnOverlap`, logged here), the creatures of `entity_types` given
  those types, and each definition with the per-spawn steps that don't depend on the unit's
  level draw applied (`Zone.Creatures.prepare_def/1`). `:error` when the world has no spawn data.
  """
  @spec build(non_neg_integer(), %{non_neg_integer() => non_neg_integer()}) ::
          {:ok, value()} | :error
  def build(world_id, entity_types \\ %{}) do
    case Creatures.world_spawn_defs(world_id) do
      {:ok, defs, designed} ->
        defs =
          world_id
          |> Creatures.reject_overlapping(defs)
          |> Creatures.with_entity_types(entity_types)
          |> Enum.map(&Creatures.prepare_def/1)

        {:ok, %{defs: defs, designed: length(designed)}}

      :error ->
        :error
    end
  end

  @doc """
  Erases the stored lists of every generation but the current one, and returns how many.

  Each zone still using an erased list then gets a copy of the whole list on its own heap (the VM
  copies an erased `:persistent_term` value into every process that points at it), for as long as
  it runs. For tests and servers with no players: never call it on a live server, where the zones
  of the open worlds run until the next restart. Does nothing while the data is being loaded.
  Nothing calls it.
  """
  @spec prune() :: non_neg_integer()
  def prune do
    case generation() do
      # The data is being loaded: there is no current generation, and every list would be "old".
      nil -> 0
      current -> erase_except(current)
    end
  end

  defp erase_except(current) do
    for {{{__MODULE__, _world_id}, generation, _types} = key, _value} <- :persistent_term.get(),
        generation != current,
        reduce: 0 do
      count ->
        :persistent_term.erase(key)
        count + 1
    end
  end

  @doc false
  # Tests only: erases every stored list (with the copy into running zones that `prune/0` describes).
  def reset do
    for {{{__MODULE__, _world_id}, _generation, _types} = key, _value} <- :persistent_term.get(),
        do: :persistent_term.erase(key)

    :ok
  end

  @doc "How many lists are stored, and the words they take (`:erts_debug.flat_size/1`)."
  @spec info() :: %{lists: non_neg_integer(), words: non_neg_integer()}
  def info do
    for {{{__MODULE__, _world_id}, _generation, _types}, value} <- :persistent_term.get(),
        reduce: %{lists: 0, words: 0} do
      acc -> %{lists: acc.lists + 1, words: acc.words + :erts_debug.flat_size(value)}
    end
  end

  # The owner: it starts the builds and answers the zones that wait for one. It holds no list;
  # the stored lists belong to the node, so a restart of this process loses nothing.

  @impl true
  def init(_opts), do: {:ok, %{builds: %{}, workers: %{}}}

  @impl true
  def handle_call({:build, world_id, generation, types}, from, state) do
    build = {world_id, generation, types}

    cond do
      :persistent_term.get(key(world_id, generation, types), nil) != nil ->
        {:reply, :ok, state}

      Map.has_key?(state.builds, build) ->
        {:noreply, update_in(state.builds[build], &[from | &1])}

      true ->
        {_pid, ref} = spawn_monitor(fn -> build_and_put(world_id, generation, types) end)

        {:noreply,
         %{
           state
           | builds: Map.put(state.builds, build, [from]),
             workers: Map.put(state.workers, ref, build)
         }}
    end
  end

  @impl true
  def handle_info({:DOWN, ref, :process, _pid, reason}, state) do
    case Map.pop(state.workers, ref) do
      {nil, _workers} ->
        {:noreply, state}

      {build, workers} ->
        {waiting, builds} = Map.pop(state.builds, build, [])
        reply = if reason == :normal, do: :ok, else: {:error, exit_reason(reason)}
        Enum.each(waiting, &GenServer.reply(&1, reply))
        {:noreply, %{state | builds: builds, workers: workers}}
    end
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp exit_reason({:shutdown, reason}), do: reason
  defp exit_reason(reason), do: reason

  # In its own process: the build's working memory goes when it exits. A list built while the
  # data or the code changed is not stored (the generation it was asked for no longer holds).
  defp build_and_put(world_id, generation, types) do
    case build(world_id, types) do
      {:ok, value} ->
        key = key(world_id, generation, types)

        cond do
          generation() != generation -> exit({:shutdown, :generation_changed})
          :persistent_term.get(key, nil) != nil -> :ok
          true -> :persistent_term.put(key, value)
        end

      :error ->
        exit({:shutdown, :no_spawn_data})
    end
  end
end
