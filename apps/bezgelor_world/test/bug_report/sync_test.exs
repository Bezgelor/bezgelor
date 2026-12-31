defmodule BezgelorWorld.BugReport.SyncTest do
  @moduledoc """
  The sync job against a real `br` in a temporary workspace: a bead per new report, no duplicates,
  status mirrored back, the player mailed once per decision (docs/design/bug-reports.md).
  Skipped when the `br` command is not installed.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import Ecto.Query, only: [from: 2]

  import BezgelorWorld.BugReportFixtures

  alias BezgelorDb.BugReports
  alias BezgelorDb.Mail, as: MailDb
  alias BezgelorWorld.BugReport.{Bead, Br, Reports, Status, Sync, Triage}

  @moduletag skip: System.find_executable("br") == nil && "br is not installed"

  setup do
    {account, character} = account_with_character()
    dir = br_workspace()
    on_exit(fn -> File.rm_rf(dir) end)
    {:ok, account: account, character: character, session: session(account, character), dir: dir, opts: [workspace: dir]}
  end

  defp file_report(ctx, attrs \\ %{}, context \\ nil) do
    context = context || %{"character" => %{"name" => ctx.character.name, "class_name" => "Warrior", "level" => 3}, "quest" => %{"id" => 7, "title" => "Hunting Nex", "state" => "accepted", "objectives" => []}}
    attrs = Map.merge(%{area: :quest, quest_id: 7, issue: "didnt_count", description: "does not count"}, attrs)
    {:ok, report} = Reports.file(ctx.session, attrs, context: context, now: DateTime.add(DateTime.utc_now(), 10_000 * System.unique_integer([:positive]), :second))
    report
  end

  defp br!(ctx, args) do
    {out, 0} = System.cmd("br", args ++ ["--json"], cd: ctx.dir, env: [{"RUST_LOG", "error"}], stderr_to_stdout: false)
    out
  end

  defp bead(ctx, id) do
    {:ok, b} = Br.show(id, ctx.opts)
    b
  end

  defp mails(ctx), do: MailDb.list_all(ctx.character.id)

  test "a new report becomes a bead with the labels, the link and no names", ctx do
    report = file_report(ctx)

    assert {:ok, %{filed: 1, adopted: 0, changed: 0, mailed: 0}} = Sync.run(ctx.opts)

    report = BugReports.get(report.id)
    assert report.status == "filed"
    assert "bz-" <> _ = report.bead_id

    bead = bead(ctx, report.bead_id)
    assert bead["external_ref"] == "bugreport:#{report.id}"
    assert Enum.sort(bead["labels"]) ==
             Enum.sort(["area-quest", "player-report", "quest-7", "realm-#{BezgelorCore.Realm.id()}", "source-chat"])
    assert bead["title"] =~ "Hunting Nex"
    assert bead["description"] =~ "does not count"
    refute bead["description"] =~ ctx.character.name
    assert bead["issue_type"] == "bug"
  end

  test "a second run changes nothing (no duplicate beads)", ctx do
    file_report(ctx)
    assert {:ok, %{filed: 1}} = Sync.run(ctx.opts)
    assert {:ok, %{filed: 0, adopted: 0, changed: 0, mailed: 0}} = Sync.run(ctx.opts)
    assert {:ok, beads} = Br.list_reports(ctx.opts)
    assert length(beads) == 1
  end

  test "one add-on fault sent by several players with several messages is one bead", ctx do
    error = %{message: "attempt to call a nil value", where: "Tracker.lua:40", version: "1.0.1"}
    {:ok, id, _} = Reports.file_addon_error(ctx.session, error)

    {other_account, other} = account_with_character()

    for n <- 1..3 do
      assert {:ok, ^id, _} =
               Reports.file_addon_error(session(other_account, other), %{error | message: "nil #{n}"})
    end

    assert {:ok, %{filed: 1}} = Sync.run(ctx.opts)
    assert {:ok, [_one]} = Br.list_reports(ctx.opts)

    # Once it has its bead, more of the same still join it, and the next run files nothing.
    assert {:ok, ^id, _} = Reports.file_addon_error(session(other_account, other), error)
    assert {:ok, %{filed: 0}} = Sync.run(ctx.opts)
  end

  test "a bead made before a crash is adopted, not duplicated", ctx do
    report = file_report(ctx)
    {:ok, id} = Br.create(Bead.build(report), ctx.opts)

    assert {:ok, %{filed: 0, adopted: 1}} = Sync.run(ctx.opts)
    assert BugReports.get(report.id).bead_id == id
    assert {:ok, [_one]} = Br.list_reports(ctx.opts)
  end

  test "confirmed, then fixed with a note: status mirrored, the player mailed once for each", ctx do
    report = file_report(ctx)
    {:ok, _} = Sync.run(ctx.opts)
    bead_id = BugReports.get(report.id).bead_id

    br!(ctx, ["update", bead_id, "--add-label", "confirmed"])
    assert {:ok, %{changed: 1, mailed: 1}} = Sync.run(ctx.opts)
    r = BugReports.get(report.id)
    assert r.status == "confirmed" and r.notified_status == "confirmed"
    assert [mail] = mails(ctx)
    assert mail.subject == "We can see the problem"
    assert mail.message =~ "Hunting Nex"
    assert mail.sender_name == "Game Master"

    # Nothing new: no second mail.
    assert {:ok, %{changed: 0, mailed: 0}} = Sync.run(ctx.opts)
    assert length(mails(ctx)) == 1

    br!(ctx, ["comments", "add", bead_id, "Reply to player: It counts again after the next restart."])
    br!(ctx, ["close", bead_id, "--reason", "Fixed: objective 767 now counts"])
    assert {:ok, %{changed: 1, mailed: 1}} = Sync.run(ctx.opts)

    r = BugReports.get(report.id)
    assert r.status == "fixed"
    assert r.bead_status == "closed"
    assert r.reply_note == "It counts again after the next restart."
    assert [fixed, _confirmed] = Enum.sort_by(mails(ctx), & &1.id, :desc)
    assert fixed.subject =~ "Fixed"
    assert fixed.message =~ "It counts again after the next restart."

    assert {:ok, %{mailed: 0}} = Sync.run(ctx.opts)
    assert length(mails(ctx)) == 2
  end

  test "won't fix and duplicate close with their own replies", ctx do
    r1 = file_report(ctx)
    r2 = file_report(ctx)
    {:ok, _} = Sync.run(ctx.opts)
    b1 = BugReports.get(r1.id).bead_id
    b2 = BugReports.get(r2.id).bead_id

    br!(ctx, ["close", b1, "--reason", "Won't fix: as designed"])
    br!(ctx, ["update", b2, "--add-label", "duplicate"])
    br!(ctx, ["close", b2, "--reason", "Duplicate of #{b1}"])
    assert {:ok, %{changed: 2, mailed: 2}} = Sync.run(ctx.opts)

    assert BugReports.get(r1.id).status == "wont_fix"
    assert BugReports.get(r2.id).status == "duplicate"
    subjects = Enum.map(mails(ctx), & &1.subject)
    assert "About your report" in subjects
    assert "Someone else found it too" in subjects
  end

  test "a failed mail is retried by the next run and never sent twice", ctx do
    {:ok, orphan} =
      BugReports.create(%{account_id: ctx.account.id, character_id: 999_999_999, character_name: "Gone", source: "chat", area: "other", description: "x"})

    {:ok, _} = Sync.run(ctx.opts)
    bead_id = BugReports.get(orphan.id).bead_id
    br!(ctx, ["close", bead_id, "--reason", "Fixed: yes"])

    assert {:ok, %{changed: 1, mailed: 0, mail_failed: 1}} = Sync.run(ctx.opts)
    assert BugReports.get(orphan.id).notified_status == nil

    # The character exists again (re-point the report); the next run delivers.
    orphan_id = orphan.id
    BezgelorDb.Repo.update_all(from(r in BezgelorDb.Schema.BugReport, where: r.id == ^orphan_id), set: [character_id: ctx.character.id])
    assert {:ok, %{mailed: 1}} = Sync.run(ctx.opts)
    assert {:ok, %{mailed: 0}} = Sync.run(ctx.opts)
  end

  test "a client crash report is filed as a bead and closed with no mail, failed or sent", ctx do
    {:ok, crash} =
      BugReports.create(%{
        account_id: BezgelorDb.Schema.BugReport.client_account_id(),
        source: "client_crash",
        area: "other",
        description: "Client crash: FatalError at 0x1400 in WildStar64, build 16042.",
        context: %{"client_crash" => %{"hash" => "AB12", "reports" => 1, "dirs" => ["AB12/x"]}}
      })

    {:ok, _} = Sync.run(ctx.opts)
    bead_id = BugReports.get(crash.id).bead_id
    assert "source-client-crash" in bead(ctx, bead_id)["labels"]

    br!(ctx, ["close", bead_id, "--reason", "Fixed: yes"])
    assert {:ok, %{changed: 1, mailed: 0, mail_failed: 0}} = Sync.run(ctx.opts)
    assert BugReports.get(crash.id).status == "fixed"
  end

  test "the sync events are emitted: bug.filed, bug.status_changed, bug.reply_sent", ctx do
    test_pid = self()
    handler = "sync-events-#{System.unique_integer([:positive])}"

    :telemetry.attach_many(
      handler,
      [[:bezgelor, :bug, :filed], [:bezgelor, :bug, :status_changed], [:bezgelor, :bug, :reply_sent]],
      fn event, _m, meta, _ -> send(test_pid, {:event, List.last(event), meta}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    report = file_report(ctx)
    {:ok, _} = Sync.run(ctx.opts)
    assert_receive {:event, :filed, %{bead_id: _}}
    br!(ctx, ["close", BugReports.get(report.id).bead_id, "--reason", "Fixed: x"])
    {:ok, _} = Sync.run(ctx.opts)
    assert_receive {:event, :status_changed, %{from: "filed", to: "fixed"}}
    assert_receive {:event, :reply_sent, %{status: "fixed"}}
  end

  describe "a report its player withdrew" do
    defp withdraw(ctx, report), do: {:ok, _} = BugReports.withdraw(ctx.account.id, report.id)

    # Runs `fun` once, in the sync job itself, right after its first `event`: what a player does while a run goes on.
    defp during_the_run(event, fun) do
      handler = "during-the-run-#{System.unique_integer([:positive])}"

      once = fn _event, _m, _meta, _ ->
        :telemetry.detach(handler)
        fun.()
      end

      :telemetry.attach(handler, [:bezgelor, :bug, event], once, nil)
      on_exit(fn -> :telemetry.detach(handler) end)
    end

    test "gets no bead, no status and no mail; the undo brings it to the tracker's state, with the mail", ctx do
      new = file_report(ctx)
      withdraw(ctx, new)
      assert {:ok, %{filed: 0}} = Sync.run(ctx.opts)
      assert %{status: "withdrawn", bead_id: nil} = BugReports.get(new.id)

      report = file_report(ctx)
      {:ok, %{filed: 1}} = Sync.run(ctx.opts)
      withdraw(ctx, report)
      br!(ctx, ["close", BugReports.get(report.id).bead_id, "--reason", "Fixed: it counts again"])
      assert {:ok, %{changed: 0, mailed: 0}} = Sync.run(ctx.opts)
      assert BugReports.get(report.id).status == "withdrawn"
      assert mails(ctx) == []

      {:ok, %{status: "filed"}} = BugReports.restore(ctx.account.id, report.id)
      assert {:ok, %{changed: 1, mailed: 1}} = Sync.run(ctx.opts)
      assert BugReports.get(report.id).status == "fixed"
      assert [_fixed] = mails(ctx)
    end

    test "withdrawn after the run read its reports: no bead is made for it", ctx do
      file_report(ctx)
      second = file_report(ctx)
      during_the_run(:filed, fn -> withdraw(ctx, second) end)

      assert {:ok, %{filed: 1}} = Sync.run(ctx.opts)
      assert %{status: "withdrawn", bead_id: nil, withdrawn_from: "received"} = BugReports.get(second.id)
      assert {:ok, [_first]} = Br.list_reports(ctx.opts)
    end

    test "withdrawn while the statuses are mirrored: it stays withdrawn, without a mail", ctx do
      first = file_report(ctx)
      second = file_report(ctx)
      {:ok, _} = Sync.run(ctx.opts)
      for r <- [first, second], do: br!(ctx, ["close", BugReports.get(r.id).bead_id, "--reason", "Fixed: x"])
      during_the_run(:status_changed, fn -> withdraw(ctx, second) end)

      assert {:ok, %{changed: 1, mailed: 1}} = Sync.run(ctx.opts)
      assert BugReports.get(first.id).status == "fixed"
      assert %{status: "withdrawn", withdrawn_from: "fixed", notified_status: nil} = BugReports.get(second.id)
      assert [_first] = mails(ctx)
    end

    test "withdrawn between its new status and the mail about it: no mail", ctx do
      report = file_report(ctx)
      {:ok, _} = Sync.run(ctx.opts)
      br!(ctx, ["update", BugReports.get(report.id).bead_id, "--add-label", "confirmed"])
      during_the_run(:status_changed, fn -> withdraw(ctx, report) end)

      assert {:ok, %{changed: 1, mailed: 0}} = Sync.run(ctx.opts)
      assert %{status: "withdrawn", withdrawn_from: "confirmed"} = BugReports.get(report.id)
      assert mails(ctx) == []
    end
  end

  test "no br or no workspace is an error, not a crash", ctx do
    assert {:error, :br_not_found} = Sync.run(workspace: ctx.dir, br_path: "/nonexistent/br")
    empty = Path.join(System.tmp_dir!(), "no-beads-#{System.unique_integer([:positive])}")
    File.mkdir_p!(empty)
    on_exit(fn -> File.rm_rf(empty) end)
    assert {:error, _} = Sync.run(workspace: empty)
  end

  describe "the retest queue" do
    # Filed, then closed as fixed (label and reason with a commit), mirrored and mailed.
    defp fixed_report(ctx) do
      report = file_report(ctx)
      {:ok, _} = Sync.run(ctx.opts)
      bead_id = BugReports.get(report.id).bead_id
      br!(ctx, ["update", bead_id, "--add-label", "fixed"])
      br!(ctx, ["close", bead_id, "--reason", "Fixed: objective 767 counts kills again (4f2a9c1)"])
      {:ok, _} = Sync.run(ctx.opts)
      {BugReports.get(report.id), bead_id}
    end

    defp comments(ctx, bead_id), do: Enum.map(bead(ctx, bead_id)["comments"] || [], & &1["text"])

    test "a fix's close time and commit are mirrored onto the report", ctx do
      {report, bead_id} = fixed_report(ctx)
      assert report.status == "fixed"
      assert report.fix_commit == "4f2a9c1"
      assert DateTime.compare(report.fixed_at, Status.closed_at(bead(ctx, bead_id))) == :eq
    end

    test "works now: one thank-you mail and a note on the bead, once", ctx do
      {report, bead_id} = fixed_report(ctx)
      {:ok, _} = BugReports.record_verdict(report, "works", nil)

      assert {:ok, %{verified: 1, reopened: 0}} = Sync.run(ctx.opts)
      assert Enum.any?(comments(ctx, bead_id), &(&1 =~ "it works now"))
      assert Enum.count(mails(ctx), &(&1.subject == "Thank you for checking")) == 1
      assert length(mails(ctx)) == 2, "the fixed mail and the thanks, nothing else"

      r = BugReports.get(report.id)
      assert {r.status, r.notified_status, r.verdict_synced_at != nil} == {"fixed", "verified", true}

      assert {:ok, %{verified: 0}} = Sync.run(ctx.opts)
      assert Enum.count(comments(ctx, bead_id), &(&1 =~ "it works now")) == 1
      assert Enum.count(mails(ctx), &(&1.subject == "Thank you for checking")) == 1
      assert length(mails(ctx)) == 2, "the fixed mail and the thanks, nothing else"
    end

    test "still broken: the bead is reopened with the player's words, the fixed label goes", ctx do
      {report, bead_id} = fixed_report(ctx)
      {:ok, _} = BugReports.record_verdict(report, "still_broken", "#{ctx.character.name} killed 3, still 0 of 10")

      assert {:ok, %{reopened: 1}} = Sync.run(ctx.opts)
      bead = bead(ctx, bead_id)
      assert bead["status"] == "open"
      refute "fixed" in bead["labels"]
      words = Enum.find(comments(ctx, bead_id), &(&1 =~ "still happens"))
      assert words =~ "<player> killed 3, still 0 of 10"
      refute words =~ ctx.character.name

      # The same run mirrored the reopened bead: the report is with the developers again.
      r = BugReports.get(report.id)
      assert r.status == "filed" and r.verdict_synced_at != nil
      assert BezgelorWorld.BugReport.Retest.state(r) == :reopened

      # Fixed again: the player is mailed again and asked again.
      br!(ctx, ["close", bead_id, "--reason", "Fixed: really this time"])
      assert {:ok, %{changed: 1, mailed: 1}} = Sync.run(ctx.opts)
      r = BugReports.get(report.id)
      assert r.status == "fixed" and DateTime.compare(r.fixed_at, r.verdict_at) == :gt
      assert BezgelorWorld.BugReport.Retest.state(r, deploy: [boot_at: DateTime.add(DateTime.utc_now(), 60, :second)]) == :check
    end

    test "beads marked known-issue or retest become tracker_issues with only the text for players", ctx do
      {:ok, known} =
        Br.create(
          %{title: "Internal: the kill credit races the despawn", description: "stack trace here", labels: ["known-issue", "quest-3480", "objective-767"], external_ref: "test:known"},
          ctx.opts
        )

      br!(ctx, ["comments", "add", known, "Internal: looks like the despawn timer"])
      br!(ctx, ["comments", "add", known, "Known issue: The yetis may not count for you."])
      br!(ctx, ["comments", "add", known, "Workaround: Leave the cave and come back."])
      br!(ctx, ["comments", "add", known, "GM workaround: /c quest complete 3480"])

      {:ok, retest} = Br.create(%{title: "retest me", description: "x", labels: ["retest", "quest-5960"], external_ref: "test:retest"}, ctx.opts)
      br!(ctx, ["comments", "add", retest, "Retest: Kill three Skeech, then hand in."])

      assert {:ok, %{marked: 2}} = Sync.run(ctx.opts)

      [issue] = BugReports.known_issues([3480])
      assert issue.bead_id == known
      assert issue.summary == "The yetis may not count for you."
      assert issue.workaround == "Leave the cave and come back."
      assert issue.gm_workaround == "/c quest complete 3480"
      assert issue.objective_ids == [767]

      row = Map.from_struct(issue) |> Map.values() |> Enum.filter(&is_binary/1) |> Enum.join(" ")
      refute row =~ "Internal" or row =~ "stack trace" or row =~ "despawn"

      assert [%{bead_id: ^retest, retest_note: "Kill three Skeech, then hand in.", quest_ids: [5960]}] = BugReports.retest_issues()

      # The label taken off: gone at the next run.
      br!(ctx, ["update", known, "--remove-label", "known-issue"])
      assert {:ok, %{marked: 1}} = Sync.run(ctx.opts)
      assert BugReports.known_issues([3480]) == []
    end
  end

  test "Status reads a fix's commit, the close time, marked comments and label ids" do
    bead = %{
      "close_reason" => "Fixed: report 1234567 counts again (4F2A9C1), see deadbeef",
      "closed_at" => "2026-10-22T21:48:50.229916472Z",
      "labels" => ["quest-3480", "quest-12", "objective-767", "questx-1"],
      "comments" => [%{"text" => "Known issue: first"}, %{"text" => "known issue:  second "}]
    }

    assert Status.fix_commit(bead) == "4f2a9c1"
    assert Status.fix_commit(%{"close_reason" => "Fixed: deadbeef only words"}) == nil
    assert Status.closed_at(bead) == ~U[2026-10-22 21:48:50.229916Z]
    assert Status.comment(bead, "Known issue") == "second"
    assert Status.comment(bead, "Workaround") == nil
    assert Status.label_ids(bead, "quest") == [3480, 12]
    assert Status.label_ids(bead, "objective") == [767]
  end

  test "the triage inbox lists untriaged beads with their report, groups duplicates and flags guesses", ctx do
    quest = %{"id" => 7, "title" => "Hunting Nex", "state" => "accepted", "objectives" => [%{"id" => 767, "done" => false, "progress" => 0, "max" => 10}]}
    context = %{"quest" => quest}
    a = file_report(ctx, %{}, context)
    b = file_report(ctx, %{description: "same thing"}, context)
    c = file_report(ctx, %{area: :housing, quest_id: nil, issue: nil, description: "my door"}, %{})
    {:ok, _} = Sync.run(ctx.opts)

    br!(ctx, ["update", BugReports.get(c.id).bead_id, "--add-label", "triaged"])

    {:ok, items} = Triage.inbox(ctx.opts)
    assert Enum.map(items, & &1.report.id) |> Enum.sort() == [a.id, b.id]
    assert [%{key: {:quest, 7, 767}, items: [_, _]}] = Triage.group(items)

    index = Triage.parse_delta("### Quest spawns\n\nGuesses (1 of 2 records)\n\n* `spawns[0]` Nex Scout: objective 767 has no marker: guess\n")
    text = Triage.render(items, index)
    assert text =~ "2 untriaged player report(s) in 1 group(s)"
    assert text =~ "likely the same problem"
    assert text =~ "GUESS"
    assert text =~ "wildstar-delta.md:5"

    {:ok, all} = Triage.inbox([all: true] ++ ctx.opts)
    assert length(all) == 3
  end
end
