defmodule BezgelorWorld.AwayDatabase do
  @moduledoc """
  A database that is away for one process, for tests: a second `Repo` at a port nobody listens on. What the process
  reads through it fails as it does when PostgreSQL is away (`DBConnection.ConnectionError`), here after some 100 ms of
  waiting for a connection. The other processes keep the test's database.

  Or one that is slow for a process (`slow/2`): each of its queries takes the given time longer.
  """

  alias BezgelorDb.Repo

  @slow :slow_database_ms
  @back_at :away_database_back_at

  @doc "The options of the away `Repo`, to be started with `start_supervised!({Repo, options})`; its `:name` is what `set/2` takes."
  @spec options() :: keyword()
  def options do
    {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
    {:ok, port} = :inet.port(socket)
    :ok = :gen_tcp.close(socket)

    [
      name: :"away_#{System.unique_integer([:positive])}",
      hostname: "127.0.0.1",
      port: port,
      pool: DBConnection.ConnectionPool,
      pool_size: 1,
      queue_target: 10,
      queue_interval: 50
    ]
  end

  @doc """
  From now on `pid` (a GenServer) reads through `repo`: an away one, or `BezgelorDb.Repo` once the database is back. With
  `for_ms` it is back by itself, with the first read that fails after that time.
  """
  @spec set(pid(), atom(), pos_integer() | nil) :: term()
  def set(pid, repo, for_ms \\ nil) do
    listen()

    in_process(pid, fn ->
      Repo.put_dynamic_repo(repo)
      if for_ms, do: Process.put(@back_at, now() + for_ms)
    end)
  end

  @doc "From now on each query of `pid` (a GenServer, or the caller) takes `ms` longer; 0 ends it."
  @spec slow(pid(), non_neg_integer()) :: :ok
  def slow(pid, ms) do
    listen()

    if pid == self(), do: Process.put(@slow, ms), else: in_process(pid, fn -> Process.put(@slow, ms) end)
    :ok
  end

  # (a slow one may have a queue)
  defp in_process(pid, fun) do
    :sys.replace_state(
      pid,
      fn state ->
        fun.()
        state
      end,
      120_000
    )
  end

  @doc false
  # Runs in the process that asked, before it has its answer.
  def queried(_event, _measurements, _metadata, _config) do
    Process.sleep(Process.get(@slow, 0))
    back_at = Process.get(@back_at)

    if back_at && now() >= back_at do
      Process.delete(@back_at)
      Repo.put_dynamic_repo(Repo)
    end
  end

  defp listen, do: :telemetry.attach(__MODULE__, [:bezgelor_db, :repo, :query], &__MODULE__.queried/4, nil)
  defp now, do: System.monotonic_time(:millisecond)
end
