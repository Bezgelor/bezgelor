defmodule Bezgelor.Runs do
  @moduledoc """
  Offers runs to other programs while they are played: dungeons, expeditions and world boss
  fights (docs/design/run-feed.md).

      zone ──notes, once a tick──▶ Run ──one batch a second──▶ Outbox ──▶ its database ──▶ Feed ◀── clients

  Off unless `config :bezgelor_runs` has a `:key` and the feed's database has an address
  (`RUN_FEED_KEY`, `RUN_FEED_DATABASE_URL`): then no process starts and no zone takes a note. Settings:

    * `:key` - clients read the feed with it.
    * `:listen` - `{ip, port}` of the feed (`BezgelorApi.Runs.Router`).
    * `:start_at` - a `DateTime`: nothing is recorded before it (players are told first).
    * `:world_bosses` - `false` leaves world bosses out.
    * `:viewer` - where players look at their runs: an https address with `{kind}` and `{id}` in it (`link/2`).
      Anything else counts as not set.
    * `:max_waiting` - the notes one run may have in its mailbox (default 20 000).
    * `:keep_days`, `:most_bytes` - how long, and up to what size, batches are kept.

  `switch/2` turns recording off and on while the server runs.
  """

  require Logger

  alias Bezgelor.Runs.{Directory, Lines, Outbox, Readers}

  @switch {__MODULE__, :switch}
  @max_waiting 20_000

  @typedoc "What can be switched: everything, or world bosses alone."
  @type part :: :all | :world_bosses

  @doc "Is the feed set up?"
  @spec configured?() :: boolean()
  def configured?, do: Application.get_env(:bezgelor_runs, :key) != nil

  @doc "The key of the feed. Only for whoever compares it."
  @spec key() :: String.t()
  def key, do: Application.fetch_env!(:bezgelor_runs, :key)

  @doc "Are runs recorded right now?"
  @spec on?() :: boolean()
  def on?, do: :persistent_term.get(@switch, %{all: false}).all and started?()

  @doc "Are world bosses recorded right now?"
  @spec world_bosses?() :: boolean()
  def world_bosses?,
    do: on?() and :persistent_term.get(@switch, %{world_bosses: false}).world_bosses

  @doc "Turn recording off or on. Zones follow within a second; a run that is going on is ended with a gap."
  @spec switch(part(), boolean()) :: :ok
  def switch(part, on?) when part in [:all, :world_bosses] and is_boolean(on?) do
    if configured?(), do: :persistent_term.put(@switch, Map.put(switches(), part, on?)), else: :ok
  end

  @doc "The switches as they are."
  @spec switches() :: %{all: boolean(), world_bosses: boolean()}
  def switches, do: :persistent_term.get(@switch, %{all: false, world_bosses: false})

  @doc false
  # By the application, before any zone starts.
  def init_switches do
    if configured?() do
      bosses? = Application.get_env(:bezgelor_runs, :world_bosses, true)
      :persistent_term.put(@switch, %{all: true, world_bosses: bosses?})

      :persistent_term.put(
        {__MODULE__, :max_waiting},
        Application.get_env(:bezgelor_runs, :max_waiting, @max_waiting)
      )
    else
      :persistent_term.erase(@switch)
    end

    :ok
  end

  @doc "The notes one run may have in its mailbox."
  @spec max_waiting() :: pos_integer()
  def max_waiting, do: :persistent_term.get({__MODULE__, :max_waiting}, @max_waiting)

  defp started? do
    case Application.get_env(:bezgelor_runs, :start_at) do
      %DateTime{} = at -> DateTime.compare(DateTime.utc_now(), at) != :lt
      _ -> true
    end
  end

  @doc "A character goes by another name (`BezgelorDb.RunFeed.set_anonymous/3`): the feed and runs that are going on follow at once."
  @spec look_again() :: :ok
  defdelegate look_again, to: Outbox, as: :look

  @doc "Tell clients that a run is public, or not any more. Answers once it is in the feed."
  @spec set_public(Ecto.UUID.t(), boolean()) :: :ok | {:error, :down}
  defdelegate set_public(run_id, on?), to: Outbox

  @doc "When recording starts, while that is still to come; otherwise nil."
  @spec starts_at() :: DateTime.t() | nil
  def starts_at, do: if(started?(), do: nil, else: Application.get_env(:bezgelor_runs, :start_at))

  @doc """
  The address of a player's, a guild's, or a run's page at the program that shows them, or nil when none is set
  (`RUN_FEED_VIEWER`). `id` is the one the feed has, so that program does not have to be asked.
  """
  @spec link(:player | :guild | :run, String.t()) :: String.t() | nil
  def link(kind, id) when kind in [:player, :guild, :run] do
    with viewer when viewer != nil <- Application.get_env(:bezgelor_runs, :viewer),
         do: fill(viewer, to_string(kind), id)
  end

  # (in one go, so that nothing in the id is taken for a place to fill)
  defp fill(viewer, kind, id) do
    Regex.replace(~r/{kind}|{id}/, viewer, fn
      "{kind}" -> kind
      "{id}" -> URI.encode(id, &URI.char_unreserved?/1)
    end)
  end

  @doc false
  # By the application: a viewer that is no https address with both places in it is left out, and the log says so.
  def check_viewer do
    viewer = Application.get_env(:bezgelor_runs, :viewer)

    if viewer != nil and not viewer?(viewer) do
      Application.delete_env(:bezgelor_runs, :viewer)

      Logger.warning(
        "Runs: RUN_FEED_VIEWER is not an https address with {kind} and {id} in it, so \"My runs\" has no links"
      )
    end

    :ok
  end

  defp viewer?(viewer) do
    with true <- is_binary(viewer) and viewer =~ "{kind}" and viewer =~ "{id}",
         {:ok, %URI{scheme: "https", host: host, userinfo: nil}} <-
           URI.new(fill(viewer, "run", "id")) do
      host not in [nil, ""]
    else
      _ -> false
    end
  end

  @doc "How long a run stays in the feed, in days. What a client has not read by then is gone."
  @spec keep_days() :: pos_integer()
  defdelegate keep_days, to: Lines

  @doc """
  Counts for the metrics page: the runs going on, the notes that wait for them, the feed's size (measured every 10
  minutes), when somebody last read, and whether the outbox can write. It asks no database.
  """
  @spec stats() :: map()
  def stats,
    do:
      Map.merge(Directory.stats(), %{
        size: Readers.size(),
        last_read: Readers.last_read(),
        state: Readers.state()
      })

  # Designed (docs/design/designed-values.md, "The feed of runs").
  @unread_s 60 * 60

  @doc "What staff should look at, for the alerts: `[{id, text}]`."
  @spec complaints(DateTime.t()) :: [{:run_feed_down | :run_feed_unread, String.t()}]
  def complaints(now \\ DateTime.utc_now()) do
    case Readers.state() do
      {:down, since} ->
        [
          {:run_feed_down,
           "Runs: the feed's database has not answered since #{clock(since)}; runs lose detail"}
        ]

      {:up, since} ->
        # (without a client since the start, count from there)
        read = Enum.max([Readers.last_read() || since, since], DateTime)

        if on?() and DateTime.diff(now, read) > @unread_s,
          do: [
            {:run_feed_unread,
             "Runs: nobody has read the feed since #{clock(read)}; runs are kept for #{keep_days()} days"}
          ],
          else: []

      nil ->
        if configured?(), do: [{:run_feed_down, "Runs: the feed is not running"}], else: []
    end
  end

  defp clock(at), do: Calendar.strftime(at, "%Y-%m-%d %H:%M UTC")
end
