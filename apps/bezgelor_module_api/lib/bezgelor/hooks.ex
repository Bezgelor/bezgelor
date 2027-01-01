defmodule Bezgelor.Hooks do
  @moduledoc """
  The dispatch the game calls. A call site costs one `:persistent_term` read when no enabled module uses the
  hook:

      award = if Bezgelor.Hooks.any?(:xp_award), do: Bezgelor.Hooks.filter(:xp_award, award, %{}), else: award

  `filter/3` runs the enabled modules' filters for the hook in priority order, each seeing the previous
  one's result, in the caller's process. A filter must be pure and fast: no `GenServer.call`, no database,
  no logging per call. Core protects itself:

    * a raise, throw or exit is caught and the value from before that module is kept;
    * a result that is not the payload's own struct is ignored; the payload's `sanitize/1` clamps the rest
      (XP stays a non-negative integer);
    * after 10 errors in a minute the module is switched off for that hook (`Bezgelor.Modules`);
    * every call is timed: `[:bezgelor, :module, :filter]` with `duration` in native units and `module`,
      `hook` and `ok?` in the metadata.

  `check/3` asks a yes or no: each module answers `:ok` or `{:deny, text}` in priority order, and the first refusal
  wins. The same rules hold. A check that raises or answers anything else counts as an error and as `:ok`, so a
  broken module never stops a player. Its telemetry is `[:bezgelor, :module, :check]`.

  `command/3` runs a chat command of a module in the process of the player who typed it. That is a slow path: a command
  may read and write the database.

  The table itself is written by `Bezgelor.Modules` on enable, disable and reload, never per call.
  """

  require Logger

  @key {__MODULE__, :table}
  @settings_key __MODULE__.Settings
  @errors :bezgelor_hook_errors
  @max_errors 10
  @window_ms 60_000

  @typedoc """
  `hook => [{module, id, priority}]`, sorted by priority, for filters; `{:check, hook}` the same for checks;
  `{:event, hook} => [{id, process_name}]` for events; `{:command, word} => [{module, id, help}]` for chat commands.
  """
  @type table :: %{
          (atom() | {:check | :event, atom()} | {:command, String.t()}) => [tuple()]
        }

  @doc "The hook API version modules are written against."
  @spec api_version() :: String.t()
  def api_version, do: "1.2.0"

  @doc "Is any enabled module filtering `hook`?"
  @spec any?(atom()) :: boolean()
  def any?(hook), do: Map.has_key?(:persistent_term.get(@key, %{}), hook)

  @doc "Is any enabled module subscribed to the event `hook`?"
  @spec event?(atom()) :: boolean()
  def event?(hook), do: Map.has_key?(:persistent_term.get(@key, %{}), {:event, hook})

  @doc "Is any enabled module checking `hook`?"
  @spec check?(atom()) :: boolean()
  def check?(hook), do: Map.has_key?(:persistent_term.get(@key, %{}), {:check, hook})

  @doc "Does an enabled module have the chat command `word` (`/c word`)?"
  @spec command?(String.t()) :: boolean()
  def command?(word), do: Map.has_key?(table(), {:command, word})

  @doc "The chat commands of the enabled modules, `{word, help}`, by word."
  @spec commands() :: [{String.t(), String.t()}]
  def commands do
    Enum.sort(for {{:command, word}, [{_module, _id, help} | _]} <- table(), do: {word, help})
  end

  @doc """
  Run the chat command `word` with the words typed after it: `{:ok, lines}` for the player who typed it, or `:none`
  when no enabled module has it. A command that breaks answers a line that says so, and counts as an error.
  """
  @spec command(String.t(), [String.t()], Bezgelor.Module.Caller.t()) ::
          {:ok, [String.t()]} | :none
  def command(word, args, caller) do
    case Map.get(table(), {:command, word}) do
      [{module, id, _help} | _] -> {:ok, run_command(module, id, word, args, caller)}
      nil -> :none
    end
  end

  defp run_command(module, id, word, args, caller) do
    started = System.monotonic_time()

    {lines, ok?} =
      try do
        lines = module.command(word, args, caller)

        if is_list(lines) and Enum.all?(lines, &is_binary/1),
          do: {lines, true},
          else: raise(ArgumentError, "command returned #{inspect(lines)}, not a list of texts")
      catch
        kind, reason ->
          failed(id, :command, kind, reason, __STACKTRACE__)
          {["/c #{word} did not work. Please try again later."], false}
      end

    :telemetry.execute(
      [:bezgelor, :module, :command],
      %{duration: System.monotonic_time() - started},
      %{module: id, command: word, ok?: ok?}
    )

    lines
  end

  @doc "How many unread messages a module's event process may hold before events for it are dropped."
  @spec mailbox_limit() :: pos_integer()
  def mailbox_limit, do: 10_000

  @doc "The registered name of the process that receives module `id`'s events."
  @spec event_server(atom()) :: atom()
  def event_server(id), do: :"bezgelor_module_events_#{id}"

  @doc "A module's current settings (what a filter sees as `ctx.settings`)."
  @spec settings(atom()) :: map()
  def settings(id), do: :persistent_term.get({@settings_key, id}, %{})

  @doc """
  Tell the modules subscribed to the event `hook` that it happened. The emitter does a table read and a `send/2`
  and never waits: each module handles the event in its own process. A module whose mailbox is over
  `mailbox_limit/0` misses the event, counted as `[:bezgelor, :module, :event_dropped]`.
  """
  @spec emit(atom(), struct()) :: :ok
  def emit(hook, payload) do
    case Map.get(table(), {:event, hook}) do
      nil -> :ok
      entries -> Enum.each(entries, &deliver(&1, hook, payload))
    end
  end

  defp deliver({id, name}, hook, payload) do
    with pid when is_pid(pid) <- Process.whereis(name),
         {:message_queue_len, len} <- Process.info(pid, :message_queue_len) do
      if len >= mailbox_limit() do
        :telemetry.execute([:bezgelor, :module, :event_dropped], %{count: 1}, %{
          module: id,
          hook: hook
        })
      else
        send(pid, {:bezgelor_event, hook, payload})
      end
    end

    :ok
  end

  @doc """
  Record an error of module `id`'s handler for `hook` (the event process calls this): ten in a minute switch the
  module off for that hook, as for a filter.
  """
  @spec handler_failed(atom(), atom(), Exception.kind(), term(), Exception.stacktrace()) :: :ok
  def handler_failed(id, hook, kind, reason, stacktrace),
    do: failed(id, hook, kind, reason, stacktrace)

  @doc "Replace the dispatch table (`Bezgelor.Modules` only)."
  @spec put_table(table()) :: :ok
  def put_table(table) when is_map(table), do: :persistent_term.put(@key, table)

  @doc "The current dispatch table."
  @spec table() :: table()
  def table, do: :persistent_term.get(@key, %{})

  @doc "Store a module's current settings for its filters' `ctx.settings` (`Bezgelor.Modules` only)."
  @spec put_settings(atom(), map()) :: :ok
  def put_settings(id, settings), do: :persistent_term.put({@settings_key, id}, settings)

  @doc "The name of the ETS table that counts filter errors (`Bezgelor.Modules` creates it)."
  @spec errors_table() :: atom()
  def errors_table, do: @errors

  @doc "Run the enabled filters for `hook` over `payload`. `ctx` is merged with the module's `:settings`."
  @spec filter(atom(), struct(), map()) :: struct()
  def filter(hook, payload, ctx \\ %{}) do
    case Map.get(table(), hook) do
      nil -> payload
      entries -> Enum.reduce(entries, payload, &run(&1, hook, &2, ctx))
    end
  end

  @doc """
  Ask the enabled modules whether something may happen: `:ok`, or the first refusal with the text for the player.
  `payload` is the hook's struct, or a function that makes it, which is called only when a module asks.
  """
  @spec check(atom(), struct() | (-> struct()), map()) :: :ok | {:deny, String.t()}
  def check(hook, payload, ctx \\ %{}) do
    case Map.get(table(), {:check, hook}) do
      nil ->
        :ok

      entries ->
        payload = if is_function(payload, 0), do: payload.(), else: payload

        Enum.find_value(entries, :ok, fn entry ->
          case ask(entry, hook, payload, ctx) do
            :ok -> nil
            deny -> deny
          end
        end)
    end
  end

  defp ask({module, id, _priority}, hook, payload, ctx) do
    ctx = Map.put(ctx, :settings, settings(id))
    started = System.monotonic_time()

    {answer, ok?} =
      try do
        case module.check(hook, payload, ctx) do
          :ok ->
            {:ok, true}

          {:deny, text} when is_binary(text) ->
            {{:deny, text}, true}

          other ->
            raise ArgumentError, "check returned #{inspect(other)}, not :ok or {:deny, text}"
        end
      catch
        kind, reason ->
          failed(id, hook, kind, reason, __STACKTRACE__)
          {:ok, false}
      end

    :telemetry.execute(
      [:bezgelor, :module, :check],
      %{duration: System.monotonic_time() - started},
      %{module: id, hook: hook, ok?: ok?, denied?: answer != :ok}
    )

    answer
  end

  defp run({module, id, _priority}, hook, payload, ctx) do
    ctx = Map.put(ctx, :settings, :persistent_term.get({@settings_key, id}, %{}))
    started = System.monotonic_time()

    {result, ok?} =
      try do
        case module.filter(hook, payload, ctx) do
          %{__struct__: struct} = result when struct == payload.__struct__ ->
            {sanitize(result, payload), true}

          other ->
            raise ArgumentError,
                  "filter returned #{inspect(other)}, not a #{inspect(payload.__struct__)}"
        end
      catch
        kind, reason ->
          failed(id, hook, kind, reason, __STACKTRACE__)
          {payload, false}
      end

    :telemetry.execute(
      [:bezgelor, :module, :filter],
      %{duration: System.monotonic_time() - started},
      %{
        module: id,
        hook: hook,
        ok?: ok?
      }
    )

    result
  end

  # `sanitize/2` also gets the payload from before the filter, to fall back on what core had.
  defp sanitize(%{__struct__: struct} = result, before) do
    cond do
      function_exported?(struct, :sanitize, 2) -> struct.sanitize(result, before)
      function_exported?(struct, :sanitize, 1) -> struct.sanitize(result)
      true -> result
    end
  end

  defp failed(id, hook, kind, reason, stacktrace) do
    Logger.warning(
      "module #{id} failed on #{hook}: #{Exception.format(kind, reason, stacktrace)}"
    )

    count = count_error(id, hook)

    if count == @max_errors do
      Logger.error("module #{id} disabled for #{hook}: #{@max_errors} errors in a minute")
      GenServer.cast(Bezgelor.Modules, {:hook_failed, id, hook})
    end

    :ok
  end

  # {{id, hook}, window_started_ms, count}; a minute after the first error the count starts again.
  defp count_error(id, hook) do
    if :ets.whereis(@errors) == :undefined do
      0
    else
      now = System.monotonic_time(:millisecond)
      key = {id, hook}

      case :ets.lookup(@errors, key) do
        [{^key, started, _}] when now - started <= @window_ms ->
          :ets.update_counter(@errors, key, {3, 1})

        _ ->
          :ets.insert(@errors, {key, now, 1}) && 1
      end
    end
  end
end
