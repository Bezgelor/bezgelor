defmodule BezgelorWorld.StartUp do
  @moduledoc """
  What the world server does after its supervisor is up and before its zones start.

  The quest giver and target group lookups (`BezgelorWorld.Quest.Relations`, which scan every
  Creature2 row), the pass-through units, the objective and faction tables and the quests of live
  events are read by every zone as it loads. The first player needs challenges and step forms on entry
  and quest tags and scan steps on the first activation. Left to the zones, each builds them for itself, and the peak is
  several times the memory of building them once. `run/3` builds each of them once, one after the other,
  and then starts the zones.

  Each table is built in a process of its own, so that a step that raises, exits or runs past its
  limit (`@step_limit_ms`) is logged and skipped, and the zones start anyway: a failed warm-up must
  never leave a server without zones. A table that was not built is then built lazily by the first
  zone that needs it, as it always was.

  The application's own start does not wait for this: `BezgelorWorld.Application` starts it (`start/3`)
  after the world listener is up. A player may come in before the tables are built: their zone is started at
  once, but loads after them. The function it passes to `start/3` starts the zones and, beside them at
  low priority, the lookup tables that can wait (`BezgelorWorld.Warmup`), so that none is built twice.
  """

  require Logger

  # Built whatever the `:warmup` setting says.
  @always [
    {:quest_relations, &BezgelorWorld.Quest.Relations.warm/0},
    {:pass_through_units, &__MODULE__.warm_pass_through_units/0},
    # The first player's first zone report unlocks that zone's challenges inside the `enter` call, which
    # gives up after 10 s: built there, these tables read every Creature2 row up to four times.
    {:challenge, &BezgelorWorld.Challenge.warm/0},
    # The same call asks for the quest step forms (every Spell4Effect row).
    {:step_forms, &BezgelorWorld.Quest.StepForms.rules/0},
    # Boarding a vehicle also activates a unit. Reading every creature there holds up the ride timer: for the quest
    # tags, and to ask whether a quest step scans the unit.
    {:tag_auras, &BezgelorWorld.Quest.TagAuras.givers/0},
    {:scan_steps, &BezgelorWorld.Quest.ScanSteps.all/0}
  ]

  # Built only with `config :bezgelor_world, warmup: true` (they were steps of `BezgelorWorld.Warmup`).
  @with_warmup [
    {:objective_rules, &BezgelorWorld.Quest.ObjectiveRules.warm/0},
    {:faction, &BezgelorWorld.Faction.warm/0},
    # A zone asks it for the gate of every creature it loads (`Zone.VisibilityGates.gate/1`).
    {:live_event_quests, &BezgelorWorld.Quest.LiveEventGivers.warm/0},
    # `Zone.Manager.initialize_zones/0` asks for it too, for the zones it starts: a zone started by a player
    # before that would build it itself, and keep the garbage of every world's spawns.
    {:datacubes, &BezgelorWorld.Lore.DatacubeSpawns.warm/0}
  ]

  # The steps read only the loaded tables and data files shipped with the server: about 0.1 to 2 s each
  # on an idle machine, longer on a busy one. A step still running after this is stopped and the zones
  # start without its table.
  @step_limit_ms 20_000

  # How long a zone that is started meanwhile waits for them: with its own loading well under the 60 s a player
  # waits on the loading screen (docs/design/designed-values.md, "Instanced maps (F4) and world entry (F7)").
  @zone_wait_ms 25_000

  # Matching the first pass-through objective asks the script registry who owns it.
  # Under Mix the registry can spend the whole step loading scripts one at a time.
  # Load them together within the same time limit. A release already has them.
  @doc false
  def warm_pass_through_units do
    scripts =
      for module <- Application.spec(:bezgelor_world, :modules) || [],
          String.starts_with?(Atom.to_string(module), "Elixir.BezgelorWorld.Scripts."),
          do: module

    case Code.ensure_all_loaded(scripts) do
      :ok -> :ok
      {:error, errors} -> Logger.warning("[StartUp] scripts not loaded: #{inspect(errors)}")
    end

    BezgelorWorld.Quest.ObjectiveRules.pass_through_units()
  end

  @doc "The tables to build before the zones, in order: `[{name, fun}]`."
  @spec tables(boolean()) :: [{atom(), (-> term())}]
  def tables(warmup? \\ true), do: if(warmup?, do: @always ++ @with_warmup, else: @always)

  @doc """
  Build `tables` in the background (`run/3`), then call `then`. A zone that is started meanwhile, by a player
  who came in as soon as the port was open, loads only when they are built (`await_tables/0`).
  """
  @spec start([{atom(), (-> term())}], (-> term()), keyword()) :: {:ok, pid()}
  def start(tables, then, opts \\ []) do
    builder = spawn(fn -> receive do: (:go -> run(tables, nil, opts)) end)
    Process.register(builder, __MODULE__)
    send(builder, :go)

    Task.start(fn ->
      await_tables(:infinity)
      then.()
    end)
  end

  @doc """
  For a zone about to load: wait until the tables of `start/3` are built or given up; at once when none are being
  built (every zone that starts later). After `limit_ms` it stops waiting, says so in the log, and the zone
  builds what it lacks itself.
  """
  @spec await_tables(timeout()) :: :ok | :timeout
  def await_tables(limit_ms \\ @zone_wait_ms) do
    ref = Process.monitor(__MODULE__)

    receive do
      {:DOWN, ^ref, :process, _, _} -> :ok
    after
      limit_ms ->
        Process.demonitor(ref, [:flush])

        Logger.warning(
          "[StartUp] the lookup tables were not built within #{limit_ms} ms: a zone loads without them and " <>
            "builds what it needs"
        )

        :timeout
    end
  end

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
