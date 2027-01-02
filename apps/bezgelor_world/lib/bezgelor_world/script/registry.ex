defmodule BezgelorWorld.Script.Registry do
  @moduledoc """
  Which scripts are bound to what (NF `ScriptManager` + its filters).

  Two sources:

    * **Modules** under `BezgelorWorld.Scripts.*` that `use BezgelorWorld.Script`
      with a binding (`map: 426`, `creature: [26732]`, ...).
    * **Data**: `script` blocks in the instance JSON
      (`apps/bezgelor_data/priv/data/instances/*.json`, see
      `BezgelorWorld.Script.EncounterSpec`): an `encounter` block binds the
      generic `BezgelorWorld.Script.Encounter` to its creature id with the
      parsed spec as args; a world boss's block also binds
      `BezgelorWorld.Scripts.WorldBoss` to the boss's world.

  The index lives in `:persistent_term` (read on every zone event that may have
  scripts, written only at first use and on `reload/0`). Lookups return
  `[{module, args}]`.

  `reload/0` is the portal's "reload scripts": script modules whose `.beam` on
  disk changed (after `mix compile` in development) are loaded again when the
  old code can be purged safely (no process still runs it: scripts only run
  for the length of a hook, so this holds unless a hook is running right now),
  the JSON specs are read again, the index is rebuilt and every zone instance
  is told (`:scripts_reloaded`) so it loads newly bound map scripts, unloads
  unbound ones, refreshes specs and re-enables scripts disabled by errors.
  Running instances keep their state, except a script loaded on demand (a
  holdout's run): it is unloaded, and the holdout ends. Module code changes
  take effect at the next hook, since the zone always calls the current code.
  """

  require Logger

  alias BezgelorWorld.Script.EncounterSpec

  @key {__MODULE__, :index}
  @namespace "Elixir.BezgelorWorld.Scripts."

  @type binding :: %{type: atom(), id: term(), module: module(), args: term(), source: String.t(), name: String.t()}

  # -- lookups ---------------------------------------------------------------------

  @doc "Scripts bound to `{type, id}`: `[{module, args}]`."
  @spec lookup(atom(), term()) :: [{module(), term()}]
  def lookup(type, id) do
    case Map.get(index().by_key, {type, id}) do
      nil -> []
      bindings -> Enum.map(bindings, &{&1.module, &1.args})
    end
  end

  @doc "Are any scripts of `type` bound at all? (cheap guard for hot paths)"
  @spec any?(atom()) :: boolean()
  def any?(type), do: MapSet.member?(index().types, type)

  @doc "Ids bound for `type` (a MapSet)."
  def ids(type), do: Map.get(index().ids, type, MapSet.new())

  @doc """
  Is QuestObjective `objective_id` one a script does itself (its `use` option `objectives:`)? The
  general rules then leave it alone (`BezgelorWorld.Quest.ObjectiveRules`).
  """
  @spec owned_objective?(term()) :: boolean()
  def owned_objective?(objective_id), do: MapSet.member?(index().owned_objectives, objective_id)

  @doc "Every objective a script does itself (`owned_objective?/1`)."
  @spec owned_objectives() :: MapSet.t(non_neg_integer())
  def owned_objectives, do: index().owned_objectives

  @doc """
  Is Creature2 `creature_id` a quest foe a script turns hostile itself (its `use` option `turns:`)? The general
  rule then leaves it as it is (`BezgelorWorld.Quest.Foes`).
  """
  @spec scripted_turn?(term()) :: boolean()
  def scripted_turn?(creature_id), do: MapSet.member?(index().scripted_turns, creature_id)

  @doc "Every binding, for the portal."
  @spec all() :: [binding()]
  def all, do: index().all

  @doc "The world boss specs from the instance JSON (`world-bosses.json`), by slug."
  def world_bosses, do: index().world_bosses

  # -- building ----------------------------------------------------------------------

  defp index do
    case :persistent_term.get(@key, nil) do
      nil ->
        index = build()
        :persistent_term.put(@key, index)
        index

      index ->
        index
    end
  end

  @doc "Rebuild the index from modules and data (no code reload)."
  def rebuild do
    index = build()
    :persistent_term.put(@key, index)
    index
  end

  defp build do
    module_bindings =
      for module <- script_modules(),
          %{type: type, ids: ids} = b <- [module.__script__()],
          type != nil,
          {:ok, args} <- [module_args(module)],
          id <- ids,
          do: %{type: type, id: id, module: module, args: args, source: "module", name: b.name, kind: b.kind}

    {data_bindings, world_bosses} = data_bindings()
    all = module_bindings ++ data_bindings

    owned_objectives =
      for module <- script_modules(),
          id <- Map.get(module.__script__(), :objectives, []),
          into: MapSet.new(),
          do: id

    scripted_turns =
      for module <- script_modules(),
          id <- Map.get(module.__script__(), :turns, []),
          into: MapSet.new(),
          do: id

    %{
      all: all,
      by_key: Enum.group_by(all, &{&1.type, &1.id}),
      types: MapSet.new(all, & &1.type),
      ids: all |> Enum.group_by(& &1.type, & &1.id) |> Map.new(fn {t, ids} -> {t, MapSet.new(ids)} end),
      world_bosses: world_bosses,
      owned_objectives: owned_objectives,
      scripted_turns: scripted_turns
    }
  end

  # An encounter written as Elixir data (`BezgelorWorld.Script.Encounter`'s `encounter/0`): its spec. One that cannot
  # be made (the data it reads is missing) leaves its script out, as `EncounterSpec.load_instance_encounters/0` does.
  defp module_args(module) do
    {:ok, if(function_exported?(module, :encounter, 0), do: module.encounter())}
  rescue
    error ->
      Logger.warning("[Script] #{inspect(module)} not loaded, its encounter/0 failed: #{Exception.message(error)}")
      :error
  end

  @doc "Script modules of the world app (`BezgelorWorld.Scripts.*` with a binding)."
  def script_modules do
    modules =
      case Application.spec(:bezgelor_world, :modules) do
        list when is_list(list) -> list
        nil -> []
      end

    for module <- Enum.uniq(modules ++ ebin_modules()),
        String.starts_with?(Atom.to_string(module), @namespace),
        Code.ensure_loaded?(module),
        function_exported?(module, :__script__, 0),
        do: module
  end

  # Modules added since the release started (a new script compiled in development).
  defp ebin_modules do
    case :code.lib_dir(:bezgelor_world) do
      {:error, _} ->
        []

      dir ->
        Path.join([to_string(dir), "ebin", @namespace <> "*.beam"])
        |> Path.wildcard()
        |> Enum.map(&(&1 |> Path.basename(".beam") |> String.to_atom()))
    end
  end

  defp data_bindings do
    world_bosses = EncounterSpec.load_world_bosses()

    boss_bindings =
      for {slug, boss} <- world_bosses, binding <- boss_binding(slug, boss), do: binding

    # One binding per difficulty's creature; a `script.module` runs the
    # encounter instead of the generic runner (a boss with bespoke mechanics).
    encounter_bindings =
      for {source, spec} <- one_per_creature(EncounterSpec.load_instance_encounters()),
          do: %{
            type: :creature,
            id: spec.creature_id,
            module: spec.module || BezgelorWorld.Script.Encounter,
            args: spec,
            source: source,
            name: spec.name,
            kind: :creature
          }

    # The communicator talking heads of a world (talking_heads.json): one map
    # script per world the data names (BezgelorWorld.TalkingHeads).
    talking_head_bindings =
      for world_id <- BezgelorWorld.TalkingHeads.worlds(),
          do: %{
            type: :map,
            id: world_id,
            module: BezgelorWorld.Scripts.TalkingHeads,
            args: %{slug: {:talking_heads, world_id}, world_id: world_id},
            source: "talking_heads.json",
            name: "TalkingHeads(#{world_id})",
            kind: :map
          }

    # The escort and watch objectives of a world (escort_routes.json): one map script per world
    # that has one walks their units (BezgelorWorld.Escorts).
    escort_bindings =
      for world_id <- BezgelorWorld.Escorts.worlds(),
          do: %{
            type: :map,
            id: world_id,
            module: BezgelorWorld.Scripts.Escorts,
            args: %{slug: {:escorts, world_id}, world_id: world_id},
            source: "escort_routes.json",
            name: "Escorts(#{world_id})",
            kind: :map
          }

    # The anomaly chases of a world (anomaly_chases.json, BezgelorWorld.AnomalyChases).
    chase_bindings =
      for world_id <- BezgelorWorld.AnomalyChases.worlds(),
          do: %{
            type: :map,
            id: world_id,
            module: BezgelorWorld.Scripts.AnomalyChases,
            args: %{slug: {:anomaly_chases, world_id}, world_id: world_id},
            source: "anomaly_chases.json",
            name: "AnomalyChases(#{world_id})",
            kind: :map
          }

    # The Explorer's TRACKING missions of a world (path_tracking.json, BezgelorWorld.Path.Tracking).
    tracking_bindings =
      for world_id <- BezgelorWorld.Path.Tracking.worlds(),
          do: %{
            type: :map,
            id: world_id,
            module: BezgelorWorld.Scripts.PathTracking,
            args: %{slug: {:path_tracking, world_id}, world_id: world_id},
            source: "path_tracking.json",
            name: "PathTracking(#{world_id})",
            kind: :map
          }

    # The objects that show a story panel when used (designed_object_panels.json, BezgelorWorld.ObjectPanels).
    panel_bindings =
      for %{creature_id: creature_id} = panel <- BezgelorWorld.ObjectPanels.all(),
          do: %{
            type: :creature,
            id: creature_id,
            module: BezgelorWorld.Scripts.ObjectPanels,
            args: panel,
            source: "designed_object_panels.json",
            name: "ObjectPanels(#{creature_id})",
            kind: :creature
          }

    {boss_bindings ++
       encounter_bindings ++
       talking_head_bindings ++
       escort_bindings ++ chase_bindings ++ tracking_bindings ++ panel_bindings, world_bosses}
  end

  # One creature that plays an encounter on both difficulties is bound once, or both scripts would run: its normal
  # spec carries the other one, and the zone takes the one of its run (`EncounterSpec.for_run/2`).
  defp one_per_creature(encounters) do
    encounters
    |> Enum.group_by(fn {source, spec} -> {source, spec.creature_id} end)
    |> then(fn groups ->
      for {source, spec} <- encounters,
          [{_, ^spec} | others] <- [groups[{source, spec.creature_id}]],
          do: {source, with_others(spec, for({_, other} <- others, do: other))}
    end)
  end

  defp with_others(spec, []), do: spec
  defp with_others(spec, others), do: Map.put(spec, :by_difficulty, Map.new(others, &{&1.difficulty, &1}))

  defp boss_binding(slug, boss) do
    [
      %{
        type: :map,
        id: boss.world_id,
        module: BezgelorWorld.Scripts.WorldBoss,
        args: boss,
        source: "world-bosses.json##{slug}",
        name: "WorldBoss(#{slug})",
        kind: :map
      },
      %{
        type: :creature,
        id: boss.encounter.creature_id,
        # A `script.module` runs the fight instead of the generic runner (Kraggar).
        module: boss.encounter.module || BezgelorWorld.Script.Encounter,
        args: boss.encounter,
        source: "world-bosses.json##{slug}",
        name: boss.encounter.name,
        kind: :creature
      }
    ]
  end

  # -- reload ------------------------------------------------------------------------

  @doc """
  Hot reload (see the moduledoc). Returns `%{reloaded: [module], skipped:
  [{module, reason}], bindings: count, zones: count}`.
  """
  def reload do
    {reloaded, skipped} =
      script_code_modules()
      |> changed_on_disk()
      |> Enum.reduce({[], []}, fn module, {ok, skipped} ->
        case reload_module(module) do
          :ok -> {[module | ok], skipped}
          {:error, reason} -> {ok, [{module, reason} | skipped]}
        end
      end)

    BezgelorWorld.TalkingHeads.reset()
    BezgelorWorld.AnomalyChases.reset()
    BezgelorWorld.Path.Tracking.reset()
    index = rebuild()

    zones =
      for {_zone_id, _instance_id, pid} <- BezgelorWorld.Zone.InstanceSupervisor.list_instances() do
        send(pid, :scripts_reloaded)
      end

    Logger.info(
      "[Script] Reloaded: #{length(reloaded)} modules (#{inspect(Enum.reverse(reloaded))}), " <>
        "#{length(skipped)} skipped, #{length(index.all)} bindings, #{length(zones)} zones told"
    )

    :telemetry.execute([:bezgelor, :script, :reload], %{modules: length(reloaded), bindings: length(index.all)}, %{})

    %{reloaded: Enum.reverse(reloaded), skipped: Enum.reverse(skipped), bindings: length(index.all), zones: length(zones)}
  end

  # Script modules and the scripting layer's own pure modules.
  defp script_code_modules do
    script_modules() ++
      # (`HeldHazards` and `PlaceHealth` before `EncounterSpec`, which asks them)
      [
        BezgelorWorld.Script.HeldHazards.Index,
        BezgelorWorld.Script.HeldHazards,
        BezgelorWorld.Script.PlaceHealth,
        BezgelorWorld.Script.Encounter,
        BezgelorWorld.Script.EncounterSpec,
        BezgelorWorld.Script.Actions
      ] ++
      cinematic_modules()
  end

  defp cinematic_modules do
    for module <- Application.spec(:bezgelor_world, :modules) || [],
        String.starts_with?(Atom.to_string(module), "Elixir.BezgelorWorld.Cinematic."),
        do: module
  end

  # The loaded ones among `modules` whose beam file differs. Only these files are read:
  # `:code.modified_modules/0` reads the file of every module loaded in the server.
  defp changed_on_disk(modules),
    do: for({module, :modified} <- :code.module_status(modules), do: module)

  defp reload_module(module) do
    if :code.soft_purge(module) do
      case :code.load_file(module) do
        {:module, ^module} -> :ok
        {:error, reason} -> {:error, reason}
      end
    else
      {:error, :old_code_in_use}
    end
  end
end
