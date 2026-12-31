defmodule BezgelorDb.BugReports do
  @moduledoc """
  Player bug reports (`BezgelorDb.Schema.BugReport`): stored by the game server when a player
  files one, read by the portal, and picked up by the sync job that files a bead per report in
  the `br` tracker and mirrors the bead's status back (`BezgelorWorld.BugReport.Sync`).

  The game never depends on `br` at runtime: everything the game needs (rate limiting, a
  player's own list, the staff list, the retest queue, the known issues) is answered from this
  table and from `tracker_issues` (`BezgelorDb.Schema.TrackerIssue`), which the sync job fills.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{BugReport, TrackerIssue}

  # Reports the player did not write: errors the Field Kit add-on caught in itself, and crashes the
  # game client uploaded. They do not count against the player's rate limit and are not in the
  # player's own list or retest queue.
  @not_by_player ["field_kit_error", "client_crash"]

  # Ids are bigint and start at 1. A player can type a number outside that range, which the database driver refuses
  # with an error; it is no report's.
  @max_id 0x7FFFFFFFFFFFFFFF

  @doc "Store a new report (status `received`)."
  @spec create(map()) :: {:ok, BugReport.t()} | {:error, Ecto.Changeset.t()}
  def create(attrs), do: %BugReport{} |> BugReport.changeset(attrs) |> Repo.insert()

  @spec get(integer()) :: BugReport.t() | nil
  def get(id) when is_integer(id) and (id < 1 or id > @max_id), do: nil
  def get(id), do: Repo.get(BugReport, id)

  @spec get_by_bead(String.t()) :: BugReport.t() | nil
  def get_by_bead(bead_id), do: Repo.get_by(BugReport, bead_id: bead_id)

  @doc "An account's own reports, newest first, without those it withdrew (`page_for_account/3` has them)."
  @spec list_for_account(integer(), pos_integer()) :: [BugReport.t()]
  def list_for_account(account_id, limit \\ 20) do
    BugReport
    |> where([r], r.account_id == ^account_id and r.source not in @not_by_player and r.status != "withdrawn")
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  # The most reports one page of a player's own list holds (the portal's `/dashboard/bug-reports`).
  @per_page_max 50

  @doc "The most reports `page_for_account/3` returns at once."
  def per_page_max, do: @per_page_max

  @doc """
  One page of an account's own reports, the withdrawn ones too, newest first: page 1 is the newest `per_page` (at most
  #{@per_page_max}; a larger ask gets #{@per_page_max}).
  """
  @spec page_for_account(integer(), pos_integer(), pos_integer()) :: [BugReport.t()]
  def page_for_account(account_id, page, per_page \\ @per_page_max)
      when is_integer(account_id) and is_integer(page) and is_integer(per_page) do
    per_page = per_page |> max(1) |> min(@per_page_max)
    offset = (max(page, 1) - 1) * per_page

    BugReport
    |> where([r], r.account_id == ^account_id and r.source not in @not_by_player)
    |> order_by(desc: :inserted_at, desc: :id)
    |> limit(^per_page)
    |> offset(^offset)
    |> Repo.all()
  end

  @doc "How many reports an account wrote, the withdrawn ones too (all pages of `page_for_account/3`)."
  @spec count_for_account(integer()) :: non_neg_integer()
  def count_for_account(account_id) when is_integer(account_id) do
    Repo.aggregate(
      from(r in BugReport, where: r.account_id == ^account_id and r.source not in @not_by_player),
      :count
    )
  end

  @doc """
  Reports for staff, newest first. Filters: `:status`, `:area`, `:source`, `:quest_id`,
  `:character_id`, `:before` (a report id: keyset paging), `:limit` (default 50).
  """
  @spec list(keyword()) :: [BugReport.t()]
  def list(filters \\ []) do
    BugReport
    |> filter(filters)
    |> order_by(desc: :id)
    |> limit(^Keyword.get(filters, :limit, 50))
    |> Repo.all()
  end

  defp filter(query, filters) do
    Enum.reduce(filters, query, fn
      {:status, v}, q when v not in [nil, ""] -> where(q, [r], r.status == ^v)
      {:area, v}, q when v not in [nil, ""] -> where(q, [r], r.area == ^v)
      {:source, v}, q when v not in [nil, ""] -> where(q, [r], r.source == ^v)
      {:quest_id, v}, q when is_integer(v) -> where(q, [r], r.quest_id == ^v)
      {:character_id, v}, q when is_integer(v) -> where(q, [r], r.character_id == ^v)
      {:before, v}, q when is_integer(v) -> where(q, [r], r.id < ^v)
      _, q -> q
    end)
  end

  @doc "How many reports an account filed since `since` (the rate limit)."
  @spec count_since(integer(), DateTime.t()) :: non_neg_integer()
  def count_since(account_id, %DateTime{} = since) do
    Repo.aggregate(
      from(r in BugReport,
        where: r.account_id == ^account_id and r.inserted_at >= ^since and r.source not in @not_by_player
      ),
      :count
    )
  end

  # -- add-on errors (source field_kit_error) -------------------------------------------------

  # An add-on error joins a report still open rather than filing another; once staff closed it (fixed,
  # won't fix, ...) the same error files a new one.
  @open_statuses BugReport.open_statuses()
  # Distinct messages kept on a report that several errors joined.
  @max_addon_error_messages 10

  @doc "How many distinct messages a joined add-on error report keeps."
  def max_addon_error_messages, do: @max_addon_error_messages

  @doc """
  How many add-on error reports an account filed since `since` (their limit, which is not the
  player's report limit: `count_since/2` leaves them out).
  """
  @spec count_addon_errors_since(integer(), DateTime.t()) :: non_neg_integer()
  def count_addon_errors_since(account_id, %DateTime{} = since) do
    Repo.aggregate(
      from(r in BugReport,
        where: r.account_id == ^account_id and r.inserted_at >= ^since and r.source == "field_kit_error"
      ),
      :count
    )
  end

  @doc """
  The open add-on error report on this realm for an error at `where` in add-on `version` (with no
  `where`, one with the same `message` and no place), newest first, or nil: one fault in one
  version is one report, and so one bead, however many players or messages hit it (bez-aj2k).
  """
  @spec open_addon_error(String.t() | nil, String.t() | nil, String.t() | nil) :: BugReport.t() | nil
  def open_addon_error(where, version, message) do
    query =
      from(r in BugReport,
        where:
          r.source == "field_kit_error" and r.status in @open_statuses and
            r.realm_id == ^BezgelorCore.Realm.id() and
            fragment("(?->'addon_error'->>'where') IS NOT DISTINCT FROM ?::text", r.context, ^where) and
            fragment("(?->'addon_error'->>'version') IS NOT DISTINCT FROM ?::text", r.context, ^version),
        order_by: [desc: r.id],
        limit: 1
      )

    query =
      if where,
        do: query,
        else: where(query, [r], fragment("(?->'addon_error'->>'message') = ?::text", r.context, ^message))

    Repo.one(query)
  end

  @doc """
  Count one more add-on error on a report it joined (`open_addon_error/3`): `"reports"` in the
  context's `"addon_error"` goes up by one, and `message`, when it is not the report's own, is kept
  in `"messages"` (at most `max_addon_error_messages/0` distinct ones).
  """
  @spec add_addon_error(BugReport.t(), String.t() | nil) :: {:ok, BugReport.t()} | {:error, Ecto.Changeset.t()}
  def add_addon_error(%BugReport{context: context} = report, message) do
    addon_error = Map.get(context || %{}, "addon_error", %{})
    messages = List.wrap(addon_error["messages"])

    messages =
      if message in [nil, addon_error["message"]] or message in messages or
           length(messages) >= @max_addon_error_messages,
         do: messages,
         else: messages ++ [message]

    addon_error =
      addon_error
      |> Map.put("reports", (addon_error["reports"] || 1) + 1)
      |> Map.put("messages", messages)

    report
    |> Ecto.Changeset.change(context: Map.put(context || %{}, "addon_error", addon_error))
    |> Repo.update()
  end

  # -- client crashes (source client_crash) ---------------------------------------------------

  # Report folders kept on a crash report that several uploads joined.
  @max_client_crash_dirs 10

  @doc "How many report folders a joined crash report names."
  def max_client_crash_dirs, do: @max_client_crash_dirs

  @doc """
  The open crash report on this realm for the crash signature `hash` (the client's `Hash=`), newest
  first, or nil: one crash is one report, and so one bead, however many uploads it has.
  """
  @spec open_client_crash(String.t()) :: BugReport.t() | nil
  def open_client_crash(hash) when is_binary(hash) do
    Repo.one(
      from(r in BugReport,
        where:
          r.source == "client_crash" and r.status in @open_statuses and
            r.realm_id == ^BezgelorCore.Realm.id() and
            fragment("(?->'client_crash'->>'hash') = ?::text", r.context, ^hash),
        order_by: [desc: r.id],
        limit: 1
      )
    )
  end

  @doc """
  Count one more upload on a crash report it joined (`open_client_crash/1`): `"reports"` in the
  context's `"client_crash"` goes up by one, and the upload's folder `dir` is added to `"dirs"` (at
  most `max_client_crash_dirs/0`; the count goes on past that).
  """
  @spec add_client_crash(BugReport.t(), String.t()) :: {:ok, BugReport.t()} | {:error, Ecto.Changeset.t()}
  def add_client_crash(%BugReport{context: context} = report, dir) do
    crash = Map.get(context || %{}, "client_crash", %{})
    dirs = List.wrap(crash["dirs"])
    dirs = if dir in dirs or length(dirs) >= @max_client_crash_dirs, do: dirs, else: dirs ++ [dir]

    crash =
      crash
      |> Map.put("reports", (crash["reports"] || 1) + 1)
      |> Map.put("dirs", dirs)

    report
    |> Ecto.Changeset.change(context: Map.put(context || %{}, "client_crash", crash))
    |> Repo.update()
  end

  @doc "The report folders named in this database's crash reports."
  @spec client_crash_dirs() :: [String.t()]
  def client_crash_dirs do
    from(r in BugReport, where: r.source == "client_crash", select: r.context["client_crash"]["dirs"])
    |> Repo.all()
    |> Enum.flat_map(&List.wrap/1)
    |> Enum.uniq()
  end

  @doc """
  Take the folder name `dir` out of the crash reports that have it, once its files are deleted. In one
  statement, so an upload counted at the same time is not lost. Returns how many reports had it.
  """
  @spec forget_client_crash_dir(String.t()) :: non_neg_integer()
  def forget_client_crash_dir(dir) when is_binary(dir) do
    {count, _} =
      Repo.update_all(
        from(r in BugReport,
          where:
            r.source == "client_crash" and
              fragment("jsonb_exists(?->'client_crash'->'dirs', ?::text)", r.context, ^dir),
          update: [
            set: [
              context:
                fragment(
                  "jsonb_set(?, '{client_crash,dirs}', (?->'client_crash'->'dirs') - ?::text)",
                  r.context,
                  r.context,
                  ^dir
                )
            ]
          ]
        ),
        []
      )

    count
  end

  @doc "When an account filed its earliest report at or after `since`, or nil."
  @spec first_since(integer(), DateTime.t()) :: DateTime.t() | nil
  def first_since(account_id, %DateTime{} = since) do
    Repo.one(
      from(r in BugReport,
        where: r.account_id == ^account_id and r.inserted_at >= ^since and r.source not in @not_by_player,
        select: min(r.inserted_at)
      )
    )
  end

  @doc "When an account last filed a report, or nil."
  @spec last_filed_at(integer()) :: DateTime.t() | nil
  def last_filed_at(account_id) do
    Repo.one(
      from(r in BugReport,
        where: r.account_id == ^account_id and r.source not in @not_by_player,
        select: max(r.inserted_at)
      )
    )
  end

  @doc "Reports with no bead yet, oldest first. One its player withdrew gets none."
  @spec unfiled(pos_integer()) :: [BugReport.t()]
  def unfiled(limit \\ 100) do
    BugReport
    |> where([r], is_nil(r.bead_id) and r.status != "withdrawn")
    |> order_by(asc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc "Reports that have a bead and take their status from it: all but the withdrawn ones."
  @spec with_bead() :: [BugReport.t()]
  def with_bead do
    BugReport
    |> where([r], not is_nil(r.bead_id) and r.status != "withdrawn")
    |> order_by(asc: :id)
    |> Repo.all()
  end

  @doc "Change the sync-owned fields of a report (`BugReport.update_changeset/2`)."
  @spec update(BugReport.t(), map()) :: {:ok, BugReport.t()} | {:error, Ecto.Changeset.t()}
  def update(%BugReport{} = report, attrs), do: report |> BugReport.update_changeset(attrs) |> Repo.update()

  @doc """
  `update/2` for what the tracker says about a report (`attrs` has a `status`). The sync job reads its reports first
  and writes later, so the row is locked and read again: one its player withdrew in the meantime stays withdrawn and
  answers `{:error, :withdrawn}`. It still learns its bead, and the new status is what an undo gives back.
  """
  @spec update_from_tracker(BugReport.t(), map()) :: {:ok, BugReport.t()} | {:error, :withdrawn | :not_found | Ecto.Changeset.t()}
  def update_from_tracker(%BugReport{id: id}, attrs) do
    Repo.transaction(fn ->
      case Repo.one(from(r in BugReport, where: r.id == ^id, lock: "FOR UPDATE")) do
        nil -> Repo.rollback(:not_found)
        %{status: "withdrawn"} = report -> {:withdrawn, write!(report, Map.delete(attrs, :status), attrs.status)}
        report -> {:updated, write!(report, attrs, nil)}
      end
    end)
    |> case do
      {:ok, {:updated, report}} -> {:ok, report}
      {:ok, {:withdrawn, _}} -> {:error, :withdrawn}
      {:error, _} = error -> error
    end
  end

  defp write!(report, attrs, withdrawn_from) do
    changeset = BugReport.update_changeset(report, attrs)
    changeset = if withdrawn_from, do: Ecto.Changeset.put_change(changeset, :withdrawn_from, withdrawn_from), else: changeset

    case Repo.update(changeset) do
      {:ok, report} -> report
      {:error, changeset} -> Repo.rollback(changeset)
    end
  end

  # -- withdrawn by the player ------------------------------------------------------------------

  @doc """
  Mark an account's own open report (`BugReport.open_statuses/0`) as withdrawn at `now`; its status is kept for
  `restore/3`. Nothing is deleted. One statement, so of two presses at once one marks it. `{:error, reason}`:
  `:not_found` (no such report of this account, or one the account did not write itself), `:already` (withdrawn
  before) or `:not_open` (staff decided about it).
  """
  @spec withdraw(integer(), integer(), DateTime.t()) :: {:ok, BugReport.t()} | {:error, :not_found | :already | :not_open}
  def withdraw(account_id, id, now \\ DateTime.utc_now()) do
    query =
      from(r in own(account_id, id),
        where: r.status in @open_statuses,
        update: [set: [status: "withdrawn", withdrawn_from: r.status, withdrawn_at: ^now, updated_at: ^now]],
        select: r
      )

    case change_own(query, account_id, id) do
      {:ok, report} -> {:ok, report}
      {:refused, nil} -> {:error, :not_found}
      {:refused, "withdrawn"} -> {:error, :already}
      {:refused, _status} -> {:error, :not_open}
    end
  end

  @doc """
  Undo `withdraw/3`: the report has the status it had before. The next sync brings it to what the tracker says by
  now. `{:error, reason}`: `:not_found` or `:not_withdrawn`.
  """
  @spec restore(integer(), integer(), DateTime.t()) :: {:ok, BugReport.t()} | {:error, :not_found | :not_withdrawn}
  def restore(account_id, id, now \\ DateTime.utc_now()) do
    query =
      from(r in own(account_id, id),
        where: r.status == "withdrawn",
        update: [
          set: [
            status: fragment("coalesce(?, 'received')", r.withdrawn_from),
            withdrawn_from: ^nil,
            withdrawn_at: ^nil,
            updated_at: ^now
          ]
        ],
        select: r
      )

    case change_own(query, account_id, id) do
      {:ok, report} -> {:ok, report}
      {:refused, nil} -> {:error, :not_found}
      {:refused, _status} -> {:error, :not_withdrawn}
    end
  end

  @doc "Has the player withdrawn the report `id` (read now)?"
  @spec withdrawn?(integer()) :: boolean()
  def withdrawn?(id), do: Repo.exists?(from(r in BugReport, where: r.id == ^id and r.status == "withdrawn"))

  # Only the account's own reports; another account's is "not found", so nothing about it leaks.
  defp own(account_id, id) when is_integer(account_id) and is_integer(id) and id > 0 and id <= @max_id,
    do: from(r in BugReport, where: r.id == ^id and r.account_id == ^account_id and r.source not in @not_by_player)

  defp own(_account_id, _id), do: from(r in BugReport, where: false)

  # The changed report, or the status of the report the query did not apply to (nil: no such report).
  defp change_own(query, account_id, id) do
    case Repo.update_all(query, []) do
      {1, [report]} -> {:ok, report}
      {0, _} -> {:refused, Repo.one(from(r in own(account_id, id), select: r.status))}
    end
  end

  @doc "Reports about one quest, to see how many players hit the same problem."
  @spec count_by_quest(integer()) :: non_neg_integer()
  def count_by_quest(quest_id), do: Repo.aggregate(from(r in BugReport, where: r.quest_id == ^quest_id), :count)

  @doc "Report counts per status."
  @spec status_counts() :: %{String.t() => non_neg_integer()}
  def status_counts do
    from(r in BugReport, group_by: r.status, select: {r.status, count(r.id)}) |> Repo.all() |> Map.new()
  end

  # -- the retest queue -----------------------------------------------------------------------

  @doc """
  An account's reports with the status `fixed` filed on this realm (or before reports had one),
  newest first (the retest queue reads these, so a fix is checked on the server it was reported on).
  """
  @spec fixed_for_account(integer(), pos_integer()) :: [BugReport.t()]
  def fixed_for_account(account_id, limit \\ 20) do
    realm_id = BezgelorCore.Realm.id()

    BugReport
    |> where([r], r.account_id == ^account_id and r.status == "fixed" and r.source not in @not_by_player)
    |> where([r], is_nil(r.realm_id) or r.realm_id == ^realm_id)
    |> order_by(desc: :id)
    |> limit(^limit)
    |> Repo.all()
  end

  @doc """
  Record the player's check of a fix (`BugReport.verdict_changeset/2`): `"works"` or
  `"still_broken"` with their note. The sync job takes it to the tracker.
  """
  @spec record_verdict(BugReport.t(), String.t(), String.t() | nil, DateTime.t()) ::
          {:ok, BugReport.t()} | {:error, Ecto.Changeset.t()}
  def record_verdict(%BugReport{} = report, verdict, note, now \\ DateTime.utc_now()) do
    report
    |> BugReport.verdict_changeset(%{player_verdict: verdict, player_note: note, verdict_at: now})
    |> Repo.update()
  end

  @doc "Reports whose player verdict has not been taken to the tracker yet, oldest first."
  @spec pending_verdicts() :: [BugReport.t()]
  def pending_verdicts do
    BugReport
    |> where(
      [r],
      not is_nil(r.bead_id) and not is_nil(r.player_verdict) and is_nil(r.verdict_synced_at) and
        r.status != "withdrawn"
    )
    |> order_by(asc: :id)
    |> Repo.all()
  end

  # -- known issues and retest beads (written by the sync job) --------------------------------

  @doc """
  Make `tracker_issues` hold exactly `rows` (maps for `TrackerIssue.changeset/2`, one per bead):
  rows are inserted or updated by `bead_id`, beads no longer listed are deleted. One transaction.
  Returns `{:ok, %{kept: n, deleted: n}}`.
  """
  @spec replace_tracker_issues([map()]) :: {:ok, map()} | {:error, term()}
  def replace_tracker_issues(rows) do
    Repo.transaction(fn ->
      existing = TrackerIssue |> Repo.all() |> Map.new(&{&1.bead_id, &1})

      for row <- rows do
        (existing[row.bead_id] || %TrackerIssue{})
        |> TrackerIssue.changeset(row)
        |> Repo.insert_or_update!()
      end

      keep = MapSet.new(rows, & &1.bead_id)
      gone = for {id, _} <- existing, not MapSet.member?(keep, id), do: id
      {deleted, _} = Repo.delete_all(from(t in TrackerIssue, where: t.bead_id in ^gone))
      %{kept: length(rows), deleted: deleted}
    end)
  end

  @doc "Open known issues (label `known-issue`) about any of `quest_ids`, oldest bead first."
  @spec known_issues([integer()]) :: [TrackerIssue.t()]
  def known_issues([]), do: []

  def known_issues(quest_ids) when is_list(quest_ids) do
    TrackerIssue
    |> where([t], t.known_issue and t.bead_status != "closed")
    |> where([t], fragment("? && ?::integer[]", t.quest_ids, ^quest_ids))
    |> order_by(asc: :id)
    |> Repo.all()
  end

  @doc "Beads marked for a retest (label `retest`), newest first."
  @spec retest_issues(pos_integer()) :: [TrackerIssue.t()]
  def retest_issues(limit \\ 30) do
    TrackerIssue |> where([t], t.retest) |> order_by(desc: :id) |> limit(^limit) |> Repo.all()
  end
end
