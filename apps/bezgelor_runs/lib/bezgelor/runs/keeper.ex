defmodule Bezgelor.Runs.Keeper do
  @moduledoc """
  Keeps trouble with runs away from the game server. The release's applications are permanent: if
  this one's supervisor gave up, the whole server would stop. So the processes that do the work have
  a supervisor of their own, and when that one gives up, this process waits a while and starts it again.
  Until then no zone finds a run to send its notes to, and the feed says that it is down.

  `:rest_for_one`: a run numbers its batches by what the outbox has told it, and zones find it through
  the directory. When one of those starts anew, the runs of that moment end where they are.
  """

  use GenServer

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Copies, Directory, Outbox, Readers, Repo}

  require Logger

  @again_ms 30_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)
  # (a clean stop writes what the runs still have)
  def child_spec(opts),
    do: %{id: __MODULE__, start: {__MODULE__, :start_link, [opts]}, shutdown: 25_000}

  @doc false
  def children,
    do: [
      Repo,
      Readers,
      Outbox,
      Directory,
      {DynamicSupervisor, strategy: :one_for_one, name: Runs.Supervisor.Runs},
      Copies
    ]

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)

    {:ok,
     %{
       pid: nil,
       again_ms: Keyword.get(opts, :again_ms, @again_ms),
       children: Keyword.get(opts, :children)
     }, {:continue, :start}}
  end

  @impl true
  def handle_continue(:start, state), do: {:noreply, start(state)}

  @impl true
  def handle_info(:start, %{pid: nil} = state), do: {:noreply, start(state)}

  def handle_info({:EXIT, pid, reason}, %{pid: pid} = state) do
    Logger.error(
      "[Runs] everything about runs stopped and starts again in #{div(state.again_ms, 1000)} s: #{inspect(reason, limit: 5)}"
    )

    Process.send_after(self(), :start, state.again_ms)
    {:noreply, %{state | pid: nil}}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, %{pid: nil}), do: :ok
  def terminate(_reason, %{pid: pid}), do: Supervisor.stop(pid, :shutdown, 20_000)

  defp start(state) do
    case Supervisor.start_link(state.children || children(),
           strategy: :rest_for_one,
           name: Runs.Supervisor
         ) do
      {:ok, pid} ->
        %{state | pid: pid}

      {:error, reason} ->
        Logger.error("[Runs] could not start, trying again: #{inspect(reason, limit: 5)}")
        Process.send_after(self(), :start, state.again_ms)
        state
    end
  end
end
