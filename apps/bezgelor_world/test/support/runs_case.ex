defmodule BezgelorWorld.RunsCase do
  @moduledoc """
  Helpers for tests of the notes a zone takes for the feed of runs (docs/design/run-feed.md): `start_runs/0` turns
  recording on, with a run's process that sends every note to the test as `{:note, key, note}` and
  the run itself as `{:run, key, about}`. `watch/2` makes a zone of `CombatCase.start_zone/1` take
  notes as a dungeon's or a world boss's zone does.

  Recording is switched for the whole VM: these tests are not `async`.
  """

  import ExUnit.{Assertions, Callbacks}

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Directory, Notes}
  alias BezgelorWorld.Zone.{Instance, RunHooks}

  defmodule Relay do
    @moduledoc "A run's process that tells the test everything it is sent."
    use GenServer, restart: :temporary

    def start_link(arg), do: GenServer.start_link(__MODULE__, arg)

    @impl true
    def init(%{key: key, about: about, counter: counter}) do
      test = Application.fetch_env!(:bezgelor_runs, :test)
      send(test, {:run, key, about, self()})
      {:ok, %{key: key, counter: counter, test: test}}
    end

    @impl true
    def handle_info({:notes, seq, lost, n, notes}, state) do
      Directory.taken(state.counter, n)
      send(state.test, {:bundle, state.key, seq, lost, n})
      notes |> Enum.reverse() |> Enum.each(&send(state.test, {:note, state.key, &1}))
      {:noreply, state}
    end
  end

  @doc "Turn recording on for this test."
  def start_runs do
    before = Application.get_all_env(:bezgelor_runs)
    Application.put_all_env(bezgelor_runs: [key: "test", test: self()])
    Runs.init_switches()

    start_supervised!({DynamicSupervisor, strategy: :one_for_one, name: Runs.Supervisor.Runs},
      id: :runs
    )

    start_supervised!({Directory, run: Relay})

    on_exit(fn ->
      for {name, _} <- Application.get_all_env(:bezgelor_runs),
          do: Application.delete_env(:bezgelor_runs, name)

      Application.put_all_env(bezgelor_runs: before)
      Runs.init_switches()
    end)
  end

  @doc "`zone` takes notes from now on: `{:instance, boss ids}` or `{:bosses, boss ids}`. Its players are in the run."
  def watch({world_id, instance_id} = zone, {kind, ids}) do
    in_zone(zone, fn state ->
      Notes.watch({kind, zone, MapSet.new(ids)})
      for {guid, _} <- state.player_info, do: RunHooks.entered(state, guid)
    end)

    {world_id, instance_id}
  end

  @doc "Run `fun.(state)` in the zone's own process, where its notes are."
  def in_zone({world_id, instance_id}, fun) do
    test = self()

    zone = GenServer.whereis(Instance.via_tuple(world_id, instance_id))

    # (a run's first zone reads all its tables before it answers)
    :sys.replace_state(
      zone,
      fn state ->
        send(test, {:in_zone, fun.(state)})
        state
      end,
      60_000
    )

    assert_receive {:in_zone, result}, 5_000
    result
  end

  @doc "The next note that `fun` says true to (others stay in the mailbox). `key`: of this run."
  def note(key, kind, fun \\ fn _ -> true end, timeout \\ 5_000) do
    receive do
      {:note, ^key, note} when elem(note, 0) == kind ->
        if fun.(note), do: note, else: note(key, kind, fun, timeout)
    after
      timeout ->
        flunk("no such #{kind} note for #{inspect(key)}; waiting: #{inspect(notes(), limit: 40)}")
    end
  end

  @doc "Every note in the mailbox, after the zone has handed over what it has: `[{key, note}]`."
  def notes(wait \\ 600) do
    Process.sleep(wait)
    take([])
  end

  defp take(acc) do
    receive do
      {:note, key, note} -> take([{key, note} | acc])
    after
      0 -> Enum.reverse(acc)
    end
  end
end
