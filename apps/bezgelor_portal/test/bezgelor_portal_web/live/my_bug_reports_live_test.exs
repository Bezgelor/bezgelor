defmodule BezgelorPortalWeb.MyBugReportsLiveTest do
  @moduledoc """
  The player's whole list of their own bug reports (`/dashboard/bug-reports`), linked from the
  dashboard's ten newest: every report, newest first, 50 a page, the full text of each. An account
  sees only its own reports, whatever its role; a signed-out visitor is sent to sign in.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  alias BezgelorDb.{Accounts, BugReports}

  defp account do
    {:ok, a} =
      Accounts.create_account(
        "player#{System.unique_integer([:positive])}@test.local",
        "password"
      )

    a
  end

  defp signed_in(account),
    do: Phoenix.ConnTest.init_test_session(build_conn(), %{current_account_id: account.id})

  defp report(account_id, overrides) do
    {:ok, r} =
      BugReports.create(
        Map.merge(
          %{
            account_id: account_id,
            character_name: "Reporter",
            source: "chat",
            area: "quest",
            quest_id: 3480,
            description: "report text",
            context: %{"quest" => %{"id" => 3480, "title" => "Reporting for Duty"}}
          },
          overrides
        )
      )

    r
  end

  # `n` reports, oldest first, each with its own words.
  defp reports(account_id, n),
    do: for(i <- 1..n, do: report(account_id, %{description: "words #{i}"}))

  describe "the list" do
    test "shows every report past the dashboard's ten, newest first" do
      me = account()
      all = reports(me.id, 12)

      {:ok, view, html} = live(signed_in(me), ~p"/dashboard/bug-reports")

      for r <- all, do: assert(has_element?(view, "#my-report-#{r.id}"))

      ids =
        Regex.scan(~r/id="my-report-(\d+)"/, html)
        |> Enum.map(fn [_, id] -> String.to_integer(id) end)

      assert ids == all |> Enum.map(& &1.id) |> Enum.reverse()
      assert has_element?(view, "#my-reports-total", "12")
    end

    test "shows the whole comment, escaped, with the status, reply and fix date" do
      me = account()
      # Near the 500 characters a report may hold, far past the dashboard's one cut-off line.
      long =
        String.duplicate("the door at the end stays shut ", 14) <>
          "<script>alert(1)</script> END-OF-TEXT"

      assert String.length(long) <= BezgelorDb.Schema.BugReport.max_description()
      r = report(me.id, %{description: long})

      {:ok, r} =
        BugReports.update(r, %{
          status: "fixed",
          reply_note: "Live after the restart.",
          fixed_at: ~U[2026-11-20 10:00:00.000000Z]
        })

      {:ok, view, html} = live(signed_in(me), ~p"/dashboard/bug-reports")

      assert has_element?(view, "#my-report-#{r.id} .report-text", "END-OF-TEXT")
      assert has_element?(view, "#my-report-#{r.id}", "Reporting for Duty")
      assert has_element?(view, "#my-report-#{r.id}", "fixed on 2026-11-20")
      assert has_element?(view, "#my-report-#{r.id}", "Live after the restart.")
      refute html =~ "<script>alert(1)</script>"
      assert html =~ "&lt;script&gt;alert(1)&lt;/script&gt;"
    end

    test "pages 50 at a time" do
      me = account()
      all = reports(me.id, 53)
      [oldest, second, third | _] = all
      newest = List.last(all)

      {:ok, view, _} = live(signed_in(me), ~p"/dashboard/bug-reports")
      assert has_element?(view, "#my-report-#{newest.id}")
      refute has_element?(view, "#my-report-#{third.id}")
      assert has_element?(view, "#my-reports-page", "Page 1 of 2")

      view |> element("a", "Older") |> render_click()
      assert_patch(view, ~p"/dashboard/bug-reports?#{%{page: 2}}")
      for r <- [oldest, second, third], do: assert(has_element?(view, "#my-report-#{r.id}"))
      refute has_element?(view, "#my-report-#{newest.id}")
      assert has_element?(view, "#my-reports-page", "Page 2 of 2")
    end

    test "a page number that is not a page shows the nearest page, not an error" do
      me = account()
      [r] = reports(me.id, 1)

      for page <- ["0", "-3", "abc", "99999999999999999999999", "2"] do
        {:ok, view, _} = live(signed_in(me), "/dashboard/bug-reports?page=#{page}")
        assert has_element?(view, "#my-report-#{r.id}"), "page=#{page}"
      end
    end

    test "with none, it says how to start" do
      {:ok, view, _} = live(signed_in(account()), ~p"/dashboard/bug-reports")
      assert has_element?(view, "#my-bug-reports", "/c bug")
    end
  end

  describe "taking a report back" do
    defp press(view, id, label),
      do: view |> element("#my-report-#{id} button", label) |> render_click()

    test "Delete asks first; the second press withdraws it, it stays gray with the date, and Undo restores it" do
      me = account()
      r = report(me.id, %{})
      {:ok, _} = BugReports.update(r, %{status: "filed"})
      {:ok, view, _} = live(signed_in(me), ~p"/dashboard/bug-reports")

      press(view, r.id, "Delete")

      assert has_element?(
               view,
               "#my-report-#{r.id}",
               "This removes it from your list in the game. The team keeps a copy."
             )

      assert BugReports.get(r.id).status == "filed"

      press(view, r.id, "Keep it")
      refute has_element?(view, "#my-report-#{r.id}", "The team keeps a copy.")

      press(view, r.id, "Delete")
      press(view, r.id, "Yes, delete")
      assert %{status: "withdrawn", withdrawn_at: at} = BugReports.get(r.id)
      day = Calendar.strftime(at, "%Y-%m-%d")

      assert has_element?(
               view,
               "#my-report-#{r.id}[class*='text-base-content/50']",
               "withdrawn by you on #{day}"
             )

      refute has_element?(view, "#my-report-#{r.id} button", "Delete")

      press(view, r.id, "Undo")
      assert BugReports.get(r.id).status == "filed"
      assert has_element?(view, "#my-report-#{r.id}", "with the developers")
      assert has_element?(view, "#my-report-#{r.id} button", "Delete")
    end

    test "a decided report has no button, and one decided since the page was read is refused" do
      me = account()
      {:ok, fixed} = me.id |> report(%{}) |> BugReports.update(%{status: "fixed"})
      open = report(me.id, %{})
      {:ok, view, _} = live(signed_in(me), ~p"/dashboard/bug-reports")
      refute has_element?(view, "#my-report-#{fixed.id} button")

      press(view, open.id, "Delete")
      {:ok, _} = BugReports.update(open, %{status: "closed"})
      assert press(view, open.id, "Yes, delete") =~ "already fixed or closed"
      assert BugReports.get(open.id).status == "closed"
    end

    test "an event made by hand reaches no other account's report" do
      me = account()
      theirs = report(account().id, %{})
      {:ok, view, _} = live(signed_in(me), ~p"/dashboard/bug-reports")

      for id <- [to_string(theirs.id), "0", "x", "", String.duplicate("9", 40), %{"a" => 1}],
          event <- ["withdraw", "restore"],
          do:
            assert(
              render_hook(view, event, %{"id" => id}) =~ "You have no report with that number."
            )

      assert BugReports.get(theirs.id).status == "received"
    end

    test "the dashboard leaves it out, and with none left still leads to the undo" do
      me = account()
      r = report(me.id, %{})
      {:ok, _} = BugReports.withdraw(me.id, r.id)

      {:ok, view, _} = live(signed_in(me), ~p"/dashboard")
      refute has_element?(view, "#my-report-#{r.id}")
      assert has_element?(view, "#my-bug-reports", "You withdrew all the reports you sent.")
      assert has_element?(view, ~s(#my-bug-reports a[href="/dashboard/bug-reports"]))
      refute has_element?(view, "#my-bug-reports", "You have not sent any reports.")
    end
  end

  describe "the dashboard" do
    test "keeps its ten newest and links the whole list with the count" do
      me = account()
      all = reports(me.id, 11)

      {:ok, view, _} = live(signed_in(me), ~p"/dashboard")
      refute has_element?(view, "#my-report-#{hd(all).id}")
      assert has_element?(view, "#my-report-#{List.last(all).id}")
      assert has_element?(view, ~s(a[href="/dashboard/bug-reports"]), "See all 11 reports")
    end

    test "with no reports there is no link" do
      {:ok, view, _} = live(signed_in(account()), ~p"/dashboard")
      refute has_element?(view, ~s(a[href="/dashboard/bug-reports"]))
    end
  end

  describe "only your own reports" do
    test "another account's reports and email never render" do
      me = account()
      other = account()
      mine = report(me.id, %{description: "my words"})
      theirs = report(other.id, %{description: "their words", character_name: "Othername"})

      {:ok, view, html} = live(signed_in(me), ~p"/dashboard/bug-reports")
      assert has_element?(view, "#my-report-#{mine.id}")
      refute has_element?(view, "#my-report-#{theirs.id}")
      refute html =~ "their words"
      refute html =~ "Othername"
      refute html =~ other.email
      assert has_element?(view, "#my-reports-total", "1")

      # Parameters naming the other account or its report are ignored.
      for query <- [
            "account_id=#{other.id}",
            "id=#{theirs.id}",
            "before=#{theirs.id + 1}",
            "per_page=1000"
          ] do
        {:ok, view, html} = live(signed_in(me), "/dashboard/bug-reports?" <> query)
        refute has_element?(view, "#my-report-#{theirs.id}"), query
        refute html =~ "their words", query
      end
    end

    test "the other account sees its own and not mine" do
      me = account()
      other = account()
      mine = report(me.id, %{description: "my words"})
      theirs = report(other.id, %{description: "their words"})

      {:ok, view, html} = live(signed_in(other), ~p"/dashboard/bug-reports")
      assert has_element?(view, "#my-report-#{theirs.id}")
      refute has_element?(view, "#my-report-#{mine.id}")
      refute html =~ "my words"
    end

    @tag permissions: ["bugs.view"]
    test "staff see only their own reports here", %{conn: conn, admin: staff} do
      player = account()
      own = report(staff.id, %{description: "staff words"})
      players = report(player.id, %{description: "player words"})

      {:ok, view, html} = live(conn, ~p"/dashboard/bug-reports")
      assert has_element?(view, "#my-report-#{own.id}")
      refute has_element?(view, "#my-report-#{players.id}")
      refute html =~ "player words"
      refute html =~ player.email
      assert has_element?(view, "#my-reports-total", "1")
    end

    test "add-on errors are not the player's reports" do
      me = account()

      addon =
        report(me.id, %{source: "field_kit_error", area: "other", description: "addon fault"})

      {:ok, view, _} = live(signed_in(me), ~p"/dashboard/bug-reports")
      refute has_element?(view, "#my-report-#{addon.id}")
    end

    test "a signed-out visitor is sent to sign in" do
      assert {:error, {:redirect, %{to: "/login"}}} =
               live(build_conn(), ~p"/dashboard/bug-reports")
    end

    test "the page size is capped and the count is the account's own" do
      me = account()
      other = account()
      reports(me.id, 3)
      reports(other.id, 2)

      assert BugReports.per_page_max() == 50
      assert length(BugReports.page_for_account(me.id, 1, 10_000)) == 3
      assert BugReports.count_for_account(me.id) == 3
      assert BugReports.count_for_account(other.id) == 2

      mine = reports(me.id, 60)
      assert length(BugReports.page_for_account(me.id, 1, 10_000)) == 50
      assert length(BugReports.page_for_account(me.id, 2, 50)) == 13
      assert BugReports.page_for_account(me.id, 1, 50) |> Enum.all?(&(&1.account_id == me.id))
      assert hd(BugReports.page_for_account(me.id, 1, 50)).id == List.last(mine).id
    end
  end
end
