defmodule Bezgelor.Runs.Outbox do
  @moduledoc """
  Writes the feed (docs/design/run-feed.md): the batches of all runs, in one insert a few times a
  second, and changes to public listings.

  It is the only writer. That is what lets a client remember a single number: a line is there before
  one with a higher number is.

  ## Numbers

  They start with the clock, in milliseconds, and each is higher than the one before. A database
  that was lost or made anew goes on above the old one's numbers.

  ## When the database does not answer

  Lines wait here and are written later, with the numbers they have. A run hears of a batch only
  once it is written (`{:kept, n}`), and holds a limited number until then (`Bezgelor.Runs.Run`), so
  what waits here is limited too. No zone notices.

  ## Public or not

  Whether a run is public stays for good as well, the latest line for each run: a client that was away
  longer than batches are kept has to hear that its group took a run back.
  """

  use GenServer

  alias Bezgelor.Runs.{Lines, Readers, Repo}

  require Logger

  @write_ms 250
  @again_ms 5_000
  @tidy_ms 10 * 60_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Put a batch into the feed. `events`: their JSON, joined with commas. `last?`: a run with a boss fight is over with it. The caller gets `{:kept, 1}` once it is written."
  @spec put(Ecto.UUID.t(), non_neg_integer(), iodata(), boolean()) :: :ok
  def put(run, n, events, last? \\ false) do
    body =
      IO.iodata_to_binary([
        ~s("run":"),
        run,
        ~s(","n":),
        to_string(n),
        ~s(,"events":[),
        events,
        "]"
      ])

    GenServer.cast(__MODULE__, {:put, self(), body, %{about: run, first: n == 0, last: last?}})
  end

  @doc "Say whether a run is public. Answers once it is written."
  @spec set_public(Ecto.UUID.t(), boolean()) :: :ok | {:error, :down}
  def set_public(run, on?) when is_boolean(on?) do
    GenServer.call(__MODULE__, {:public, run, on?})
  catch
    :exit, _ -> {:error, :down}
  end

  # -- server ----------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Process.flag(:trap_exit, true)
    Logger.metadata(service: :runs)

    {:ok,
     %{
       open?: false,
       last: 0,
       waiting: [],
       from: [],
       trouble?: false,
       timer: nil,
       tidy?: Keyword.get(opts, :tidy, true)
     }, {:continue, :open}}
  end

  @impl true
  def handle_continue(:open, state), do: {:noreply, open(state)}

  defp open(state) do
    Ecto.Migrator.run(Repo, Application.app_dir(:bezgelor_runs, "priv/repo/migrations"), :up,
      all: true,
      log: false
    )

    last = Lines.last()
    Readers.put_size(Lines.size())
    Readers.news(last)
    Readers.put_state(:up)
    if state.trouble?, do: Logger.info("[Runs] the feed's database answers again")

    if state.tidy?, do: Process.send_after(self(), :tidy, 60_000)

    write(%{state | open?: true, last: max(last, state.last), trouble?: false})
  rescue
    error -> trouble(state, error, :open)
  catch
    :exit, reason -> trouble(state, reason, :open)
  end

  @impl true
  def handle_cast({:put, pid, body, marks}, state) do
    state = state |> add(body, marks) |> Map.update!(:from, &[pid | &1])
    {:noreply, soon(state)}
  end

  @impl true
  def handle_call({:public, run, on?}, _from, state) do
    body = ~s("run":#{Jason.encode!(run)},"public":#{on?})
    state = state |> add(body, %{about: run, forever: true}) |> write()
    # (when it could not be written it waits with the others, and is written later)
    {:reply, if(state.waiting == [], do: only_newest(run), else: {:error, :down}), state}
  end

  @impl true
  def handle_info(:write, state), do: {:noreply, write(%{state | timer: nil})}
  def handle_info(:open, state), do: {:noreply, open(state)}

  def handle_info(:tidy, state) do
    Process.send_after(self(), :tidy, @tidy_ms)
    # (it may take a while, and has a connection of its own)
    Task.start(fn ->
      Process.flag(:priority, :low)
      gone = Lines.tidy(Readers.size(), Readers.tidied())
      Readers.put_tidied(gone.upto)
      Readers.add_size(-gone.lines, -gone.bytes)
    end)

    {:noreply, state}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @impl true
  def terminate(_reason, state), do: write(state)

  # -- writing ---------------------------------------------------------------------------

  defp add(state, body, more) do
    seq = max(state.last + 1, System.os_time(:millisecond))

    line = %{
      seq: seq,
      body: body,
      bytes: byte_size(body),
      about: nil,
      forever: false,
      first: false,
      last: false
    }

    %{state | last: seq, waiting: [Map.merge(line, more) | state.waiting]}
  end

  defp soon(%{timer: nil} = state),
    do: %{state | timer: Process.send_after(self(), :write, @write_ms)}

  defp soon(state), do: state

  defp write(%{waiting: []} = state), do: state
  defp write(%{open?: false} = state), do: state

  defp write(state) do
    Lines.insert(Enum.reverse(state.waiting))
    batches = Enum.reject(state.waiting, & &1.forever)
    Readers.add_size(length(batches), Enum.sum_by(batches, & &1.bytes))
    Readers.news(hd(state.waiting).seq)
    Readers.put_state(:up)
    for {pid, n} <- Enum.frequencies(state.from), do: send(pid, {:kept, n})
    if state.trouble?, do: Logger.info("[Runs] the feed's database answers again")
    %{state | waiting: [], from: [], trouble?: false}
  rescue
    error -> trouble(state, error, :write)
  catch
    :exit, reason -> trouble(state, reason, :write)
  end

  # (it is written; an older line that stays there comes before it, so it changes nothing)
  defp only_newest(run) do
    Lines.only_newest(run)
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  # Said once, tried again every few seconds.
  defp trouble(state, error, again) do
    Readers.put_state(:down)

    unless state.trouble? do
      said = if is_exception(error), do: Exception.message(error), else: inspect(error, limit: 5)

      Logger.error(
        "[Runs] the feed's database does not answer; runs are held back and lose detail: #{said}"
      )
    end

    if again == :open or state.timer == nil do
      timer = Process.send_after(self(), again, @again_ms)
      %{state | trouble?: true, timer: if(again == :write, do: timer, else: state.timer)}
    else
      %{state | trouble?: true}
    end
  end
end
