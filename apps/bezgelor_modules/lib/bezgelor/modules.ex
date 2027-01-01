defmodule Bezgelor.Modules do
  @moduledoc """
  The registry of server modules: the compiled-in modules (`config :bezgelor_modules, modules: [...]`, from
  `config/modules.exs`), which of them this realm enables, their settings, and the dispatch table
  `Bezgelor.Hooks` reads.

  Enabling and disabling take effect at once, without a restart: the module's processes start or stop under
  `Bezgelor.Modules.Supervisor`, `on_enable/1` or `on_disable/1` runs, and the table is rebuilt (the only time
  it is written). A module that is incompatible with the hook API, or whose callbacks raise, is marked
  `:failed` with the reason and left out; the game keeps running.

  The database is read at start and on `reload/0`; a database that is not there yet leaves every module off.
  """

  use GenServer

  require Logger

  alias Bezgelor.Hooks
  alias Bezgelor.Module.Settings

  @type status :: :disabled | :enabled | {:failed, String.t()}

  # -- API ---------------------------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Every compiled-in module: `%{id, name, version, summary, url, hook_api, status, settings, schema, hooks}`.
  `hooks` lists the hooks switched off by errors.
  """
  @spec list() :: [map()]
  def list, do: GenServer.call(__MODULE__, :list)

  @doc "Is the module enabled on this realm and running?"
  @spec enabled?(atom()) :: boolean()
  def enabled?(id), do: Enum.any?(list(), &(&1.id == id and &1.status == :enabled))

  @doc "Enable a module on this realm (stored, so it survives a restart)."
  @spec enable(atom(), integer() | nil) :: :ok | {:error, term()}
  def enable(id, account_id \\ nil),
    do: GenServer.call(__MODULE__, {:set_enabled, id, true, account_id})

  @doc "Disable a module on this realm."
  @spec disable(atom(), integer() | nil) :: :ok | {:error, term()}
  def disable(id, account_id \\ nil),
    do: GenServer.call(__MODULE__, {:set_enabled, id, false, account_id})

  @doc "Change one setting of a module on this realm; checked against the module's schema."
  @spec put_setting(atom(), atom(), term(), integer() | nil) :: :ok | {:error, term()}
  def put_setting(id, key, value, account_id \\ nil),
    do: GenServer.call(__MODULE__, {:put_setting, id, key, value, account_id})

  @doc "Read the database again and rebuild everything (after a hot deploy, or when rows changed behind us)."
  @spec reload() :: :ok
  def reload, do: GenServer.call(__MODULE__, :reload)

  @doc "Compiled-in modules, from the manifest."
  @spec compiled() :: [module()]
  def compiled, do: Application.get_env(:bezgelor_modules, :modules, [])

  # -- Server ------------------------------------------------------------------------------------

  @impl true
  def init(_opts) do
    :ets.new(Hooks.errors_table(), [:named_table, :public, :set, write_concurrency: true])
    {:ok, %{modules: %{}, realm_id: nil}, {:continue, :load}}
  end

  @impl true
  def handle_continue(:load, state), do: {:noreply, load(state)}

  @impl true
  def handle_call(:reload, _from, state), do: {:reply, :ok, load(state)}

  def handle_call(:list, _from, state) do
    list =
      state.modules
      |> Map.values()
      |> Enum.sort_by(& &1.id)
      |> Enum.map(&public/1)

    {:reply, list, state}
  end

  def handle_call({:set_enabled, id, enabled?, account_id}, _from, state) do
    with {:ok, mod} <- fetch(state, id),
         :ok <- ensure_ok(mod),
         {:ok, _} <-
           BezgelorDb.Modules.set_enabled(
             Atom.to_string(id),
             state.realm_id,
             enabled?,
             account_id
           ) do
      # Enabling one that runs starts it afresh: its processes can only be there once.
      mod = if mod.status == :enabled, do: stop(mod, state.realm_id), else: mod
      mod = if enabled?, do: start(mod, state.realm_id), else: mod
      state = put_in(state.modules[id], mod) |> rebuild()
      {:reply, if(match?({:failed, _}, mod.status), do: {:error, mod.status}, else: :ok), state}
    else
      {:error, _} = error -> {:reply, error, state}
    end
  end

  def handle_call({:put_setting, id, key, value, account_id}, _from, state) do
    with {:ok, mod} <- fetch(state, id),
         {:ok, spec} <- fetch_spec(mod, key),
         {:ok, value} <- Settings.cast(spec, value),
         {:ok, _} <-
           BezgelorDb.Modules.put_setting(
             Atom.to_string(id),
             state.realm_id,
             Atom.to_string(key),
             value,
             account_id
           ) do
      settings = Map.put(mod.settings, key, value)
      Hooks.put_settings(id, settings)

      if mod.status == :enabled and function_exported?(mod.module, :on_settings_changed, 2),
        do: safely(mod, fn -> mod.module.on_settings_changed(state.realm_id, settings) end)

      {:reply, :ok, put_in(state.modules[id], %{mod | settings: settings})}
    else
      {:error, _} = error -> {:reply, error, state}
    end
  end

  @impl true
  def handle_cast({:hook_failed, id, hook}, state) do
    case Map.fetch(state.modules, id) do
      {:ok, mod} ->
        {:noreply, state |> put_in([:modules, id], %{mod | off: [hook | mod.off]}) |> rebuild()}

      :error ->
        {:noreply, state}
    end
  end

  # -- Loading -----------------------------------------------------------------------------------

  defp load(state) do
    realm_id = BezgelorCore.Realm.id()

    {stored_enabled, db_ok?} =
      try do
        {BezgelorDb.Modules.enabled(realm_id), true}
      rescue
        error ->
          Logger.warning(
            "modules: database not readable, every module stays off: #{Exception.message(error)}"
          )

          {[], false}
      end

    Enum.each(state.modules, fn {_id, mod} ->
      if mod.status == :enabled, do: stop(mod, realm_id)
    end)

    :ets.delete_all_objects(Hooks.errors_table())

    modules =
      for module <- compiled(), into: %{} do
        mod = inspect_module(module, realm_id, db_ok?)

        mod =
          if Atom.to_string(mod.id) in stored_enabled and mod.status == :disabled,
            do: start(mod, realm_id),
            else: mod

        {mod.id, mod}
      end

    rebuild(%{state | modules: modules, realm_id: realm_id})
  end

  defp inspect_module(module, realm_id, db_ok?) do
    cond do
      not Bezgelor.Module.module?(module) ->
        entry(
          module,
          %{id: module, name: inspect(module)},
          {:failed, "not a Bezgelor.Module"},
          %{}
        )

      true ->
        info = Bezgelor.Module.info(module)
        schema = module.settings()

        stored =
          if db_ok?, do: BezgelorDb.Modules.settings(Atom.to_string(info.id), realm_id), else: %{}

        status =
          if Version.match?(Hooks.api_version(), info.hook_api),
            do: :disabled,
            else:
              {:failed, "needs hook API #{info.hook_api}, this server has #{Hooks.api_version()}"}

        entry(module, info, status, Settings.resolve(schema, stored))
    end
  end

  defp entry(module, info, status, settings) do
    %{
      module: module,
      id: info.id,
      info: info,
      status: status,
      settings: settings,
      off: [],
      pids: []
    }
  end

  defp start(%{status: {:failed, _}} = mod, _realm_id), do: mod

  defp start(mod, realm_id) do
    Hooks.put_settings(mod.id, mod.settings)

    try do
      Bezgelor.Modules.Migrate.up(mod.module, mod.id)
      pids = start_children(mod) ++ start_event_server(mod)
      if function_exported?(mod.module, :on_enable, 1), do: mod.module.on_enable(realm_id)
      %{mod | status: :enabled, pids: pids, off: []}
    rescue
      error ->
        Logger.error("module #{mod.id} failed to start: #{Exception.message(error)}")
        %{mod | status: {:failed, Exception.message(error)}}
    end
  end

  defp stop(mod, realm_id) do
    safely(mod, fn ->
      if function_exported?(mod.module, :on_disable, 1), do: mod.module.on_disable(realm_id)
    end)

    Enum.each(mod.pids, &DynamicSupervisor.terminate_child(Bezgelor.Modules.Supervisor, &1))
    %{mod | status: :disabled, pids: []}
  end

  defp start_children(mod) do
    if function_exported?(mod.module, :child_spec, 1) do
      case DynamicSupervisor.start_child(Bezgelor.Modules.Supervisor, mod.module.child_spec([])) do
        {:ok, pid} -> [pid]
        {:error, reason} -> raise "child_spec did not start: #{inspect(reason)}"
      end
    else
      []
    end
  end

  defp start_event_server(mod) do
    if events(mod) != [] and function_exported?(mod.module, :handle_event, 3) do
      spec = {Bezgelor.Modules.EventServer, module: mod.module, id: mod.id}

      case DynamicSupervisor.start_child(Bezgelor.Modules.Supervisor, spec) do
        {:ok, pid} -> [pid]
        {:error, reason} -> raise "event process did not start: #{inspect(reason)}"
      end
    else
      []
    end
  end

  defp events(mod), do: Keyword.get(mod.module.hooks(), :event, [])

  # The table lists each enabled module's filters, checks and event subscriptions, minus the hooks core switched off
  # for errors.
  defp rebuild(state) do
    table =
      state.modules
      |> Map.values()
      |> Enum.filter(&(&1.status == :enabled))
      |> Enum.flat_map(fn mod ->
        filters =
          for {hook, priority} <- Keyword.get(mod.module.hooks(), :filter, []),
              hook not in mod.off do
            {hook, {mod.module, mod.id, priority}}
          end

        checks =
          for {hook, priority} <- Keyword.get(mod.module.hooks(), :check, []),
              hook not in mod.off do
            {{:check, hook}, {mod.module, mod.id, priority}}
          end

        events =
          for hook <- events(mod),
              hook not in mod.off,
              function_exported?(mod.module, :handle_event, 3) do
            {{:event, hook}, {mod.id, Hooks.event_server(mod.id)}}
          end

        filters ++ checks ++ events ++ commands(mod)
      end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn
        {{kind, _} = key, entries} when kind in [:event, :command] -> {key, entries}
        {hook, entries} -> {hook, Enum.sort_by(entries, &elem(&1, 2))}
      end)

    Hooks.put_table(table)
    state
  end

  # The chat commands of a module, unless core switched them off for errors (`:command` in `off`).
  defp commands(mod) do
    if :command not in mod.off and function_exported?(mod.module, :commands, 0) and
         function_exported?(mod.module, :command, 3),
       do:
         for(
           {word, help} <- mod.module.commands(),
           do: {{:command, word}, {mod.module, mod.id, help}}
         ),
       else: []
  end

  defp public(mod) do
    %{
      id: mod.id,
      name: mod.info.name,
      version: mod.info[:version],
      summary: mod.info[:summary],
      url: mod.info[:url],
      hook_api: mod.info[:hook_api],
      status: mod.status,
      settings: mod.settings,
      schema: if(Bezgelor.Module.module?(mod.module), do: mod.module.settings(), else: []),
      off: mod.off
    }
  end

  defp fetch(state, id) do
    case Map.fetch(state.modules, id) do
      {:ok, mod} -> {:ok, mod}
      :error -> {:error, :unknown_module}
    end
  end

  defp ensure_ok(%{status: {:failed, _} = failed}), do: {:error, failed}
  defp ensure_ok(_), do: :ok

  defp fetch_spec(mod, key) do
    case Keyword.fetch(mod.module.settings(), key) do
      {:ok, spec} -> {:ok, spec}
      :error -> {:error, :unknown_setting}
    end
  end

  defp safely(mod, fun) do
    fun.()
  rescue
    error -> Logger.error("module #{mod.id}: #{Exception.message(error)}")
  end
end
