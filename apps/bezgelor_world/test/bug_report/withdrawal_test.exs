defmodule BezgelorWorld.BugReport.WithdrawalTest do
  @moduledoc """
  A player takes back their own open report, in chat and with the Field Kit's request, and brings it
  back (docs/design/bug-reports.md, "Withdrawn by the player"). The sync job's side is in sync_test.exs, the
  website's in my_bug_reports_live_test.exs.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.BugReportFixtures

  alias BezgelorDb.BugReports
  alias BezgelorWorld.BugReport.{Chat, News, Reports, Retest, Withdrawal}

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character, session: session(account, character)}
  end

  defp report(account, attrs \\ %{}) do
    {:ok, r} =
      BugReports.create(%{
        account_id: account.id,
        source: "chat",
        area: "other",
        description: "it broke"
      })

    {:ok, r} = BugReports.update(r, attrs)
    r
  end

  defp say(text, session) do
    {lines, ^session} = Chat.run(text, session)
    Enum.join(lines, "\n")
  end

  defp events do
    test_pid = self()
    handler = "withdrawal-events-#{System.unique_integer([:positive])}"
    send_event = fn _event, _m, meta, _ -> send(test_pid, {:changed, meta.from, meta.to}) end
    :telemetry.attach(handler, [:bezgelor, :bug, :status_changed], send_event, nil)
    on_exit(fn -> :telemetry.detach(handler) end)
  end

  test "/c bug withdraw takes it off the list and says how to undo; /c bug restore brings it back",
       ctx do
    r = report(ctx.account, %{status: "confirmed", bead_id: "bz-1"})
    assert say("list", ctx.session) =~ "#{r.id}. "

    answer = say("withdraw #{r.id}", ctx.session)
    assert answer =~ "removed from your list. The team keeps a copy."
    assert List.last(String.split(answer, "\n")) == "To bring it back: /c bug restore #{r.id}"
    assert %{status: "withdrawn", withdrawn_from: "confirmed"} = BugReports.get(r.id)
    assert say("list", ctx.session) == "No reports in your list. Type /c bug to send one."

    assert say("restore ##{r.id}", ctx.session) ==
             "Report #{r.id} is back in your list: confirmed, we are on it."

    assert %{status: "confirmed", withdrawn_at: nil, withdrawn_from: nil} = BugReports.get(r.id)
    assert say("list", ctx.session) =~ "#{r.id}. "
    assert say("restore #{r.id}", ctx.session) == Withdrawal.refusal(:not_withdrawn)
  end

  test "a second withdrawal says the same, changes nothing and is no second event", ctx do
    events()
    r = report(ctx.account, %{status: "filed"})
    first = say("withdraw #{r.id}", ctx.session)
    at = BugReports.get(r.id).withdrawn_at

    assert say("withdraw #{r.id}", ctx.session) == first
    assert BugReports.get(r.id).withdrawn_at == at
    assert_received {:changed, "filed", "withdrawn"}
    refute_received {:changed, _, _}
  end

  test "a decided report, another player's and a number that is none are refused", ctx do
    for status <- ~w(fixed wont_fix duplicate closed) do
      r = report(ctx.account, %{status: status})
      assert say("withdraw #{r.id}", ctx.session) == Withdrawal.refusal(:not_open)
      assert BugReports.get(r.id).status == status
    end

    {other, _} = account_with_character()
    theirs = report(other)

    for n <- [theirs.id, 0, "-1", 99_999_999, String.duplicate("9", 40)] do
      assert say("withdraw #{n}", ctx.session) == Retest.refusal(:not_found), "#{n}"
      assert say("restore #{n}", ctx.session) == Retest.refusal(:not_found), "#{n}"
    end

    assert BugReports.get(theirs.id).status == "received"
  end

  test "without a number: how to type it; with other words it is a description", ctx do
    assert say("withdraw", ctx.session) =~ "Usage: /c bug withdraw <report number>"
    assert say("restore", ctx.session) =~ "Usage: /c bug restore <report number>"

    for words <- ["withdraw button does nothing", "restore twelve"] do
      {_lines, session} = Chat.run(words, ctx.session)
      assert session[:bug_conversation], "#{words} should start a report"
    end
  end

  test "a withdrawn report still counts for the hourly limit", ctx do
    limits = [context: %{}, now: DateTime.add(DateTime.utc_now(), 60, :second)]
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 1)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)

    r = report(ctx.account)
    :ok = Withdrawal.withdraw(ctx.account.id, r.id)

    assert {:error, :rate_limited} =
             Reports.file(ctx.session, %{area: :other, description: "again"}, limits)
  end

  test "it asks for no retest, whatever the player answered before", ctx do
    now = DateTime.utc_now()
    fixed_at = DateTime.add(now, -60, :second)
    r = report(ctx.account, %{status: "fixed", bead_id: "bz-2", fixed_at: fixed_at})
    {:ok, r} = BugReports.record_verdict(r, "still_broken", "still there", now)
    assert Retest.state(r) == :reopened

    # The sync job took the words to the bead, which is open again.
    {:ok, r} = BugReports.update(r, %{status: "filed", verdict_synced_at: now})
    :ok = Withdrawal.withdraw(ctx.account.id, r.id)
    r = BugReports.get(r.id)

    assert Retest.state(r) == nil
    assert Retest.status_text(r) == "withdrawn by you"
    assert Retest.to_check(ctx.account.id) == []
    assert Retest.queue(ctx.session, false) == []
    assert News.fixes(ctx.session) == []
    assert Retest.notice_line(ctx.account.id) == nil
    assert {:error, :not_fixed} = Retest.confirm(ctx.session, r.id)
  end
end
