defmodule BezgelorBots.Meter do
  @moduledoc """
  How the server's half of bots is doing, for the staff page: a sample a minute for the last 24 hours, and what bots
  were refused since the server started. In memory only: a restart begins anew. What bots *did* is in the event
  stream (`Bezgelor.Events.BotStats`).
  """

  use GenServer

  alias BezgelorBots.Manager

  @minute_ms 60_000
  @kept 1_440

  def start_link(_opts), do: GenServer.start_link(__MODULE__, nil, name: __MODULE__)

  @doc "The samples, oldest first, and the refusals by reason, most first."
  @spec read() :: %{samples: [map()], refusals: [{String.t(), pos_integer()}]}
  def read, do: GenServer.call(__MODULE__, :read)

  @doc "Take a sample now (the tests; else once a minute)."
  def sample, do: GenServer.call(__MODULE__, :sample)

  @impl true
  def init(_) do
    :ets.new(__MODULE__, [:named_table, :public, write_concurrency: true])
    :telemetry.detach(__MODULE__)

    :ok =
      :telemetry.attach_many(
        __MODULE__,
        [[:bezgelor, :bot, :asked], [:bezgelor, :bot, :refused]],
        &__MODULE__.handle_event/4,
        nil
      )

    Process.send_after(self(), :sample, @minute_ms)
    {:ok, %{samples: :queue.new(), before: %{asked: 0, refused: 0}}}
  end

  @doc false
  # Runs in the bot's body.
  def handle_event([_, _, :asked], _m, _meta, _), do: count(:asked)

  def handle_event([_, _, :refused], _m, %{reason: reason}, _) do
    count(:refused)
    count({:reason, to_string(reason)})
  end

  defp count(key), do: :ets.update_counter(__MODULE__, key, 1, {key, 0})

  @impl true
  def handle_call(:read, _from, state) do
    refusals = for {{:reason, reason}, n} <- :ets.tab2list(__MODULE__), do: {reason, n}

    {:reply,
     %{
       samples: :queue.to_list(state.samples),
       refusals: Enum.sort_by(refusals, &{-elem(&1, 1), &1})
     }, state}
  end

  def handle_call(:sample, _from, state), do: {:reply, :ok, take(state)}

  @impl true
  def handle_info(:sample, state) do
    Process.send_after(self(), :sample, @minute_ms)
    {:noreply, take(state)}
  end

  def handle_info(_message, state), do: {:noreply, state}

  defp take(state) do
    status = Manager.status()
    tiers = Enum.frequencies_by(status.online, & &1.tier)
    total = Map.new([:asked, :refused], fn key -> {key, value(key)} end)

    sample = %{
      at: DateTime.utc_now(:second),
      online: length(status.online),
      hot: tiers["hot"] || 0,
      warm: tiers["warm"] || 0,
      parked: tiers["parked"] || 0,
      waiting: status.waiting,
      programs: length(BezgelorBots.programs()),
      asked: total.asked - state.before.asked,
      refused: total.refused - state.before.refused,
      memory: status.online |> Enum.map(& &1.memory) |> Enum.sum()
    }

    # For LiveDashboard and the metrics endpoint.
    :telemetry.execute(
      [:bezgelor, :bot, :population],
      Map.take(sample, [:online, :hot, :warm, :parked, :waiting, :programs, :memory]),
      %{}
    )

    samples = :queue.in(sample, state.samples)
    samples = if :queue.len(samples) > @kept, do: :queue.drop(samples), else: samples
    %{state | samples: samples, before: total}
  end

  defp value(key) do
    case :ets.lookup(__MODULE__, key) do
      [{_, n}] -> n
      [] -> 0
    end
  end
end
