defmodule BezgelorMod.Rulesets.Store do
  @moduledoc """
  The active runs of the realm, in memory, and the one process that changes a run.

  The filters and checks of the module may not use the database, so they read `active/1`: a table this process fills from
  the database before the module is in use, and keeps in step with it. A change is written to the database first and then
  to the table; when the database refuses, the run stays as it was.

  If the table is not there (the module is off, or this process is being started again), nobody has a ruleset.
  """

  use GenServer

  alias Bezgelor.Hooks.PlayerDeath
  alias Bezgelor.Module.Api
  alias BezgelorMod.Rulesets
  alias BezgelorMod.Rulesets.{Run, Ruleset, Runs, Texts}

  require Logger

  @table :bezgelor_mod_rulesets_active

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  # -- Reading, from any process -------------------------------------------------------------------------

  @doc "The character's active rulesets. Reads memory only."
  @spec active(integer() | nil) :: [Ruleset.id()]
  def active(character_id) when is_integer(character_id) do
    with true <- :ets.whereis(@table) != :undefined,
         [{_id, active, _side}] <- :ets.lookup(@table, character_id) do
      active
    else
      _ -> []
    end
  end

  def active(_character_id), do: []

  @doc "The side whose beasts the character hunts in its Boaring Adventure, or nil. Reads memory only."
  @spec side(integer() | nil) :: String.t() | nil
  def side(character_id) when is_integer(character_id) do
    with true <- :ets.whereis(@table) != :undefined,
         [{_id, _active, side}] <- :ets.lookup(@table, character_id) do
      side
    else
      _ -> nil
    end
  end

  def side(_character_id), do: nil

  @doc "The characters with an active run of `ruleset`."
  @spec characters(Ruleset.id()) :: [integer()]
  def characters(ruleset) do
    if :ets.whereis(@table) == :undefined,
      do: [],
      else: for({id, active, _side} <- :ets.tab2list(@table), ruleset in active, do: id)
  end

  # -- Changing ------------------------------------------------------------------------------------------

  @doc """
  Start a run. What a run asks of a character is looked at by the caller; here only what two requests at once could get
  wrong: a ruleset is had once, and two that exclude each other are not had together. `data` is kept with the run.
  """
  @spec join(integer(), Ruleset.id(), pos_integer(), map()) ::
          {:ok, Run.t()} | {:error, :had_it | {:conflict, Ruleset.id()} | :failed}
  def join(character_id, ruleset, level, data \\ %{}),
    do: GenServer.call(__MODULE__, {:join, character_id, ruleset, level, data})

  @doc "Leave a ruleset now, or after `minutes`: `:left`, or `{:leaving, at}`."
  @spec leave(integer(), Ruleset.id(), pos_integer() | nil, non_neg_integer()) ::
          :left | {:leaving, DateTime.t()} | {:error, :not_active | :failed}
  def leave(character_id, ruleset, level, minutes \\ 0),
    do: GenServer.call(__MODULE__, {:leave, character_id, ruleset, level, minutes})

  @doc "A Hardcore death: written down first, then told to the character and to the others with the ruleset."
  @spec fall(PlayerDeath.t()) :: :ok | {:error, :failed}
  def fall(%PlayerDeath{} = death), do: GenServer.call(__MODULE__, {:fall, death})

  @doc "The character has reached the last level of a ruleset: its rules lift."
  @spec finish(integer(), Ruleset.id(), pos_integer()) :: :ok | {:error, :not_active | :failed}
  def finish(character_id, ruleset, level),
    do: GenServer.call(__MODULE__, {:finish, character_id, ruleset, level})

  @doc "Give a Hardcore run back that ended by a fault of the server; `by` is the account that did it."
  @spec restore(integer(), String.t()) :: :ok | {:error, :not_fallen | :failed}
  def restore(character_id, by), do: GenServer.call(__MODULE__, {:restore, character_id, by})

  @doc "A deleted character leaves what it was in, and is listed nowhere."
  @spec deleted(integer(), pos_integer() | nil) :: :ok | {:error, :failed}
  def deleted(character_id, level),
    do: GenServer.call(__MODULE__, {:deleted, character_id, level})

  # -- Server --------------------------------------------------------------------------------------------

  # The runs are read before the process counts as started, so no filter sees an empty table that is not. When they
  # cannot be read the module does not start, and the registry says why.
  @impl true
  def init(_opts) do
    runs = Runs.active(BezgelorCore.Realm.id())
    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])

    for {character_id, runs} <- Enum.group_by(runs, & &1.character_id) do
      :ets.insert(@table, row(character_id, runs))
    end

    for %Run{leave_at: %DateTime{} = at} = run <- runs, do: wait(run, at)

    {:ok, %{}}
  end

  @impl true
  def handle_call(request, from, state) do
    change(request, from, state)
  rescue
    # A fault never ends a run, nor the process the others are kept by.
    error ->
      Logger.error("rulesets: #{elem(request, 0)} failed: #{Exception.message(error)}")
      {:reply, {:error, :failed}, state}
  end

  defp change({:join, character_id, ruleset, level, data}, _from, state) do
    answer =
      case Rulesets.Rules.conflict(ruleset, active(character_id)) do
        nil -> Runs.start(BezgelorCore.Realm.id(), character_id, ruleset, level, data)
        other -> {:error, {:conflict, other}}
      end

    with {:ok, _run} <- answer, do: refresh(character_id)
    {:reply, answer, state}
  end

  defp change({:leave, character_id, ruleset, level, 0}, _from, state) do
    {:reply, close(character_id, ruleset, "left", level), state}
  end

  defp change({:leave, character_id, ruleset, _level, minutes}, _from, state) do
    answer =
      case Runs.get(character_id, ruleset) do
        # Asked again: the time that was set stays.
        %Run{state: "active", leave_at: %DateTime{} = at} ->
          {:leaving, at}

        %Run{state: "active"} = run ->
          at = DateTime.add(DateTime.utc_now(:second), minutes * 60)

          with {:ok, run} <- Runs.leave_at(run, at) do
            wait(run, at)
            {:leaving, at}
          end

        _ ->
          {:error, :not_active}
      end

    {:reply, answer, state}
  end

  defp change({:fall, death}, _from, state) do
    data = Texts.fall_data(death)

    with %Run{state: "active"} = run <- Runs.get(death.character_id, :hardcore),
         {:ok, run} <- Runs.finish(run, "fallen", death.level, data) do
      refresh(death.character_id)
      tell(death.character_id, Texts.you_fell(run))
      announce(:hardcore, Texts.fell(death.name, run), death.character_id)
    end

    {:reply, :ok, state}
  end

  defp change({:finish, character_id, ruleset, level}, _from, state) do
    answer = close(character_id, ruleset, "finished", level)
    {:reply, if(answer == :left, do: :ok, else: answer), state}
  end

  defp change({:restore, character_id, by}, _from, state) do
    answer =
      with %Run{state: "fallen"} = run <- Runs.get(character_id, :hardcore),
           {:ok, _run} <- Runs.restore(run, by) do
        refresh(character_id)
        tell(character_id, "Your Hardcore run has been given back. Its rules apply again.")
        :ok
      else
        _ -> {:error, :not_fallen}
      end

    {:reply, answer, state}
  end

  defp change({:deleted, character_id, level}, _from, state) do
    Runs.list(character_id, false)
    for %Run{state: "active"} = run <- Runs.of(character_id), do: Runs.finish(run, "left", level)
    refresh(character_id)
    {:reply, :ok, state}
  end

  # The time to leave has come. A run that fell, was finished or ended otherwise meanwhile is not active any more.
  @impl true
  def handle_info({:leave, run_id, character_id, ruleset}, state) do
    case Runs.get(character_id, ruleset) do
      %Run{id: ^run_id, state: "active", leave_at: %DateTime{} = at} = run ->
        if DateTime.compare(at, DateTime.utc_now()) == :gt do
          wait(run, at)
        else
          level = Map.get(BezgelorDb.Characters.levels([character_id]), character_id)

          if close(character_id, ruleset, "left", level) == :left,
            do: tell(character_id, Texts.left(Ruleset.get(ruleset)))
        end

      _ ->
        :ok
    end

    {:noreply, state}
  rescue
    error ->
      Logger.error("rulesets: leaving failed, trying again: #{Exception.message(error)}")
      Process.send_after(self(), {:leave, run_id, character_id, ruleset}, :timer.minutes(1))
      {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp close(character_id, ruleset, how, level) do
    with %Run{state: "active"} = run <- Runs.get(character_id, ruleset),
         {:ok, _run} <- Runs.finish(run, how, level) do
      refresh(character_id)
      :left
    else
      _ -> {:error, :not_active}
    end
  end

  # The table says what the database says.
  defp refresh(character_id) do
    case character_id |> Runs.of() |> Enum.filter(&(&1.state == "active")) do
      [] -> :ets.delete(@table, character_id)
      runs -> :ets.insert(@table, row(character_id, runs))
    end
  end

  defp row(character_id, runs),
    do: {character_id, known(runs), Enum.find_value(runs, & &1.data["side"])}

  defp known(runs) do
    names = Enum.map(runs, & &1.ruleset)
    Enum.filter(Ruleset.ids(), &(Atom.to_string(&1) in names))
  end

  defp wait(run, at) do
    ms = max(DateTime.diff(at, DateTime.utc_now(), :millisecond), 0)
    ruleset = Ruleset.from_string(run.ruleset)
    Process.send_after(self(), {:leave, run.id, run.character_id, ruleset}, ms)
  end

  defp tell(character_id, text), do: Api.tell(Rulesets.ctx(), character_id, text)

  @doc "Say a line to every character with the ruleset, but for `except`."
  @spec announce(Ruleset.id(), String.t(), integer()) :: :ok
  def announce(ruleset, text, except) do
    ctx = Rulesets.ctx()
    for id <- characters(ruleset), id != except, do: Api.tell(ctx, id, text)
    :ok
  end
end
