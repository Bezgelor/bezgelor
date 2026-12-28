defmodule BezgelorWorld.BugReport.RetestTest do
  @moduledoc """
  The retest queue, "reported, fixed, confirmed" (docs/design/bug-reports.md): where a report
  stands is derived from the report and the running server (the fixing commit, else closed and
  restarted since); a player answers only their own fixed reports, by chat (`/c bug list`,
  `confirm`, `reopen`, `retest`) or the Field Kit; testers also see the beads marked `retest`
  with the quest setup for each; the login reminder.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  import BezgelorWorld.BugReportFixtures

  alias BezgelorDb.BugReports
  alias BezgelorWorld.BugReport.{Chat, Deploy, Replies, Reports, Retest}

  @boot ~U[2026-10-22 12:00:00.000000Z]
  @before ~U[2026-10-22 09:00:00.000000Z]
  @after_boot ~U[2026-10-22 15:00:00.000000Z]

  setup do
    previous = Application.get_env(:bezgelor_world, :bug_reports)
    Application.put_env(:bezgelor_world, :bug_reports, min_gap_s: 0, max_per_hour: 50)
    on_exit(fn -> Application.put_env(:bezgelor_world, :bug_reports, previous || []) end)

    {account, character} = account_with_character()
    {:ok, account: account, character: character, session: session(account, character)}
  end

  defp deploy(extra \\ []),
    do: [deploy: Keyword.merge([boot_at: @boot, includes: fn _ -> :unknown end], extra)]

  defp report(ctx, attrs \\ %{}) do
    context = %{"quest" => %{"id" => 7, "title" => "Hunting Nex"}}

    {:ok, r} =
      Reports.file(ctx.session, %{area: :quest, quest_id: 7, description: "does not count"},
        context: context,
        now:
          DateTime.add(DateTime.utc_now(), 10_000 * System.unique_integer([:positive]), :second)
      )

    {:ok, r} = BugReports.update(r, Map.merge(%{bead_id: "bz-#{r.id}"}, attrs))
    r
  end

  defp fixed(ctx, at \\ @before, extra \\ %{}),
    do: report(ctx, Map.merge(%{status: "fixed", bead_status: "closed", fixed_at: at}, extra))

  describe "where a report stands" do
    test "fixed before the server started: please check; fixed after: the next update", ctx do
      assert Retest.state(fixed(ctx, @before), deploy()) == :check
      assert Retest.state(fixed(ctx, @after_boot), deploy()) == :awaiting_deploy
      assert Retest.state(report(ctx, %{status: "confirmed"}), deploy()) == nil
    end

    test "a fixing commit decides when git can tell, whatever the restart says", ctx do
      r = fixed(ctx, @after_boot, %{fix_commit: "4f2a9c1"})
      assert Retest.state(r, deploy(includes: fn "4f2a9c1" -> true end)) == :check

      r = fixed(ctx, @before, %{fix_commit: "4f2a9c1"})
      assert Retest.state(r, deploy(includes: fn _ -> false end)) == :awaiting_deploy
      assert Retest.state(r, deploy(includes: fn _ -> :unknown end)) == :check
    end

    test "a verdict answers the fix it was given for; a newer fix asks again", ctx do
      r = fixed(ctx, @before)
      {:ok, r} = BugReports.record_verdict(r, "works", nil, @after_boot)
      assert Retest.state(r, deploy()) == :works

      {:ok, r} = BugReports.record_verdict(r, "still_broken", "still 0 of 10", @after_boot)
      assert Retest.state(r, deploy()) == :reopened

      # The bead was reopened, then fixed again later: the old verdict no longer counts.
      later = DateTime.add(@after_boot, 3600, :second)
      {:ok, r} = BugReports.update(r, %{fixed_at: later})
      assert Retest.state(r, deploy(boot_at: DateTime.add(later, 60, :second))) == :check
    end

    test "the status words follow the retest state" do
      assert Retest.status_text(%{status: "filed", player_verdict: nil, verdict_at: nil}) ==
               "with the developers"
    end
  end

  describe "Deploy" do
    test "no fix time, no deploy; the restart rule compares the start with the fix" do
      refute Deploy.deployed?(%{fixed_at: nil})
      assert Deploy.deployed?(%{fixed_at: @before, fix_commit: nil}, boot_at: @boot)
      refute Deploy.deployed?(%{fixed_at: @after_boot, fix_commit: nil}, boot_at: @boot)
    end

    test "git's answer wins over the restart rule; an unknown answer falls back to it" do
      r = %{fixed_at: @after_boot, fix_commit: "abc1234"}
      assert Deploy.deployed?(r, boot_at: @boot, includes: fn _ -> true end)

      refute Deploy.deployed?(%{r | fixed_at: @before},
               boot_at: @boot,
               includes: fn _ -> false end
             )

      refute Deploy.deployed?(r, boot_at: @boot, includes: fn _ -> :unknown end)
    end

    test "the start time is the VM's, before now; a made-up commit is unknown to git" do
      assert DateTime.compare(Deploy.boot_at(), DateTime.utc_now()) == :lt
      assert Deploy.includes?("not a commit") == :unknown
    end
  end

  describe "the player's check" do
    test "works now: recorded, and only once", ctx do
      r = fixed(ctx)
      assert {:ok, %{player_verdict: "works"}} = Retest.confirm(ctx.session, r.id, deploy())
      assert {:error, :already} = Retest.confirm(ctx.session, r.id, deploy())
      assert [%{id: id}] = BugReports.pending_verdicts()
      assert id == r.id
    end

    test "still broken needs the player's words, and keeps them", ctx do
      r = fixed(ctx)
      assert {:error, :empty_note} = Retest.reopen(ctx.session, r.id, "  ", deploy())
      long = String.duplicate("x", BezgelorDb.Schema.BugReport.max_note() + 1)
      assert {:error, :too_long} = Retest.reopen(ctx.session, r.id, long, deploy())

      assert {:ok, r} =
               Retest.reopen(ctx.session, r.id, "Still 0 of 10\nafter the kill", deploy())

      assert r.player_verdict == "still_broken"
      assert r.player_note == "Still 0 of 10 after the kill"
    end

    test "a player acts only on their own reports; another's is not found", ctx do
      r = fixed(ctx)
      {other, other_character} = account_with_character()
      theirs = session(other, other_character)

      assert {:error, :not_found} = Retest.confirm(theirs, r.id, deploy())
      assert {:error, :not_found} = Retest.reopen(theirs, r.id, "mine now", deploy())
      assert {:error, :not_found} = Retest.confirm(ctx.session, 999_999_999, deploy())
      assert BugReports.get(r.id).player_verdict == nil
    end

    test "only a deployed fix can be checked", ctx do
      assert {:error, :not_fixed} = Retest.confirm(ctx.session, report(ctx).id, deploy())

      assert {:error, :not_deployed} =
               Retest.confirm(ctx.session, fixed(ctx, @after_boot).id, deploy())
    end
  end

  describe "the chat commands" do
    test "/c bug list shows a fixed report as please check, with how to answer", ctx do
      r = fixed(ctx)
      {lines, _} = Chat.run("list", ctx.session, retest: deploy())
      assert "#{r.id}. Quest Hunting Nex: fixed, please check it" in lines
      assert Enum.any?(lines, &(&1 =~ "/c bug confirm #{r.id}" and &1 =~ "/c bug reopen #{r.id}"))
    end

    test "/c bug confirm and /c bug reopen", ctx do
      a = fixed(ctx)
      b = fixed(ctx)

      {[line], _} = Chat.run("confirm #{a.id}", ctx.session, retest: deploy())
      assert line =~ "Thank you for checking"
      assert BugReports.get(a.id).player_verdict == "works"

      {[line], _} =
        Chat.run("reopen #{b.id} the yetis still do not count", ctx.session, retest: deploy())

      assert line =~ "reopened with your words"
      assert BugReports.get(b.id).player_note == "the yetis still do not count"

      {[line], _} = Chat.run("reopen #{b.id}", ctx.session, retest: deploy())
      assert line == Retest.refusal(:empty_note)
      {[line], _} = Chat.run("reopen #{b.id} once more", ctx.session, retest: deploy())
      assert line == Retest.refusal(:already)

      {[usage], _} = Chat.run("confirm", ctx.session)
      assert usage =~ "Usage: /c bug confirm"
      {[usage], _} = Chat.run("reopen soon", ctx.session)
      assert usage =~ "Usage: /c bug reopen"

      {lines, _} = Chat.run("list", ctx.session, retest: deploy())
      assert "#{a.id}. Quest Hunting Nex: fixed, you confirmed it works" in lines
      assert "#{b.id}. Quest Hunting Nex: reopened with your words" in lines
    end

    test "another player's report number is refused in chat too", ctx do
      r = fixed(ctx)
      {other, other_character} = account_with_character()
      {[line], _} = Chat.run("confirm #{r.id}", session(other, other_character), retest: deploy())
      assert line == Retest.refusal(:not_found)
    end

    test "a number longer than any report's is no report's, in all four commands, below zero too",
         ctx do
      long = String.duplicate("9", 20)

      for command <- [
            "confirm #{long}",
            "confirm -#{long}",
            "reopen #{long} still there",
            "withdraw #{long}",
            "restore #{long}"
          ] do
        assert {[line], _} = Chat.run(command, ctx.session)
        assert line == Retest.refusal(:not_found), command
      end
    end

    test "/c bug retest: a player sees their own; a tester also the retest beads, with the setup",
         ctx do
      r = fixed(ctx)
      _waiting = fixed(ctx, @after_boot)

      {:ok, _} =
        BugReports.replace_tracker_issues([
          %{
            bead_id: "bz-rt",
            retest: true,
            bead_status: "closed",
            quest_ids: [3480],
            retest_note: "Kill three, hand in.",
            synced_at: DateTime.utc_now()
          }
        ])

      {player, _} = Chat.run("retest", ctx.session, retest: deploy(), tester?: false)
      assert Enum.any?(player, &(&1 =~ "#{r.id}. 'Hunting Nex': fixed, please check it"))
      assert Enum.any?(player, &(&1 =~ "coming with the next server update"))
      refute Enum.any?(player, &(&1 =~ "bz-rt" or &1 =~ "Set up:"))

      {tester, _} = Chat.run("retest", ctx.session, retest: deploy(), tester?: true)
      assert Enum.any?(tester, &(&1 =~ "Bead bz-rt"))
      assert "   Kill three, hand in." in tester
      assert "   Set up: /c quest setup 3480 reset level add go" in tester
      assert "   Set up: /c quest setup 7 reset level add go" in tester
    end

    @tag skip: @needs_client_data
    test "/c bug list and Chat.recent: open and fixed reports carry what was written, the target and the date",
         ctx do
      today = DateTime.to_date(DateTime.utc_now()) |> Date.to_iso8601()

      {:ok, ability} =
        Reports.file(
          ctx.session,
          %{area: :combat, ability_id: 3, description: "Martin Fury hits twice"},
          now: DateTime.add(DateTime.utc_now(), 10_000, :second)
        )

      {:ok, _} = BugReports.update(ability, %{status: "filed", bead_id: "bz-ab"})

      {:ok, creature} =
        BugReports.create(%{
          account_id: ctx.account.id,
          character_id: ctx.character.id,
          source: "chat",
          area: "npc",
          target_creature_id: 55,
          description: "The smuggler stands in the wall",
          context: %{}
        })

      {:ok, creature} =
        BugReports.update(creature, %{
          status: "confirmed",
          bead_id: "bz-cr",
          reply_note: "We are looking at it."
        })

      by_id = Map.new(Chat.recent(ctx.session, 5, retest: deploy()), &{&1.id, &1})
      a = by_id[ability.id]
      assert a.target == "Martin Fury"
      assert a.category == "Combat or an ability"
      assert a.description == "Martin Fury hits twice"
      assert a.filed == today
      assert a.note == nil
      c = by_id[creature.id]
      assert c.target == "Darkspur Smuggler"
      assert c.note == "We are looking at it."

      {lines, _} = Chat.run("list", ctx.session, retest: deploy())
      assert "#{ability.id}. Combat or an ability: with the developers" in lines
      assert "   Category: Combat or an ability" in lines
      assert "   You wrote: \"Martin Fury hits twice\"" in lines
      assert "   We said: We are looking at it." in lines
      assert "   You wrote: \"The smuggler stands in the wall\"" in lines
    end

    test "nothing to retest says so", ctx do
      assert {["Nothing waits for a retest."], _} =
               Chat.run("retest", ctx.session, tester?: false)
    end
  end

  describe "telling the player" do
    test "the login line: one fixed report by name, several by count, none nothing", ctx do
      assert Retest.notice_line(ctx.account.id, deploy()) == nil
      a = fixed(ctx)

      assert Retest.notice_line(ctx.account.id, deploy()) =~
               "The problem you reported in 'Hunting Nex' is fixed"

      assert Retest.notice_line(ctx.account.id, deploy()) =~ "/c bug confirm #{a.id}"

      _b = fixed(ctx)
      assert Retest.notice_line(ctx.account.id, deploy()) =~ "2 problems you reported are fixed"
    end

    test "the thank-you mail for a confirmed fix", ctx do
      {subject, body} = Replies.text(fixed(ctx), "verified")
      assert subject == "Thank you for checking"
      assert body =~ "Hunting Nex" and body =~ "closed your report"
    end
  end
end
