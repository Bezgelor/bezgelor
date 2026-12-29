defmodule BezgelorWorld.LiveEvents.Calendar do
  @moduledoc """
  The dates of the live events (docs/design/live-events.md): the layer over
  `BezgelorWorld.LiveEvents` that turns events on and off by date.

  The rules are `apps/bezgelor_data/priv/data/designed_event_calendar.json`, or the file
  `config :bezgelor_world, :live_event_calendar` names (`LIVE_EVENT_CALENDAR` in a release;
  `false` or `off` for no calendar). Each rule is an `event` id, a `start` and an `end` day (both
  count), `yearly` (the days are then `MM-DD` and may run over the new year; else `YYYY-MM-DD`)
  and `utc_offset_hours`, the offset whose midnight bounds the days (0 unless given). The offset is fixed,
  not a time zone: Winterfest's -8 is Pacific Standard Time, which holds from November to March, so
  daylight saving does not touch that rule; a rule that crosses a change of clocks would be an
  hour out on one side. Shade's Eve crosses it in some years, so a second rule names its last day at -8.

  One process checks as it starts and then every minute, and passes what should be on to
  `LiveEvents.schedule/1`. Events the configuration names (`LIVE_EVENTS`) and GM overrides stay in
  force beside it.
  """

  use GenServer

  alias BezgelorWorld.LiveEvents

  require Logger

  @file_name "designed_event_calendar.json"
  @default_interval_ms 60_000
  # A leap year, so a yearly rule may name 29 February.
  @leap_year 2000

  @type rule :: %{
          event: String.t(),
          yearly: boolean(),
          start: Date.t(),
          finish: Date.t(),
          utc_offset_hours: integer()
        }

  @doc "Is there a calendar (`config :bezgelor_world, :live_event_calendar` not false)?"
  @spec enabled?() :: boolean()
  def enabled?,
    do: Application.get_env(:bezgelor_world, :live_event_calendar) not in [false, "off"]

  @doc "The calendar's rules, read from its file."
  @spec rules() :: [rule()]
  def rules do
    path =
      case Application.get_env(:bezgelor_world, :live_event_calendar) do
        path when is_binary(path) and path != "off" -> path
        _ -> Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @file_name)
      end

    with {:ok, body} <- File.read(path),
         {:ok, json} <- Jason.decode(body) do
      parse(json)
    else
      error ->
        Logger.warning("[LiveEvent] calendar #{path} not read: #{inspect(error)}")
        []
    end
  end

  @doc false
  def parse(%{"rules" => rules}) when is_list(rules) do
    Enum.flat_map(rules, fn raw ->
      case rule(raw) do
        {:ok, rule} ->
          [rule]

        :error ->
          Logger.warning("[LiveEvent] calendar rule not understood, left out: #{inspect(raw)}")
          []
      end
    end)
  end

  def parse(_), do: []

  defp rule(%{"event" => event, "start" => first, "end" => last} = raw) when is_binary(event) do
    yearly = raw["yearly"] == true
    offset = raw["utc_offset_hours"] || 0

    with true <- is_integer(offset),
         {:ok, first} <- day(first, yearly),
         {:ok, last} <- day(last, yearly),
         # A yearly rule may end before it starts: it runs over the new year.
         true <- yearly or Date.compare(first, last) != :gt do
      {:ok, %{event: event, yearly: yearly, start: first, finish: last, utc_offset_hours: offset}}
    else
      _ -> :error
    end
  end

  defp rule(_), do: :error

  defp day(text, yearly) when is_binary(text) do
    text = if yearly, do: "#{@leap_year}-#{text}", else: text

    case Date.from_iso8601(text) do
      {:ok, date} -> {:ok, date}
      _ -> :error
    end
  end

  defp day(_, _), do: :error

  @doc "The ids of the events whose rules cover the moment `now` (UTC)."
  @spec on([rule()], DateTime.t()) :: [String.t()]
  def on(rules, %DateTime{} = now) do
    for(rule <- rules, covers?(rule, now), do: rule.event) |> Enum.uniq()
  end

  defp covers?(rule, now) do
    today = now |> DateTime.add(rule.utc_offset_hours * 3600) |> DateTime.to_date()

    if rule.yearly do
      day = {today.month, today.day}
      first = {rule.start.month, rule.start.day}
      last = {rule.finish.month, rule.finish.day}

      if first <= last,
        do: day >= first and day <= last,
        else: day >= first or day <= last
    else
      Date.compare(today, rule.start) != :lt and Date.compare(today, rule.finish) != :gt
    end
  end

  # -- the process ------------------------------------------------------------------------

  @doc "Options: `name`, `interval_ms`, `clock` (a function giving the UTC time; for tests)."
  def start_link(opts \\ []) do
    server = if name = Keyword.get(opts, :name, __MODULE__), do: [name: name], else: []
    GenServer.start_link(__MODULE__, opts, server)
  end

  @impl true
  def init(opts) do
    state = %{
      rules: rules(),
      interval_ms: Keyword.get(opts, :interval_ms, @default_interval_ms),
      clock: Keyword.get(opts, :clock, &DateTime.utc_now/0)
    }

    {:ok, state, {:continue, :check}}
  end

  @impl true
  def handle_continue(:check, state), do: {:noreply, check(state)}

  @impl true
  def handle_info(:check, state), do: {:noreply, check(state)}

  # A check that fails (a zone that does not answer while an event closes, a clock that raises) is
  # logged and the next tick comes as usual: the calendar must never take the world's supervisor down
  # with it. (The switch itself is set before the zones and the instances are told, so a failure after it
  # leaves the event switched and the next tick has nothing to repeat.)
  defp check(state) do
    try do
      LiveEvents.schedule(on(state.rules, state.clock.()))
    rescue
      error -> Logger.error("[LiveEvent] calendar check failed: #{Exception.format(:error, error, __STACKTRACE__)}")
    catch
      kind, reason -> Logger.error("[LiveEvent] calendar check failed: #{inspect({kind, reason})}")
    end

    Process.send_after(self(), :check, state.interval_ms)
    state
  end
end
