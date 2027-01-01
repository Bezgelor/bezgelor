defmodule BezgelorDb.PlayerReports do
  @moduledoc """
  The staff queue of the client's Report Player window (`BezgelorDb.Schema.PlayerReport`,
  docs/design/player-reports.md): stored by the game server, read and decided in the admin portal.

  The same report again, while it is open, is counted on the one that is there. Nothing here acts
  on a player: a mute or a ban is a person's decision, made on its own page.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{MailLog, PlayerReport}

  # Ids are bigint and start at 1; the database driver refuses a larger number with an error.
  @max_id 0x7FFFFFFFFFFFFFFF

  @doc """
  Store a report. `{:ok, report, :new}`, or `{:ok, report, :again}` when the same account has the
  same report open (same player, reason, source and text), which then counts one more.

  An account files at most `max_per_hour` new reports in an hour (`{:error, :rate_limited}`); a
  repeated one adds no row and is always counted.
  """
  @spec file(map(), pos_integer()) ::
          {:ok, PlayerReport.t(), :new | :again}
          | {:error, :rate_limited | Ecto.Changeset.t()}
  def file(attrs, max_per_hour) do
    now = DateTime.utc_now()
    changeset = PlayerReport.changeset(%PlayerReport{}, Map.put(attrs, :last_reported_at, now))

    with {:ok, row} <- Ecto.Changeset.apply_action(changeset, :insert) do
      cond do
        again = count_again(row, now) ->
          {:ok, again, :again}

        count_since(row.reporter_account_id, DateTime.add(now, -3600, :second)) >= max_per_hour ->
          {:error, :rate_limited}

        true ->
          with {:ok, report} <- Repo.insert(changeset), do: {:ok, report, :new}
      end
    end
  end

  defp count_again(row, now) do
    twin =
      from(r in PlayerReport,
        where:
          r.status == "open" and r.realm_id == ^row.realm_id and
            r.reporter_account_id == ^row.reporter_account_id and r.reason == ^row.reason and
            r.source == ^row.source and
            fragment(
              "? IS NOT DISTINCT FROM ?::bigint",
              r.target_character_id,
              ^row.target_character_id
            ) and
            fragment("? IS NOT DISTINCT FROM ?::text", r.target_name, ^row.target_name) and
            fragment("? IS NOT DISTINCT FROM ?::text", r.text, ^row.text),
        order_by: [desc: r.id],
        limit: 1,
        select: r.id
      )

    with id when is_integer(id) <- Repo.one(twin),
         {1, [report]} <-
           Repo.update_all(
             from(r in PlayerReport, where: r.id == ^id and r.status == "open", select: r),
             inc: [reports: 1],
             set: [last_reported_at: now, updated_at: now]
           ) do
      report
    else
      _ -> nil
    end
  end

  @doc "How many new reports an account filed since `since`."
  @spec count_since(integer(), DateTime.t()) :: non_neg_integer()
  def count_since(account_id, %DateTime{} = since) do
    Repo.aggregate(
      from(r in PlayerReport,
        where: r.reporter_account_id == ^account_id and r.inserted_at >= ^since
      ),
      :count
    )
  end

  @spec get(integer()) :: PlayerReport.t() | nil
  def get(id) when id in 1..@max_id, do: Repo.get(PlayerReport, id)
  def get(_id), do: nil

  @doc """
  Reports for staff, newest first. Filters: `:status`, `:reason`, `:before` (a report id: keyset
  paging), `:limit` (default 50).
  """
  @spec list(keyword()) :: [PlayerReport.t()]
  def list(filters \\ []) do
    PlayerReport
    |> filter(filters)
    |> order_by(desc: :id)
    |> limit(^Keyword.get(filters, :limit, 50))
    |> Repo.all()
  end

  defp filter(query, filters) do
    Enum.reduce(filters, query, fn
      {:status, v}, q when v not in [nil, ""] -> where(q, [r], r.status == ^v)
      {:reason, v}, q when v not in [nil, ""] -> where(q, [r], r.reason == ^v)
      {:before, v}, q when v in 1..@max_id -> where(q, [r], r.id < ^v)
      _, q -> q
    end)
  end

  @doc "Report counts per status."
  @spec status_counts() :: %{String.t() => non_neg_integer()}
  def status_counts do
    from(r in PlayerReport, group_by: r.status, select: {r.status, count(r.id)})
    |> Repo.all()
    |> Map.new()
  end

  @doc """
  What else is known about the two accounts of a report, without the report itself:

    * `target`: the other reports about the reported account: `total`, `open`, and `reporters`, the
      accounts that sent them. All 0 when nobody has the reported name.
    * `reporter`: the other reports the reporter sent: `total`, `acted`, `dismissed`.
  """
  @spec history(PlayerReport.t()) :: %{target: map(), reporter: map()}
  def history(%PlayerReport{} = report) do
    reporter =
      Repo.one(
        from(r in PlayerReport,
          where: r.reporter_account_id == ^report.reporter_account_id and r.id != ^report.id,
          select: %{
            total: count(r.id),
            acted: filter(count(r.id), r.status == "acted"),
            dismissed: filter(count(r.id), r.status == "dismissed")
          }
        )
      )

    %{target: about(report), reporter: reporter}
  end

  defp about(%PlayerReport{target_account_id: nil}), do: %{total: 0, open: 0, reporters: 0}

  defp about(%PlayerReport{} = report) do
    Repo.one(
      from(r in PlayerReport,
        where: r.target_account_id == ^report.target_account_id and r.id != ^report.id,
        select: %{
          total: count(r.id),
          open: filter(count(r.id), r.status == "open"),
          reporters: count(r.reporter_account_id, :distinct)
        }
      )
    )
  end

  @doc """
  The server's own record of a reported mail (the first row the mail log has of it), or nil. The
  report's mail id comes from the reporter's client, so only a mail that the reported character sent
  to the reporter is given.
  """
  @spec mail_record(PlayerReport.t()) :: MailLog.t() | nil
  def mail_record(%PlayerReport{
        mail_id: mail_id,
        target_character_id: target,
        reporter_character_id: reporter
      })
      when is_integer(mail_id) and is_integer(target) and is_integer(reporter) do
    Repo.one(
      from(l in MailLog,
        where:
          l.mail_id == ^mail_id and l.sender_type == 0 and l.sender_id == ^target and
            l.recipient_id == ^reporter,
        order_by: l.id,
        limit: 1
      )
    )
  end

  def mail_record(%PlayerReport{}), do: nil

  @doc """
  Record what staff decided: `status` (`open` takes a decision back), by `account_id`, with a note.
  `{:error, :changed}` when somebody else decided since `report` was read.
  """
  @spec handle(PlayerReport.t(), String.t(), integer(), String.t() | nil) ::
          {:ok, PlayerReport.t()} | {:error, :changed | Ecto.Changeset.t()}
  def handle(%PlayerReport{} = report, status, account_id, note) do
    now = DateTime.utc_now()

    changeset =
      PlayerReport.handle_changeset(report, %{
        status: status,
        note: note,
        handled_by: account_id,
        handled_at: now
      })

    with {:ok, handled} <- Ecto.Changeset.apply_action(changeset, :update) do
      {count, _} =
        Repo.update_all(
          from(r in PlayerReport, where: r.id == ^report.id and r.status == ^report.status),
          set: [
            status: handled.status,
            note: handled.note,
            handled_by: account_id,
            handled_at: now,
            updated_at: now
          ]
        )

      if count == 1, do: {:ok, get(report.id)}, else: {:error, :changed}
    end
  end
end
