defmodule BezgelorWorld.StartUp do
  @moduledoc """
  What the world server does after its supervisor is up and before its zones start.

  The quest giver and target group lookups (`BezgelorWorld.Quest.Relations`, which scan every
  Creature2 row), the pass-through units, the objective and faction tables and the quests of live
  events are read by every zone as it loads. Left to the zones, each builds them for itself, all at
  the same time, and the peak is several times the memory of building them once. `run/3` builds each
  of them once, one after the other, and then starts the zones.

  Each table is built in a process of its own, so that a step that raises, exits or runs past its
  limit (`@step_limit_ms`) is logged and skipped, and the zones start anyway: a failed warm-up must
  never leave a server without zones. A table that was not built is then built lazily by the first
  zone that needs it, as it always was.

  The application's own start does not wait for this: `BezgelorWorld.Application` runs it in a task,
  after the world listener is up. The function it passes to `run/3` starts the zones and, beside them at
  low priority, the lookup tables that can wait (`BezgelorWorld.Warmup`), so that none is built twice.
  """

  require Logger

  # Built whatever the `:warmup` setting says (they always were).
  @always [
    {:quest_relations, &BezgelorWorld.Quest.Relations.warm/0},
    {:pass_through_units, &BezgelorWorld.Quest.ObjectiveRules.pass_through_units/0}
  ]

  # Built only with `config :bezgelor_world, warmup: true` (they were steps of `BezgelorWorld.Warmup`).
  @with_warmup [
    {:objective_rules, &BezgelorWorld.Quest.ObjectiveRules.warm/0},
    {:faction, &BezgelorWorld.Faction.warm/0},
    # A zone asks it for the gate of every creature it loads (`Zone.VisibilityGates.gate/1`).
    {:live_event_quests, &BezgelorWorld.Quest.LiveEventGivers.warm/0}
  ]

  # The steps read only the loaded tables and data files shipped with the server: about 0.1 to 2 s each
  # on an idle machine, longer on a busy one. A step still running after this is stopped and the zones
  # start without its table.
  @step_limit_ms 20_000

  @doc "The tables to build before the zones, in order: `[{name, fun}]`."
  @spec tables(boolean()) :: [{atom(), (-> term())}]
  def tables(warmup? \\ true), do: if(warmup?, do: @always ++ @with_warmup, else: @always)

  @doc """
  Build each of `tables` (in the order given, each in its own process), then call `then` (a
  function, or nil for none: the application starts the zones there). Returns
  `[{name, :ok | {:failed, reason}}]`. Options: `:limit_ms`, how long a step may run (default
  #{@step_limit_ms}).
  """
  @spec run([{atom(), (-> term())}], (-> term()) | nil, keyword()) ::
          [{atom(), :ok | {:failed, term()}}]
  def run(tables \\ tables(), then \\ nil, opts \\ []) do
    limit = Keyword.get(opts, :limit_ms, @step_limit_ms)
    started = System.monotonic_time(:millisecond)
    results = for {name, fun} <- tables, do: {name, step(name, fun, limit)}

    Logger.info(
      "[StartUp] #{length(results)} lookup tables built before the zones in " <>
        "#{System.monotonic_time(:millisecond) - started} ms" <>
        case Enum.filter(results, &(elem(&1, 1) != :ok)) do
          [] -> ""
          failed -> ", not built: #{Enum.map_join(failed, ", ", &elem(&1, 0))}"
        end
    )

    if then, do: then.()
    results
  end

  defp step(name, fun, limit) do
    {pid, ref} =
      spawn_monitor(fn ->
        try do
          fun.()
        rescue
          error -> exit({:raised, Exception.message(error)})
        catch
          kind, reason -> exit({kind, reason})
        end
      end)

    receive do
      {:DOWN, ^ref, :process, ^pid, :normal} ->
        :ok

      {:DOWN, ^ref, :process, ^pid, reason} ->
        Logger.warning("[StartUp] #{name} failed: #{inspect(reason)}; its zones will build it")
        {:failed, reason}
    after
      limit ->
        Process.exit(pid, :kill)

        receive do
          {:DOWN, ^ref, :process, ^pid, _} -> :ok
        end

        Logger.warning(
          "[StartUp] #{name} ran past #{limit} ms and was stopped; its zones will build it"
        )

        {:failed, :timeout}
    end
  end
end
