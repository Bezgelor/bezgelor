defmodule BezgelorWorld.BugReport.Reports do
  @moduledoc """
  Filing a bug report (docs/design/bug-reports.md) from the Field Kit, the `/c bug`
  conversation or the client's Report a Bug window.

  `file/3` checks the rate limit, captures the context (`BezgelorWorld.BugReport.Context`),
  stores the report (`BezgelorDb.BugReports`), emits `bug.reported` and logs it. It never calls
  the `br` tracker: the sync job picks the report up later (`BezgelorWorld.BugReport.Sync`).

  ## Rate limit (designed values)

  Per account, counted from the stored reports so it survives restarts and several
  characters:

  * at least `min_gap_s` seconds between two reports (default 10);
  * at most `max_per_hour` reports in any hour (default 20).

  The chat checks the limit when a report is started, not only when it is sent, and a
  report refused at the end is kept so `/c bug yes` can send it later (`retry_after/2`).

  Both are `config :bezgelor_world, :bug_reports, min_gap_s: .., max_per_hour: ..`.
  """

  alias BezgelorDb.BugReports
  alias BezgelorDb.Schema.BugReport
  alias BezgelorWorld.BugReport.Context

  require Logger

  @default_min_gap_s 10
  @default_max_per_hour 20

  @doc "The rate limit in force: `%{min_gap_s: .., max_per_hour: ..}`."
  @spec limits() :: %{min_gap_s: pos_integer(), max_per_hour: pos_integer()}
  def limits do
    config = Application.get_env(:bezgelor_world, :bug_reports, [])

    %{
      min_gap_s: Keyword.get(config, :min_gap_s, @default_min_gap_s),
      max_per_hour: Keyword.get(config, :max_per_hour, @default_max_per_hour)
    }
  end

  @doc """
  Check whether an account may file a report now: `:ok` or `{:error, :too_soon | :rate_limited}`.
  """
  @spec check_rate(integer(), DateTime.t()) :: :ok | {:error, :too_soon | :rate_limited}
  def check_rate(account_id, now \\ DateTime.utc_now()) do
    %{min_gap_s: gap, max_per_hour: per_hour} = limits()

    cond do
      BugReports.count_since(account_id, DateTime.add(now, -3600, :second)) >= per_hour -> {:error, :rate_limited}
      too_soon?(BugReports.last_filed_at(account_id), now, gap) -> {:error, :too_soon}
      true -> :ok
    end
  end

  @doc """
  How many seconds until the account may file again: 0 when it may file now.
  """
  @spec retry_after(integer(), DateTime.t()) :: non_neg_integer()
  def retry_after(account_id, now \\ DateTime.utc_now()) do
    %{min_gap_s: gap, max_per_hour: per_hour} = limits()
    hour_ago = DateTime.add(now, -3600, :second)

    by_hour =
      if BugReports.count_since(account_id, hour_ago) >= per_hour do
        case BugReports.first_since(account_id, hour_ago) do
          nil -> 0
          first -> max(3600 - DateTime.diff(now, first, :second), 1)
        end
      else
        0
      end

    by_gap =
      case BugReports.last_filed_at(account_id) do
        nil -> 0
        last -> max(gap - DateTime.diff(now, last, :second), 0)
      end

    max(by_hour, by_gap)
  end

  defp too_soon?(nil, _now, _gap), do: false
  defp too_soon?(last, now, gap), do: DateTime.diff(now, last, :second) < gap

  @doc """
  File a report for the player whose connection session is `session`.

  `attrs` (atom keys): `:source` (`"chat"`, `"client_window"` or `"field_kit"`), `:area`, `:issue`,
  `:subcategory_id`, `:quest_id`, `:challenge_id`, `:target_creature_id`, `:ability_id`, `:description`. For a
  report started from a quest, `:origin` (`"tracker"`, `"why"`), `:objective` (the step, 0-based)
  and `:why` (the "why" answer's lines), kept in the context under `"tracker"`.
  Returns `{:ok, report}` or `{:error, :too_soon | :rate_limited | :empty | :too_long | :no_account}`.
  """
  @spec file(map(), map(), keyword()) :: {:ok, BugReport.t()} | {:error, atom()}
  def file(session, attrs, opts \\ []) do
    account_id = session[:account_id]
    source = Map.get(attrs, :source, "chat")
    description = attrs |> Map.get(:description, "") |> to_string() |> String.trim()

    with :ok <- check_account(account_id),
         :ok <- check_text(description, attrs),
         :ok <- check_rate(account_id, Keyword.get(opts, :now, DateTime.utc_now())) do
      store(session, attrs, source, description, opts)
    else
      {:error, reason} = error ->
        Logger.warning("[BugReport] report refused: #{reason}")

        Bezgelor.Events.emit(:bug_refused, %{
          account_id: account_id,
          character_id: session[:character_id],
          source: source,
          reason: reason
        })

        error
    end
  end

  # Distinct add-on errors filed per connection (a designed value); the same error again answers
  # with the report already filed.
  @max_addon_errors 10

  # New add-on error reports per account in any hour (a designed value; bez-aj2k). Counted from the
  # stored reports, so relogging or switching characters does not reset it, as the per-connection
  # limit above does. An error that joins a report already open (`file_addon_error/2`) adds no
  # report and does not count. `config :bezgelor_world, :bug_reports, max_addon_errors_per_hour:`.
  @default_max_addon_errors_per_hour 30

  @doc "New add-on error reports an account may file in any hour."
  @spec max_addon_errors_per_hour() :: pos_integer()
  def max_addon_errors_per_hour do
    :bezgelor_world
    |> Application.get_env(:bug_reports, [])
    |> Keyword.get(:max_addon_errors_per_hour, @default_max_addon_errors_per_hour)
  end

  @doc """
  File an error the Field Kit add-on caught in itself (its `client.error` request): source
  `field_kit_error`, area `other`, a description naming the error, and in the context under
  `"addon_error"` the message, where (file:line), the stack, the step, the add-on's version and
  how many times it happened.

  One fault is one report, so one bead: an error at the same place in the same add-on version as
  a report still open (`BezgelorDb.BugReports.open_addon_error/3`; with no place, the same
  message) joins that report, whoever sent it, which counts it (`"reports"`) and keeps its message
  among a few distinct ones (`"messages"`, `BezgelorDb.BugReports.add_addon_error/2`), instead of
  filing another.

  The player's report limits do not apply. Instead one connection files at most
  #{@max_addon_errors} distinct errors, the same message at the same place again returns the report
  it already filed (the session remembers them, `:field_kit_errors`), and one account files at most
  `max_addon_errors_per_hour/0` new reports in any hour.

  Returns `{:ok, report_id, session}` or
  `{:error, :too_many | :rate_limited | :no_account | :invalid}`.
  """
  @spec file_addon_error(map(), map()) :: {:ok, integer(), map()} | {:error, atom()}
  def file_addon_error(session, error) do
    filed = session[:field_kit_errors] || %{}
    key = {error[:where], error[:message]}

    who = session[:character_name] || "?"

    # Every field but the name comes from the add-on: inspected, so a newline in it cannot start a
    # line of its own in the log.
    Logger.warning(
      "[FieldKit] add-on #{log_text(error[:version])} error for #{who}: #{log_text(error[:message])} " <>
        "at #{log_text(error[:where])} (#{log_text(error[:step])}, #{log_text(error[:count] || 1)}x)"
    )

    cond do
      Map.has_key?(filed, key) ->
        {:ok, Map.fetch!(filed, key), session}

      map_size(filed) >= @max_addon_errors ->
        {:error, :too_many}

      not is_integer(session[:account_id]) ->
        {:error, :no_account}

      true ->
        join_or_file_addon_error(session, error, filed, key)
    end
  end

  defp join_or_file_addon_error(session, error, filed, key) do
    remember = fn id -> {:ok, id, Map.put(session, :field_kit_errors, Map.put(filed, key, id))} end
    hour_ago = DateTime.add(DateTime.utc_now(), -3600, :second)

    case BugReports.open_addon_error(error[:where], error[:version], error[:message]) do
      %BugReport{} = report ->
        case BugReports.add_addon_error(report, error[:message]) do
          {:ok, report} -> remember.(report.id)
          {:error, _} -> {:error, :invalid}
        end

      nil ->
        if BugReports.count_addon_errors_since(session[:account_id], hour_ago) >=
             max_addon_errors_per_hour() do
          Logger.warning(
            "[FieldKit] add-on error not filed: account #{session[:account_id]} filed " <>
              "#{max_addon_errors_per_hour()} in the last hour"
          )

          {:error, :rate_limited}
        else
          case file_new_addon_error(session, error) do
            {:ok, report} -> remember.(report.id)
            {:error, _} = error -> error
          end
        end
    end
  end

  # A value from the add-on for a log line: text inspected (quotes, \n and the other escapes),
  # anything else as it is; "?" when it was left out.
  defp log_text(nil), do: "?"
  defp log_text(text) when is_binary(text), do: inspect(text, printable_limit: 500)
  defp log_text(value), do: inspect(value)

  defp file_new_addon_error(session, error) do
    context = Context.capture(session)

    addon_error =
      error
      |> Map.take([:message, :where, :stack, :step, :version, :count, :debug, :restored])
      |> Map.new(fn {k, v} -> {Atom.to_string(k), v} end)
      |> Map.put("reports", 1)

    where = if error[:where], do: " at #{error[:where]}", else: ""
    step = if error[:step], do: " (while #{error[:step]})", else: ""

    description =
      "Field Kit error: #{error[:message]}#{where}#{step}"
      |> String.slice(0, BugReport.max_description())

    row = %{
      account_id: session[:account_id],
      character_id: session[:character_id],
      character_name: session[:character_name],
      source: "field_kit_error",
      area: "other",
      description: description,
      world_id: session[:world_id],
      zone_id: get_in(context, ["world", "zone_id"]) || session[:zone_id],
      context: Map.put(context, "addon_error", addon_error)
    }

    store_row(row, "field_kit_error", description)
  end

  defp check_account(account_id) when is_integer(account_id), do: :ok
  defp check_account(_), do: {:error, :no_account}

  defp check_text(description, attrs) do
    cond do
      String.length(description) > BugReport.max_description() -> {:error, :too_long}
      description == "" and !(attrs[:quest_id] || attrs[:issue] || attrs[:subcategory_id]) -> {:error, :empty}
      true -> :ok
    end
  end

  defp store(session, attrs, source, description, opts) do
    context =
      Keyword.get_lazy(opts, :context, fn ->
        Context.capture(session,
          quest_id: attrs[:quest_id],
          challenge_id: attrs[:challenge_id],
          ability_id: attrs[:ability_id],
          recording: if(source == "chat", do: :held, else: :now)
        )
      end)

    context = with_tracker(context, attrs)

    row = %{
      account_id: session[:account_id],
      character_id: session[:character_id],
      character_name: session[:character_name],
      source: source,
      area: to_string(Map.get(attrs, :area, :other)),
      issue: attrs[:issue] && to_string(attrs[:issue]),
      subcategory_id: attrs[:subcategory_id],
      quest_id: attrs[:quest_id],
      target_creature_id: attrs[:target_creature_id] || get_in(context, ["target", "creature_id"]),
      ability_id: attrs[:ability_id],
      description: description,
      world_id: session[:world_id],
      zone_id: get_in(context, ["world", "zone_id"]) || session[:zone_id],
      context: context
    }

    store_row(row, source, description)
  end

  # A report started from a quest (the Field Kit's quest tracker entries, or the chat after `/c
  # why quest`): which step, where it was started from and the server's "why" answer at the time,
  # in the context JSON under "tracker".
  defp with_tracker(context, attrs) do
    tracker =
      %{
        "origin" => attrs[:origin] && to_string(attrs[:origin]),
        "objective" => attrs[:objective],
        "why" => attrs[:why]
      }
      |> Enum.reject(fn {_k, v} -> v in [nil, []] end)
      |> Map.new()

    if tracker == %{}, do: context, else: Map.put(context, "tracker", tracker)
  end

  defp store_row(row, source, description) do
    case BugReports.create(row) do
      {:ok, report} ->
        Logger.info(
          "[BugReport] report #{report.id} filed (#{source}, #{report.area}" <>
            if(report.quest_id, do: ", quest #{report.quest_id}", else: "") <> ")"
        )

        Bezgelor.Events.emit(:bug_reported, %{
          account_id: report.account_id,
          character_id: report.character_id,
          bug_report_id: report.id,
          source: source,
          area: report.area,
          quest_id: report.quest_id,
          length: String.length(description)
        })

        {:ok, report}

      {:error, changeset} ->
        Logger.warning("[BugReport] report could not be stored: #{inspect(changeset.errors)}")
        {:error, :invalid}
    end
  end
end
