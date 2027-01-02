defmodule BezgelorWorld.Zone.Scripts do
  @moduledoc """
  The script runtime of one zone instance (kept in its state as `scripts`):
  the loaded script instances, their timers, the recent errors and actions,
  per-player cinematic queues and the zone's public event records.

  `invoke/5` calls one hook of one instance with containment: an exception, a
  throw or an exit inside the hook is caught and recorded (`errors/1`, the
  `[Script]` log, `[:bezgelor, :script, :error]` telemetry), and the hook
  produces no actions. An instance that fails #{5} times within #{60} s is
  disabled (its timers cancelled) until the scripts are reloaded. Every call
  emits `[:bezgelor, :script, :hook]` with its duration.

  Instance keys: `{:map, module, slug | nil}`, `{:creature, guid, module}`,
  `{:player, module}`, `{:quest, quest_id, module}`, `{:spell, spell4_id,
  module}`, `{:public_event, event_id, module}`.
  """

  require Logger

  alias BezgelorWorld.Script.Context

  @max_errors 25
  @max_log 100
  @quarantine_errors 5
  @quarantine_window_ms 60_000

  defstruct instances: %{},
            creature_keys: %{},
            sweep_keys: MapSet.new(),
            challenge_sweep_keys: %{},
            errors: [],
            log: [],
            cinematics: %{},
            seen: %{},
            override: nil,
            depth: 0,
            timer_seq: 0,
            held: %{},
            renamed: %{}

  @type t :: %__MODULE__{}

  @type instance :: %{
          key: tuple(),
          type: atom(),
          module: module(),
          args: term(),
          owner: term(),
          state: term(),
          timers: %{term() => {reference(), non_neg_integer()}},
          spawned: %{term() => [non_neg_integer()]},
          disabled: boolean(),
          error_times: [integer()],
          range: float() | nil,
          range_height: float(),
          sweep: boolean(),
          challenges: [non_neg_integer()],
          in_range: MapSet.t(),
          update?: boolean(),
          name: String.t()
        }

  @doc "No scripts yet; `override` replaces the registry's bindings (tests)."
  def new(override \\ nil), do: %__MODULE__{override: override}

  @doc "Bindings for `{type, id}`: the override's, else the registry's."
  def bindings(%__MODULE__{override: nil}, type, id),
    do: BezgelorWorld.Script.Registry.lookup(type, id)

  def bindings(%__MODULE__{override: override}, type, id),
    do:
      for(
        {^type, ids, module, args} <- override,
        id in List.wrap(ids) or ids == :all,
        do: {module, args}
      )

  @doc "Are any `type` scripts bound (cheap guard)?"
  def any?(%__MODULE__{override: nil}, type), do: BezgelorWorld.Script.Registry.any?(type)
  def any?(%__MODULE__{override: override}, type), do: Enum.any?(override, &(elem(&1, 0) == type))

  @doc "Ids bound for `type` (a MapSet; for creatures, the Creature2 ids)."
  def bound_ids(%__MODULE__{override: nil}, type), do: BezgelorWorld.Script.Registry.ids(type)

  def bound_ids(%__MODULE__{override: override}, type),
    do: for({^type, ids, _m, _a} <- override, id <- List.wrap(ids), into: MapSet.new(), do: id)

  # -- instances -------------------------------------------------------------------

  @doc "Add an instance (not yet loaded: call its `on_load` with `invoke/5`)."
  def add(%__MODULE__{} = s, key, type, module, args, owner) do
    # (An on-demand script such as a path holdout may not be loaded yet: the
    # registry loads the script modules when it is first built, which a zone
    # started with an explicit script list never does. Unloaded, the instance
    # got the module name and no range instead of the script's declared ones.)
    binding =
      if Code.ensure_loaded?(module) and function_exported?(module, :__script__, 0),
        do: module.__script__(),
        else: %{range: nil, name: inspect(module)}

    sweep = Map.get(binding, :sweep, false) and is_number(binding.range)
    challenges = Map.get(binding, :challenges, [])

    instance = %{
      key: key,
      type: type,
      module: module,
      args: args,
      owner: owner,
      state: nil,
      timers: %{},
      spawned: %{},
      disabled: false,
      error_times: [],
      range: binding.range,
      range_height: Map.get(binding, :range_height, 0.0),
      sweep: sweep,
      challenges: challenges,
      in_range: MapSet.new(),
      update?: Code.ensure_loaded?(module) and function_exported?(module, :update, 2),
      name: name(module, args, binding)
    }

    s = %{s | instances: Map.put(s.instances, key, instance)}

    case key do
      {:creature, guid, _} ->
        s = %{s | creature_keys: Map.update(s.creature_keys, guid, [key], &[key | &1])}

        cond do
          not sweep ->
            s

          challenges == [] ->
            %{s | sweep_keys: MapSet.put(s.sweep_keys, key)}

          true ->
            keys =
              Enum.reduce(challenges, s.challenge_sweep_keys, fn id, keys ->
                Map.update(keys, id, MapSet.new([key]), &MapSet.put(&1, key))
              end)

            %{s | challenge_sweep_keys: keys}
        end

      _ ->
        s
    end
  end

  defp name(_module, %{slug: slug}, %{name: name}) when is_binary(slug), do: "#{name}(#{slug})"
  defp name(_module, %{name: name}, _binding) when is_binary(name), do: name
  defp name(_module, _args, %{name: name}), do: name

  @doc "Remove an instance, cancelling its timers."
  def remove(%__MODULE__{} = s, key) do
    case Map.pop(s.instances, key) do
      {nil, _} ->
        s

      {instance, instances} ->
        cancel_all_timers(instance)

        creature_keys =
          case key do
            {:creature, guid, _} ->
              case List.delete(Map.get(s.creature_keys, guid, []), key) do
                [] -> Map.delete(s.creature_keys, guid)
                keys -> Map.put(s.creature_keys, guid, keys)
              end

            _ ->
              s.creature_keys
          end

        %{
          s
          | instances: instances,
            creature_keys: creature_keys,
            sweep_keys: MapSet.delete(s.sweep_keys, key),
            challenge_sweep_keys:
              Enum.reduce(Map.get(instance, :challenges, []), s.challenge_sweep_keys, fn id,
                                                                                         keys ->
                if Map.has_key?(keys, id),
                  do: Map.update!(keys, id, &MapSet.delete(&1, key)),
                  else: keys
              end)
        }
    end
  end

  @doc "Keys of instances of `type` (map, player, quest, ...)."
  def keys(%__MODULE__{} = s, type), do: for({key, %{type: ^type}} <- s.instances, do: key)

  @doc "Keys of the creature instances whose range any player's movement sweeps (`sweep: true`)."
  def sweep_keys(%__MODULE__{} = s), do: s.sweep_keys

  @doc "Keys of those that only a player running one of the challenges `ids` sweeps (`challenges:`)."
  def challenge_sweep_keys(%__MODULE__{challenge_sweep_keys: by_challenge}, ids) do
    for id <- ids, key <- Map.get(by_challenge, id, []), uniq: true, do: key
  end

  @doc "Is any instance's sweep kept to a challenge's players?"
  def challenge_sweeps?(%__MODULE__{challenge_sweep_keys: by_challenge}),
    do: map_size(by_challenge) > 0

  @doc "Keys of a creature's instances."
  def creature_keys(%__MODULE__{} = s, guid), do: Map.get(s.creature_keys, guid, [])

  def get(%__MODULE__{} = s, key), do: Map.get(s.instances, key)

  def update(%__MODULE__{} = s, key, fun) do
    case Map.fetch(s.instances, key) do
      {:ok, i} -> %{s | instances: Map.put(s.instances, key, fun.(i))}
      :error -> s
    end
  end

  # -- invoking ----------------------------------------------------------------------

  @doc """
  Call `hook` with `args` (plus the context) on instance `key` in zone state
  `zone`; returns `{scripts, actions}`. Missing or disabled instances, and
  modules without the hook, give no actions.
  """
  @spec invoke(t(), tuple(), atom(), list(), map()) :: {t(), [tuple()]}
  def invoke(%__MODULE__{} = s, key, hook, args, zone) do
    with %{disabled: false, module: module} = instance <- Map.get(s.instances, key),
         true <-
           Code.ensure_loaded?(module) and function_exported?(module, hook, length(args) + 1) do
      ctx = context(zone, key, instance)
      started = System.monotonic_time()
      # Log lines of the hook (and its failure) carry the script's name.
      Logger.metadata(script: instance.name)

      try do
        result = apply(module, hook, args ++ [ctx])
        {actions, state} = normalize(result, instance.state)
        telemetry_hook(instance, hook, zone, started, :ok)
        {%{s | instances: Map.put(s.instances, key, %{instance | state: state})}, actions}
      catch
        kind, reason ->
          telemetry_hook(instance, hook, zone, started, :error)
          {failed(s, instance, hook, kind, reason, __STACKTRACE__, zone), []}
      after
        Logger.metadata(script: nil)
      end
    else
      _ -> {s, []}
    end
  end

  @doc """
  Ask instance `key` a question: what its function `question` answers to `args` (plus the context). Nothing happens and
  the script's state stays. `default` when there is no such instance or function, or when it fails.
  """
  @spec ask(t(), tuple(), atom(), list(), map(), term()) :: term()
  def ask(%__MODULE__{} = s, key, question, args, zone, default) do
    with %{disabled: false, module: module} = instance <- Map.get(s.instances, key),
         true <-
           Code.ensure_loaded?(module) and
             function_exported?(module, question, length(args) + 1) do
      try do
        apply(module, question, args ++ [context(zone, key, instance)])
      catch
        kind, reason ->
          Logger.error(
            "[Script] #{instance.name}: #{question} failed: " <>
              Exception.format(kind, reason, __STACKTRACE__)
          )

          default
      end
    else
      _ -> default
    end
  end

  defp context(zone, key, instance) do
    Context.new(
      zone,
      key,
      instance.owner,
      instance.state,
      instance.args,
      instance.spawned,
      System.monotonic_time(:millisecond)
    )
  end

  defp normalize(nil, state), do: {[], state}
  defp normalize(:ok, state), do: {[], state}
  defp normalize(actions, state) when is_list(actions), do: {actions, state}
  defp normalize({actions, new_state}, _state) when is_list(actions), do: {actions, new_state}

  defp normalize(other, _state),
    do:
      raise(
        ArgumentError,
        "a script hook returned #{inspect(other, limit: 5)}; expected :ok, actions or {actions, state}"
      )

  defp telemetry_hook(instance, hook, zone, started, outcome) do
    :telemetry.execute(
      [:bezgelor, :script, :hook],
      %{duration: System.monotonic_time() - started},
      %{
        module: instance.module,
        name: instance.name,
        hook: hook,
        type: instance.type,
        zone_id: zone.zone_id,
        outcome: outcome
      }
    )
  end

  @doc "Record a failure of `instance` (a hook or one of its actions); may disable it."
  def failed(%__MODULE__{} = s, instance, where, kind, reason, stacktrace, zone) do
    now = System.monotonic_time(:millisecond)
    message = Exception.format_banner(kind, reason, stacktrace)

    Logger.error(
      "[Script] #{instance.name} #{describe_where(where)} failed in zone #{zone.zone_id}/#{zone.instance_id}: #{message}\n" <>
        Exception.format_stacktrace(Enum.take(stacktrace, 5)),
      zone_id: zone.zone_id
    )

    Bezgelor.Events.emit(:script_error, %{
      character_id: nil,
      module: instance.module,
      name: instance.name,
      hook: where,
      world_id: zone.zone_id,
      instance_id: zone.instance_id
    })

    error = %{
      at: DateTime.utc_now(),
      zone_id: zone.zone_id,
      instance_id: zone.instance_id,
      key: instance.key,
      name: instance.name,
      module: instance.module,
      hook: where,
      message: message,
      stacktrace: stacktrace |> Enum.take(5) |> Exception.format_stacktrace()
    }

    times = [now | Enum.filter(instance.error_times, &(now - &1 < @quarantine_window_ms))]
    disable? = length(times) >= @quarantine_errors

    if disable? do
      cancel_all_timers(instance)

      Logger.error(
        "[Script] #{instance.name} disabled in zone #{zone.zone_id} after #{length(times)} errors",
        zone_id: zone.zone_id
      )

      :telemetry.execute([:bezgelor, :script, :disabled], %{count: 1}, %{
        module: instance.module,
        zone_id: zone.zone_id
      })
    end

    instance = %{
      instance
      | error_times: times,
        disabled: disable?,
        timers: if(disable?, do: %{}, else: instance.timers)
    }

    %{
      s
      | errors: Enum.take([error | s.errors], @max_errors),
        instances: Map.put(s.instances, instance.key, instance)
    }
  end

  defp describe_where(where) when is_atom(where), do: Atom.to_string(where)
  defp describe_where({:action, action}), do: "action #{action}"
  defp describe_where(where), do: inspect(where)

  @doc "Re-enable every disabled instance (after a reload)."
  def enable_all(%__MODULE__{} = s),
    do: %{
      s
      | instances:
          Map.new(s.instances, fn {k, i} -> {k, %{i | disabled: false, error_times: []}} end)
    }

  # -- timers ------------------------------------------------------------------------

  @doc "Start (or restart) instance `key`'s timer `name`: `{:script_timer, key, name, token, data}` to self()."
  def start_timer(%__MODULE__{} = s, key, name, ms, data) do
    case Map.get(s.instances, key) do
      nil ->
        s

      # Held (`hold_timers/3`): a timer of `min_ms` or more is not started (it replaces, and so
      # cancels, a running one of the same name); the test fires its hook by hand.
      _instance when is_map_key(s.held, key) and ms >= :erlang.map_get(key, s.held) ->
        cancel_timer(s, key, name)

      instance ->
        cancel_timer_ref(Map.get(instance.timers, name))
        token = s.timer_seq + 1

        ref =
          Process.send_after(self(), {:script_timer, key, name, token, data}, max(trunc(ms), 0))

        instance = %{instance | timers: Map.put(instance.timers, name, {ref, token})}
        %{s | timer_seq: token, instances: Map.put(s.instances, key, instance)}
    end
  end

  @doc """
  Hold instance `key`'s timers of `min_ms` or more (all of them by default): the
  running ones with that much time left are cancelled and no such timer starts
  until `release_timers/2`. For tests and GM aids that drive a script's hooks by
  hand (`{:trigger, ...}`) and must not race its rotation timers; shorter timers
  (a script's sequencing steps, such as a spawn's flags 300 ms later) keep running.
  """
  def hold_timers(%__MODULE__{} = s, key, min_ms \\ 0) do
    s =
      update(s, key, fn i ->
        {cancel, keep} =
          Enum.split_with(i.timers, fn {_name, {ref, _token}} ->
            left = Process.read_timer(ref)
            is_integer(left) and left >= min_ms
          end)

        Enum.each(cancel, fn {_name, t} -> cancel_timer_ref(t) end)
        %{i | timers: Map.new(keep)}
      end)

    %{s | held: Map.put(s.held, key, min_ms)}
  end

  @doc "Let instance `key` start timers again (`hold_timers/3`)."
  def release_timers(%__MODULE__{} = s, key), do: %{s | held: Map.delete(s.held, key)}

  @doc "Cancel one timer."
  def cancel_timer(%__MODULE__{} = s, key, name) do
    update(s, key, fn i ->
      cancel_timer_ref(Map.get(i.timers, name))
      %{i | timers: Map.delete(i.timers, name)}
    end)
  end

  @doc "Cancel all of an instance's timers."
  def cancel_timers(%__MODULE__{} = s, key) do
    update(s, key, fn i ->
      cancel_all_timers(i)
      %{i | timers: %{}}
    end)
  end

  @doc """
  The player `old` came back as `new` (`BezgelorWorld.Zone.ReturningPlayer`): the instances' state, timer names,
  spawn tags and players in range name them by the new id, and so do the timers still on their way (`current/2`).
  """
  @spec rename_player(t(), non_neg_integer(), non_neg_integer()) :: t()
  def rename_player(%__MODULE__{} = s, old, new) do
    rename = &BezgelorWorld.Zone.ReturningPlayer.rename(&1, old, new)

    instances =
      Map.new(s.instances, fn {key, i} ->
        {key,
         %{
           i
           | state: rename.(i.state),
             timers: Map.new(i.timers, fn {name, timer} -> {rename.(name), timer} end),
             spawned: Map.new(i.spawned, fn {tag, units} -> {rename.(tag), units} end),
             in_range: rename.(i.in_range)
         }}
      end)

    %{s | instances: instances, renamed: s.renamed |> Map.delete(new) |> Map.put(old, new)}
  end

  @doc "A timer's name or data as it was sent, with the ids the players have now."
  @spec current(t(), term()) :: term()
  def current(%__MODULE__{renamed: renamed}, term) when map_size(renamed) == 0, do: term

  def current(%__MODULE__{renamed: renamed}, term),
    do: BezgelorWorld.Zone.ReturningPlayer.rename(term, renamed)

  @doc "A timer message arrived: is it still current? (Drops it from the instance if so.)"
  def take_timer(%__MODULE__{} = s, key, name, token) do
    case Map.get(s.instances, key) do
      %{timers: %{^name => {_ref, ^token}}} = i ->
        {:ok,
         %{s | instances: Map.put(s.instances, key, %{i | timers: Map.delete(i.timers, name)})}}

      _ ->
        :stale
    end
  end

  defp cancel_all_timers(instance),
    do: Enum.each(instance.timers, fn {_, t} -> cancel_timer_ref(t) end)

  defp cancel_timer_ref({ref, _token}), do: Process.cancel_timer(ref)
  defp cancel_timer_ref(_), do: :ok

  # -- log -----------------------------------------------------------------------------

  @doc "Record an action carried out (the portal's and tests' recent actions)."
  def log_action(%__MODULE__{} = s, key, action) do
    name = with %{name: name} <- Map.get(s.instances, key), do: name
    entry = %{at: System.system_time(:millisecond), key: key, name: name, action: action}
    %{s | log: Enum.take([entry | s.log], @max_log)}
  end

  @doc "Errors, newest first."
  def errors(%__MODULE__{errors: errors}), do: errors

  @doc "Actions carried out, newest first."
  def log(%__MODULE__{log: log}), do: log

  @doc "A summary of the loaded instances, for the portal."
  def summary(%__MODULE__{} = s) do
    s.instances
    |> Map.values()
    |> Enum.map(fn i ->
      %{
        key: i.key,
        id: key_id(i.key),
        type: i.type,
        name: i.name,
        module: i.module,
        owner: i.owner,
        disabled: i.disabled,
        timers: Map.keys(i.timers),
        errors: length(i.error_times),
        state: inspect(i.state, limit: 12, printable_limit: 120)
      }
    end)
    |> Enum.sort_by(&{&1.type, &1.name, inspect(&1.owner)})
  end

  @doc "A stable string id for an instance key (portal forms)."
  def key_id(key), do: key |> :erlang.term_to_binary() |> Base.url_encode64(padding: false)

  @doc "The key for a `key_id/1` string, if an instance has it."
  def key_from_id(%__MODULE__{} = s, id),
    do: Enum.find(Map.keys(s.instances), &(key_id(&1) == id))
end
