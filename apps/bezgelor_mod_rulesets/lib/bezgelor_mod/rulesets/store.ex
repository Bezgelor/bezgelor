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
  alias BezgelorMod.Rulesets.{Fellowships, Run, Ruleset, Runs, Texts}

  require Logger

  @table :bezgelor_mod_rulesets_active
  @together :together_forever
  # How long an invitation to a fellowship waits for its answer.
  @invite_minutes 5

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  # -- Reading, from any process -------------------------------------------------------------------------

  @doc "The character's active rulesets. Reads memory only."
  @spec active(integer() | nil) :: [Ruleset.id()]
  def active(character_id) when is_integer(character_id) do
    with true <- :ets.whereis(@table) != :undefined,
         [{_id, active, _side, _mates}] <- :ets.lookup(@table, character_id) do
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
         [{_id, _active, side, _mates}] <- :ets.lookup(@table, character_id) do
      side
    else
      _ -> nil
    end
  end

  def side(_character_id), do: nil

  @doc "The others of the character's fellowship, or nil when it has none. Reads memory only."
  @spec mates(integer() | nil) :: [integer()] | nil
  def mates(character_id) when is_integer(character_id) do
    with true <- :ets.whereis(@table) != :undefined,
         [{_id, _active, _side, mates}] <- :ets.lookup(@table, character_id) do
      mates
    else
      _ -> nil
    end
  end

  def mates(_character_id), do: nil

  @doc "The others of the character's fellowship who are still levelling with it: who has finished is not waited for."
  @spec awaited(integer() | nil) :: [integer()] | nil
  def awaited(character_id) do
    with [_ | _] = mates <- mates(character_id),
         do: Enum.filter(mates, &(@together in active(&1)))
  end

  @doc "Are the two in one fellowship? Also when one of them has finished and has no ruleset any more."
  @spec mates?(integer() | nil, integer() | nil) :: boolean()
  def mates?(a, b), do: b in (mates(a) || []) or a in (mates(b) || [])

  @doc "The characters with an active run of `ruleset`."
  @spec characters(Ruleset.id()) :: [integer()]
  def characters(ruleset) do
    if :ets.whereis(@table) == :undefined,
      do: [],
      else: for({id, active, _side, _mates} <- :ets.tab2list(@table), ruleset in active, do: id)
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

  @doc "How many minutes an invitation to a fellowship can be accepted."
  @spec invite_minutes() :: pos_integer()
  def invite_minutes, do: @invite_minutes

  @doc """
  Ask `character_id` to join the fellowship of `from`, under the rulesets `shared` as well. One at a time: until it is
  answered or its time is over, nobody else can ask.
  """
  @spec invite(integer(), integer(), [Ruleset.id()]) :: :ok | {:error, :asked | :failed}
  def invite(from, character_id, shared),
    do: GenServer.call(__MODULE__, {:invite, from, character_id, shared})

  @doc "The open invitation of a character, or nil."
  @spec invitation(integer()) :: %{from: integer(), shared: [Ruleset.id()]} | nil
  def invitation(character_id), do: GenServer.call(__MODULE__, {:invitation, character_id})

  @doc """
  Accept the open invitation: the rulesets in `data` begin (each with what is kept with its run) and the character is in
  the fellowship, or nothing changes. Answers who the others are.
  """
  @spec accept(integer(), pos_integer(), %{Ruleset.id() => map()}) ::
          {:ok, [integer()]} | {:error, :none | :full | :gone | :in_one | :had_it | :failed}
  def accept(character_id, level, data),
    do: GenServer.call(__MODULE__, {:accept, character_id, level, data})

  # -- Server --------------------------------------------------------------------------------------------

  # The runs are read before the process counts as started, so no filter sees an empty table that is not. When they
  # cannot be read the module does not start, and the registry says why.
  @impl true
  def init(_opts) do
    realm = BezgelorCore.Realm.id()
    runs = Runs.active(realm)
    fellowships = Fellowships.all(realm) |> Enum.group_by(&elem(&1, 1), &elem(&1, 0))

    mates =
      for {_id, members} <- fellowships, id <- members, into: %{}, do: {id, members -- [id]}

    :ets.new(@table, [:named_table, :protected, :set, read_concurrency: true])

    for {character_id, runs} <- Enum.group_by(runs, & &1.character_id) do
      :ets.insert(@table, row(character_id, runs, mates[character_id]))
    end

    for %Run{leave_at: %DateTime{} = at} = run <- runs, do: wait(run, at)

    {:ok, %{invites: %{}}}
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
    part(character_id)
    refresh(character_id)
    {:reply, :ok, state}
  end

  defp change({:invite, from, character_id, shared}, _from, state) do
    if open(state, character_id) do
      {:reply, {:error, :asked}, state}
    else
      until = System.monotonic_time(:second) + @invite_minutes * 60
      invites = Map.put(state.invites, character_id, %{from: from, shared: shared, until: until})
      {:reply, :ok, %{state | invites: invites}}
    end
  end

  defp change({:invitation, character_id}, _from, state),
    do: {:reply, open(state, character_id), state}

  defp change({:accept, character_id, level, data}, _from, state) do
    case open(state, character_id) do
      nil ->
        {:reply, {:error, :none}, state}

      %{from: from} ->
        answer = Runs.together(fn -> join_fellowship(from, character_id, level, data) end)

        with {:ok, mates} <- answer, do: Enum.each([character_id | mates], &refresh/1)
        {:reply, answer, %{state | invites: Map.delete(state.invites, character_id)}}
    end
  end

  # In one transaction. Who asked may have left meanwhile, and others may have come.
  defp join_fellowship(from, character_id, level, data) do
    realm = BezgelorCore.Realm.id()
    unless @together in active(from), do: throw({:undo, :gone})
    if Fellowships.of(character_id), do: throw({:undo, :in_one})

    members =
      case Fellowships.of(from) do
        nil -> []
        fellowship -> Enum.map(fellowship.members, & &1.character_id)
      end

    if length(members) >= Rulesets.settings_now().fellowship_size, do: throw({:undo, :full})

    for {ruleset, kept} <- data do
      with {:error, why} <- Runs.start(realm, character_id, ruleset, level, kept),
           do: throw({:undo, why})
    end

    id = if members == [], do: Fellowships.found(realm, from), else: Fellowships.of(from).id
    Fellowships.add(id, character_id)
    if members == [], do: [from], else: members
  end

  defp open(state, character_id) do
    with %{until: until} = invite <- state.invites[character_id],
         true <- until > System.monotonic_time(:second) do
      Map.take(invite, [:from, :shared])
    else
      _ -> nil
    end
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
      # Who finishes stays in the fellowship, and is not waited for any more.
      if ruleset == @together and how == "left", do: part(character_id)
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
      runs -> :ets.insert(@table, row(character_id, runs, others(character_id)))
    end
  end

  defp row(character_id, runs, mates),
    do: {character_id, known(runs), Enum.find_value(runs, & &1.data["side"]), mates}

  defp others(character_id) do
    with %{members: members} <- Fellowships.of(character_id),
         do: for(%{character_id: id} <- members, id != character_id, do: id)
  end

  # Out of its fellowship, if it is in one, which the others hear of.
  defp part(character_id) do
    mates = others(character_id) || []
    Fellowships.remove(character_id)
    name = BezgelorDb.Characters.names_by_id([character_id])[character_id] || "A member"

    for id <- mates do
      refresh(id)
      tell(id, "#{name} is no longer in your fellowship.")
    end
  end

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
