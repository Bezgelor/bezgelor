defmodule Bezgelor.Runs.Copies do
  @moduledoc """
  Puts a run with made-up players into the feed a few times a day (docs/design/run-feed.md): one of the
  runs that ended a day or two ago, picked at random, as a run of its own that is public
  (`Bezgelor.Runs.Copy`). So clients have something to show when nobody plays in public, and need not
  know what may be shown of whom.

  It reads the feed's own database and goes through the outbox like any run, a little at a time and with a low priority.
  """

  use GenServer

  alias Bezgelor.Runs
  alias Bezgelor.Runs.{Copy, Lines, Outbox}

  require Logger

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @first_ms 15 * 60_000
  @every_ms 6 * 60 * 60_000

  @pause_ms 1_000

  @patience_ms 60_000

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    Logger.metadata(service: :runs)
    Process.flag(:priority, :low)
    Process.send_after(self(), :copy, @first_ms)
    {:ok, nil}
  end

  @impl true
  def handle_info(:copy, state) do
    Process.send_after(self(), :copy, @every_ms)
    if Runs.on?(), do: make()
    {:noreply, state, :hibernate}
  end

  def handle_info(_message, state), do: {:noreply, state}

  @doc "Make one now. Answers the copy's id, or nil when no run can be used."
  @spec make() :: Ecto.UUID.t() | nil
  def make do
    if run = Lines.finished() do
      # (first, so that whatever goes wrong with this one, it is not tried again)
      Lines.used(run)
      id = Ecto.UUID.generate()
      copy(run, id, Copy.new(), 0, 0)
      :ok = Outbox.set_public(id, true)
      id
    end
  rescue
    error ->
      Logger.warning("[Runs] no copy of an older run this time: #{Exception.message(error)}")
      nil
  end

  defp copy(run, id, copy, seq, n) do
    case Lines.of_run(run, seq) do
      [] ->
        :ok

      lines ->
        events = Enum.flat_map(lines, fn {_, body} -> Jason.decode!("{#{body}}")["events"] end)
        {events, copy} = Copy.events(copy, events)
        Outbox.put(id, n, events |> Enum.map(&Jason.encode!/1) |> Enum.intersperse(","))

        receive do
          {:kept, 1} -> :ok
        after
          @patience_ms -> raise "the feed's database does not answer"
        end

        Process.sleep(@pause_ms)
        {last, _} = List.last(lines)
        copy(run, id, copy, last, n + 1)
    end
  end
end
