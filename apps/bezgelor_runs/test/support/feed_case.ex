defmodule Bezgelor.Runs.FeedCase do
  @moduledoc """
  Tests of the feed with its real database (docs/design/run-feed.md). `start_feed/1` turns recording on and
  starts what the server starts, on an empty feed. `run/2` is a run whose zone is the test: `tell/2`
  sends notes as a zone does, and `lines/1` reads the feed as a client does.
  """

  use ExUnit.CaseTemplate

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Directory, Feed, FeedSchema, Outbox, Readers, Repo}

  using do
    quote do
      use BezgelorDb.DataCase, async: false
      import Bezgelor.Runs.FeedCase
      import Ecto.Query
      alias Bezgelor.Runs
      alias Bezgelor.Runs.{Directory, Feed, Lines, Outbox, Readers, Run}
      alias Bezgelor.Runs.Repo, as: FeedRepo
    end
  end

  defmodule Names do
    @moduledoc false
    def place(%{kind: :bosses, boss: boss}), do: creature(boss)
    def place(_), do: "Stormtalon's Lair"
    def creature(id), do: "Creature #{id}"
    def ability(id), do: "Ability #{id}"
    def item(id), do: "Item #{id}"
    def encounters(_), do: %{}
  end

  @doc "Recording on, and the feed's processes. `outbox: false` leaves the outbox and what needs it out."
  def start_feed(opts \\ []) do
    before = Application.get_all_env(:bezgelor_runs)
    Application.put_env(:bezgelor_runs, :key, "test-key-of-this-feed")
    Runs.init_switches()

    on_exit(fn ->
      for {name, _} <- Application.get_all_env(:bezgelor_runs),
          do: Application.delete_env(:bezgelor_runs, name)

      Application.put_all_env(bezgelor_runs: before)
      Runs.init_switches()
    end)

    # (it is there already, except the first time)
    Repo.__adapter__().storage_up(Repo.config())
    start_supervised!(Repo)

    Ecto.Migrator.run(Repo, Application.app_dir(:bezgelor_runs, "priv/repo/migrations"), :up,
      all: true,
      log: false
    )

    Repo.query!("TRUNCATE lines")
    start_supervised!(Readers)
    if opts[:outbox] != false, do: start_supervised!({Outbox, tidy: false})
    start_supervised!(Directory)
    start_supervised!({DynamicSupervisor, strategy: :one_for_one, name: Runs.Supervisor.Runs})
    if opts[:outbox] != false, do: soon(fn -> Readers.latest() end)
    :ok
  end

  @doc "Start a run's process. `about` and `with` (what it asks) go on top of a dungeon with nobody known."
  def run(about \\ %{}, with \\ %{}) do
    key = {382, System.unique_integer([:positive])}
    counter = :counters.new(2, [])

    zone =
      spawn(fn ->
        receive(
          do: (
            :crash -> exit(:boom)
            :stop -> :ok
          )
        )
      end)

    about =
      Map.merge(
        %{world_id: 382, kind: :instance, difficulty: 0, version: "1.2.15", names: Names},
        about
      )

    test = self()

    asks = %{
      people: fn ids -> Map.new(ids, &{&1, %{}}) end,
      put_run: fn run -> send(test, {:put_run, run}) && :ok end
    }

    {:ok, pid} =
      DynamicSupervisor.start_child(
        Runs.Supervisor.Runs,
        {Runs.Run,
         Map.merge(asks, Map.merge(with, %{key: key, zone: zone, about: about, counter: counter}))}
      )

    %{pid: pid, counter: counter, zone: zone, key: key, seq: 0, id: :sys.get_state(pid).id}
  end

  @doc "Send notes (oldest first) as the zone's next bundle; `lost`: how many it had to leave out."
  def tell(run, notes, lost \\ 0) do
    Directory.send_notes(run.pid, run.counter, run.seq, lost, Enum.reverse(notes))
    %{run | seq: run.seq + 1}
  end

  @doc "What a client gets: the decoded lines after `seq`, all of them."
  def lines(seq \\ 0, wait \\ 0) do
    {:ok, %{lines: lines}} = Feed.read(seq, wait)
    lines = Enum.map(lines, &(&1 |> IO.iodata_to_binary() |> Jason.decode!()))
    if lines == [], do: [], else: lines ++ lines(List.last(lines)["seq"])
  end

  @doc "The events of one run in the feed, checked: batches without a gap, and every event as the schema wants it."
  def events(id, after_seq \\ 0) do
    batches = Enum.filter(lines(after_seq), &(&1["run"] == id and &1["events"]))

    if after_seq == 0,
      do:
        ExUnit.Assertions.assert(
          Enum.map(batches, & &1["n"]) == Enum.to_list(0..(length(batches) - 1)//1)
        )

    events = Enum.flat_map(batches, & &1["events"])
    for event <- events, do: ExUnit.Assertions.assert(FeedSchema.complaints(event) == [])
    events
  end

  @doc "Wait until `fun` gives something true, and return it."
  def soon(fun, ms \\ 5_000) do
    cond do
      found = fun.() ->
        found

      ms <= 0 ->
        ExUnit.Assertions.flunk("it did not happen in time")

      true ->
        Process.sleep(50)
        soon(fun, ms - 50)
    end
  end
end
