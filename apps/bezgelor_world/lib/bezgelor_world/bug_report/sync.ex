defmodule BezgelorWorld.BugReport.Sync do
  @moduledoc """
  The sync job between the reports in Postgres and the beads in the `br` tracker
  (docs/design/bug-reports.md). `run/1` is what the scheduled process
  (`BezgelorWorld.BugReport.Syncer`) and `mix bezgelor.bugs.sync` call.

  One run:

  0. **Verdicts**: a player's check of a fix (`BezgelorWorld.BugReport.Retest`) goes to the
     bead first, so the list below already sees it. *Works now*: the thank-you mail, then a bead
     comment. *Still broken*: the player's words as a bead comment, the bead reopened and its
     `fixed` label taken off. The report is marked as synced only after that.
  1. `br list --label player-report` once: every bead, open and closed.
  2. **File**: each report without a bead gets one (`br create`, labels `player-report`,
     `area-*`, the external reference `bugreport:<id>`). A bead that already carries the
     reference (a run that died between `br create` and the database write) is adopted, not
     duplicated.
  3. **Mirror**: each report with a bead takes its status from the bead
     (`BezgelorWorld.BugReport.Status`); a change emits `bug.status_changed`. A bead closed as
     fixed also gives the report `fixed_at` (the bead's `closed_at`) and `fix_commit` (a commit
     its close reason names), from which `BezgelorWorld.BugReport.Deploy` decides whether the fix
     is in the running server. A fix that is already in it is told to an online player at once
     (a chat line, and the Field Kit's push).
  4. **Reply**: when the status is one the player is told about and was not told yet, the
     player is mailed (`BezgelorWorld.BugReport.Replies`, the bead's `Reply to player:` comment
     is added). The status is marked as told only after the mail was stored, so a failed mail is
     retried by the next run and never sent twice.

     A report its player withdrew (`BezgelorWorld.BugReport.Withdrawal`) is left out of all four: no
     bead, no mirrored status, no mail. A run reads its reports first, so one withdrawn while it goes on
     is caught before its bead is made, at the write (`BezgelorDb.BugReports.update_from_tracker/2`) and before
     the mail.
  5. **Marked beads**: the beads labelled `known-issue` or `retest` (any bead, not only player
     reports) are read with their comments and written to `tracker_issues`
     (`BezgelorDb.BugReports.replace_tracker_issues/1`): their `quest-<id>` and
     `objective-<id>` labels and only the comments staff wrote for players or testers
     (`Known issue:`, `Workaround:`, `GM workaround:`, `Retest:`). Nothing else of a bead leaves
     the tracker.

  Safe to run twice, and from two nodes at once: every step is a compare against the stored
  state, and `bead_id` is unique. Returns a summary map; errors from `br` stop the run (nothing
  half-done is left that the next run cannot finish).
  """

  alias BezgelorDb.BugReports
  alias BezgelorWorld.BugReport.{Bead, Br, Replies, Retest, Status}

  require Logger

  @type summary :: %{
          verified: non_neg_integer(),
          reopened: non_neg_integer(),
          filed: non_neg_integer(),
          adopted: non_neg_integer(),
          changed: non_neg_integer(),
          mailed: non_neg_integer(),
          mail_failed: non_neg_integer(),
          marked: non_neg_integer()
        }

  # The labels that put a bead into `tracker_issues`.
  @known_label "known-issue"
  @retest_label "retest"

  @doc "The label that shows a bead to players as a known issue of its quests."
  def known_label, do: @known_label

  @doc "The label that puts a bead into the testers' retest queue."
  def retest_label, do: @retest_label

  @doc """
  Run one sync. `opts` go to `Br` (`:workspace`, `:br_path`); `:reply` (default true) turns the
  mails off; `:deploy` (options for `BezgelorWorld.BugReport.Deploy.deployed?/2`).
  """
  @spec run(keyword()) :: {:ok, summary()} | {:error, term()}
  def run(opts \\ []) do
    started = System.monotonic_time(:millisecond)

    summary = %{
      verified: 0,
      reopened: 0,
      filed: 0,
      adopted: 0,
      changed: 0,
      mailed: 0,
      mail_failed: 0,
      marked: 0
    }

    with {:ok, summary} <- push_verdicts(summary, opts),
         {:ok, beads} <- Br.list_reports(opts) do
      by_id = Map.new(beads, &{&1["id"], &1})
      by_ref = beads |> Enum.filter(& &1["external_ref"]) |> Map.new(&{&1["external_ref"], &1})

      with {:ok, summary, new_ids} <- file_new(summary, by_ref, opts),
           {:ok, summary} <- mirror(summary, by_id, new_ids, opts),
           {:ok, summary} <- sync_marked(summary, opts) do
        if summary |> Map.delete(:marked) |> Map.values() |> Enum.sum() > 0 do
          Logger.info(
            "[BugReport] sync: #{summary.filed} filed, #{summary.adopted} adopted, #{summary.changed} changed, " <>
              "#{summary.mailed} mailed, #{summary.verified} verified, #{summary.reopened} reopened " <>
              "(#{System.monotonic_time(:millisecond) - started} ms)"
          )
        end

        :telemetry.execute([:bezgelor, :bug, :sync], Map.merge(summary, %{count: 1, duration_ms: System.monotonic_time(:millisecond) - started}), %{})
        {:ok, summary}
      end
    else
      {:error, reason} = error ->
        Logger.warning("[BugReport] sync failed: #{inspect(reason)}")
        error
    end
  end

  # -- filing -----------------------------------------------------------------------------

  defp file_new(summary, by_ref, opts) do
    BugReports.unfiled()
    |> Enum.reduce_while({:ok, summary, MapSet.new()}, fn report, {:ok, summary, new_ids} ->
      bead = by_ref[Bead.external_ref(report.id)]

      cond do
        bead ->
          link(report, bead["id"])
          {:cont, {:ok, %{summary | adopted: summary.adopted + 1}, new_ids}}

        # Withdrawn since the reports were read.
        BugReports.withdrawn?(report.id) ->
          {:cont, {:ok, summary, new_ids}}

        true ->
          case Br.create(Bead.build(report), opts) do
            {:ok, bead_id} ->
              link(report, bead_id)
              {:cont, {:ok, %{summary | filed: summary.filed + 1}, MapSet.put(new_ids, bead_id)}}

            {:error, reason} ->
              {:halt, {:error, {:create_failed, report.id, reason}}}
          end
      end
    end)
  end

  defp link(report, bead_id) do
    attrs = %{bead_id: bead_id, bead_status: "open", status: "filed", synced_at: DateTime.utc_now()}

    case BugReports.update_from_tracker(report, attrs) do
      {:error, reason} when reason != :withdrawn ->
        Logger.warning("[BugReport] report #{report.id}: bead #{bead_id} could not be linked: #{inspect(reason)}")

      # Also one withdrawn while its bead was made: it knows its bead and stays withdrawn.
      _filed ->
        Logger.info("[BugReport] report #{report.id} filed as #{bead_id}")
        Bezgelor.Events.emit(:bug_filed, %{bug_report_id: report.id, bead_id: bead_id, area: report.area})
    end
  end

  # -- mirroring and replying -------------------------------------------------------------

  defp mirror(summary, by_id, new_ids, opts) do
    summary =
      Enum.reduce(BugReports.with_bead(), summary, fn report, summary ->
        case by_id[report.bead_id] do
          nil ->
            # A bead made in this very run is not in the list read at its start; the next run mirrors it.
            unless MapSet.member?(new_ids, report.bead_id),
              do: Logger.warning("[BugReport] report #{report.id}: bead #{report.bead_id} is not in the tracker (deleted?)")

            summary

          bead ->
            mirror_one(summary, report, bead, opts)
        end
      end)

    {:ok, summary}
  end

  defp mirror_one(summary, report, bead, opts) do
    status = Status.from_bead(bead)
    # A report with no character (a client crash upload) has nobody to tell.
    needs_note? =
      report.character_id != nil and status in Status.notify() and not told?(report.notified_status, status)
    note = if needs_note?, do: note_for(bead, opts)

    fix = fix_attrs(status, bead, report)

    {report, summary} =
      if status != report.status or bead["status"] != report.bead_status or fix != %{} or
           (note && note != report.reply_note) do
        previous = report.status
        attrs = %{status: status, bead_status: bead["status"], synced_at: DateTime.utc_now()}
        attrs = if note, do: Map.put(attrs, :reply_note, note), else: attrs
        attrs = Map.merge(attrs, fix)

        case BugReports.update_from_tracker(report, attrs) do
          {:ok, updated} ->
            if previous != status do
              Logger.info("[BugReport] report #{updated.id}: #{previous} -> #{status} (bead #{updated.bead_id})")

              Bezgelor.Events.emit(:bug_status_changed, %{
                bug_report_id: updated.id,
                character_id: updated.character_id,
                account_id: updated.account_id,
                from: previous,
                to: status,
                bead_id: updated.bead_id
              })

              retest = Retest.state(updated, Keyword.take(opts, [:deploy]))

              # A player with the Field Kit open sees it at once; the reply mail still follows.
              BezgelorWorld.FieldKit.push(updated.character_id, "bug.status", %{
                report_id: updated.id,
                status: status,
                status_text: Retest.status_text(updated, Keyword.take(opts, [:deploy])),
                retest: retest && Atom.to_string(retest),
                quest_id: updated.quest_id
              })

              # A fix already in this server: tell the player now if they are online.
              if retest == :check, do: tell_online(updated)
            end

            {updated, if(previous != status, do: %{summary | changed: summary.changed + 1}, else: summary)}

          {:error, _} ->
            {report, summary}
        end
      else
        {report, summary}
      end

    if needs_note? and Keyword.get(opts, :reply, true) and not BugReports.withdrawn?(report.id),
      do: reply(summary, report, status),
      else: summary
  end

  # Was the player told about `status`? The thank-you for a confirmed fix ("verified") comes after
  # the fixed mail, so it counts as told about the fix too.
  defp told?(status, status), do: true
  defp told?("verified", "fixed"), do: true
  defp told?(_notified, _status), do: false

  # A bead closed as fixed: when (its closed_at) and by which commit. Only the changes; other
  # statuses keep what the report has, so a verdict can still be compared with the fix it answered.
  defp fix_attrs("fixed", bead, report) do
    fixed_at = Status.closed_at(bead) || report.fixed_at || DateTime.utc_now()
    commit = Status.fix_commit(bead)

    %{}
    |> then(&if(same_time?(report.fixed_at, fixed_at), do: &1, else: Map.put(&1, :fixed_at, fixed_at)))
    |> then(&if(commit == report.fix_commit, do: &1, else: Map.put(&1, :fix_commit, commit)))
  end

  defp fix_attrs(_status, _bead, _report), do: %{}

  defp same_time?(%DateTime{} = a, %DateTime{} = b), do: DateTime.compare(a, b) == :eq
  defp same_time?(_, _), do: false

  # The player is online: one system chat line about the fix, now.
  defp tell_online(report) do
    with id when is_integer(id) <- report.character_id,
         %{connection_pid: pid} when is_pid(pid) <- online_session(id) do
      line =
        "The problem you reported in #{Retest.about(report)} is fixed. Please check it: " <>
          "/c bug confirm #{report.id} if it works, /c bug reopen #{report.id} <what happens> if not."

      for {opcode, payload} <- BezgelorWorld.BugReport.Chat.packets([line]),
          do: BezgelorProtocol.Connection.send_packet(pid, opcode, payload)
    end

    :ok
  end

  defp online_session(character_id) do
    if Process.whereis(BezgelorWorld.WorldManager),
      do: BezgelorWorld.WorldManager.get_session_by_character(character_id)
  rescue
    _ -> nil
  end

  # -- the player's verdicts ------------------------------------------------------------------

  defp push_verdicts(summary, opts) do
    Enum.reduce_while(BugReports.pending_verdicts(), {:ok, summary}, fn report, {:ok, summary} ->
      case push_verdict(report, summary, opts) do
        {:ok, summary} -> {:cont, {:ok, summary}}
        {:error, reason} -> {:halt, {:error, {:verdict_failed, report.id, reason}}}
      end
    end)
  end

  # Works now: the thank-you mail first (marked as told once stored, so never sent twice), then a
  # note on the bead.
  defp push_verdict(%{player_verdict: "works"} = report, summary, opts) do
    case thank(report, opts) do
      :ok ->
        with :ok <-
               Br.comment(
                 report.bead_id,
                 "Player checked the fix in game (report #{report.id}): it works now.",
                 opts
               ) do
          synced(report, %{})
          {:ok, %{summary | verified: summary.verified + 1}}
        end

      :mail_failed ->
        {:ok, %{summary | mail_failed: summary.mail_failed + 1}}
    end
  end

  # Still broken: the player's words on the bead, the bead reopened (br skips one that is open
  # already, the words are on it either way) and its `fixed` label off, so a later close decides
  # afresh. The report may be mailed again for the next decision.
  defp push_verdict(%{player_verdict: "still_broken"} = report, summary, opts) do
    words = scrub(report.player_note, report.character_name)

    with :ok <-
           Br.comment(
             report.bead_id,
             "Player checked the fix in game (report #{report.id}) and it still happens. They wrote:\n> #{words}",
             opts
           ),
         :ok <- Br.reopen(report.bead_id, "the player says it still happens (report #{report.id})", opts),
         :ok <- Br.remove_label(report.bead_id, "fixed", opts) do
      synced(report, %{notified_status: "reopened"})

      Logger.info("[BugReport] report #{report.id}: the player says the fix does not work; bead #{report.bead_id} reopened")

      {:ok, %{summary | reopened: summary.reopened + 1}}
    end
  end

  defp push_verdict(_report, summary, _opts), do: {:ok, summary}

  defp thank(%{notified_status: "verified"}, _opts), do: :ok

  defp thank(report, opts) do
    if Keyword.get(opts, :reply, true) do
      case Replies.send(report, "verified", nil) do
        {:ok, mail} ->
          {:ok, _} = BugReports.update(report, %{notified_status: "verified", notified_at: DateTime.utc_now()})

          Bezgelor.Events.emit(:bug_reply_sent, %{
            bug_report_id: report.id,
            character_id: report.character_id,
            account_id: report.account_id,
            status: "verified",
            mail_id: mail.id
          })

          :ok

        {:error, reason} ->
          Logger.warning("[BugReport] report #{report.id}: the thank-you mail failed (#{inspect(reason)}); the next sync tries again")
          :mail_failed
      end
    else
      :ok
    end
  end

  defp synced(report, attrs) do
    {:ok, _} = BugReports.update(report, Map.put(attrs, :verdict_synced_at, DateTime.utc_now()))
  end

  defp scrub(text, name) when is_binary(name) and byte_size(name) > 2,
    do: String.replace(to_string(text), name, "<player>")

  defp scrub(text, _), do: to_string(text)

  # -- known issues and the retest beads ------------------------------------------------------

  defp sync_marked(summary, opts) do
    with {:ok, known} <- Br.list_label(@known_label, opts),
         {:ok, retest} <- Br.list_label(@retest_label, opts),
         {:ok, rows} <- marked_rows(known ++ retest, opts),
         {:ok, _} <- BugReports.replace_tracker_issues(rows) do
      {:ok, %{summary | marked: length(rows)}}
    end
  end

  # One row per bead; the comments are only in `br show`.
  defp marked_rows(beads, opts) do
    now = DateTime.utc_now()

    beads
    |> Enum.uniq_by(& &1["id"])
    |> Enum.reduce_while({:ok, []}, fn bead, {:ok, rows} ->
      case Br.show(bead["id"], opts) do
        {:ok, full} -> {:cont, {:ok, [marked_row(full, now) | rows]}}
        {:error, reason} -> {:halt, {:error, {:show_failed, bead["id"], reason}}}
      end
    end)
    |> case do
      {:ok, rows} -> {:ok, Enum.reverse(rows)}
      error -> error
    end
  end

  @doc """
  The `tracker_issues` row for a bead with its comments (br's JSON): the labels it was marked
  with, its `quest-<id>` and `objective-<id>` labels, and only the comments written for players
  or testers. Pure.
  """
  @spec marked_row(map(), DateTime.t()) :: map()
  def marked_row(bead, now) do
    labels = List.wrap(bead["labels"])

    %{
      bead_id: bead["id"],
      known_issue: @known_label in labels,
      retest: @retest_label in labels,
      bead_status: bead["status"] || "open",
      quest_ids: Status.label_ids(bead, "quest"),
      objective_ids: Status.label_ids(bead, "objective"),
      summary: Status.comment(bead, "Known issue"),
      workaround: Status.comment(bead, "Workaround"),
      gm_workaround: Status.comment(bead, "GM workaround"),
      retest_note: Status.comment(bead, "Retest"),
      closed_at: Status.closed_at(bead),
      synced_at: now
    }
  end

  # The comments are only in `br show`, so read them only when a reply is about to be sent.
  defp note_for(bead, opts) do
    case bead do
      %{"comments" => comments} when is_list(comments) -> Status.reply_note(bead)
      _ ->
        case Br.show(bead["id"], opts) do
          {:ok, full} -> Status.reply_note(full)
          _ -> nil
        end
    end
  end

  defp reply(summary, report, status) do
    case Replies.send(report, status, report.reply_note) do
      {:ok, mail} ->
        {:ok, _} = BugReports.update(report, %{notified_status: status, notified_at: DateTime.utc_now()})

        Bezgelor.Events.emit(:bug_reply_sent, %{
          bug_report_id: report.id,
          character_id: report.character_id,
          account_id: report.account_id,
          status: status,
          mail_id: mail.id
        })

        %{summary | mailed: summary.mailed + 1}

      {:error, reason} ->
        Logger.warning("[BugReport] report #{report.id}: the reply mail failed (#{inspect(reason)}); the next sync tries again")
        %{summary | mail_failed: summary.mail_failed + 1}
    end
  end
end
