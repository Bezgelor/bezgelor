defmodule BezgelorPortalWeb.Admin.BugReportsLiveTest do
  @moduledoc """
  Staff page for player bug reports (`bugs.view`, audited) and the player's own list on the
  dashboard (docs/design/bug-reports.md).
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import Ecto.Query

  alias BezgelorDb.{BugReports, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  @moduletag permissions: ["bugs.view"]

  defp report(account_id, overrides \\ %{}) do
    {:ok, r} =
      BugReports.create(
        Map.merge(
          %{
            account_id: account_id,
            character_id: nil,
            character_name: "Reporter",
            source: "chat",
            area: "quest",
            quest_id: 3480,
            description: "the tracker says 0",
            context: %{
              "character" => %{"class_name" => "Warrior", "level" => 3},
              "world" => %{"world_id" => 426, "world_name" => "Northern Wilds", "zone_id" => 647, "instance_id" => 1},
              "position" => [1.0, 2.0, 3.0],
              "server" => %{"client_build" => 16_042, "version" => "0.1.0"},
              "quest" => %{
                "id" => 3480,
                "title" => "Reporting for Duty",
                "state" => "accepted",
                "objectives" => [%{"id" => 767, "type" => 2, "text" => "Kill yetis", "progress" => 2, "max" => 10, "done" => false}]
              },
              "recent_casts" => [%{"ability" => "Rapid Strike", "ago_s" => 4, "target_guid" => 77}],
              "events" => [%{"at" => "2026-10-12T21:30:01Z", "type" => "combat.kill", "subject" => nil}],
              "log" => [%{"at" => "2026-10-12T21:30:02.123Z", "level" => "warning", "text" => "[Quest] something odd"}],
              "unhandled" => [],
              "recording" => ["-4.0 s  the player casts spell 1 at unit 77", "-2.5 s  unit 77 dies"]
            }
          },
          overrides
        )
      )

    r
  end

  test "needs bugs.view", %{conn: conn} do
    conn = Phoenix.ConnTest.init_test_session(conn, %{current_account_id: admin_account(["server.view_logs"]).id})
    assert {:error, {:redirect, %{to: "/admin"}}} = live(conn, ~p"/admin/bug-reports")
  end

  test "lists reports with status, quest title and bead id; filters by status", %{conn: conn, admin: admin} do
    r1 = report(admin.id)
    {:ok, r2} = BugReports.update(report(admin.id, %{area: "housing", quest_id: nil, context: %{}}), %{status: "fixed", bead_id: "bz-xyz"})

    {:ok, view, html} = live(conn, ~p"/admin/bug-reports")
    assert html =~ "Reporting for Duty"
    assert has_element?(view, "#report-#{r1.id}", "received")
    assert has_element?(view, "#report-#{r2.id}", "bz-xyz")
    assert has_element?(view, "#status-counts", "fixed: 1")

    view |> form("form[phx-change=filter]", %{"status" => "fixed"}) |> render_change()
    assert_patch(view, ~p"/admin/bug-reports?#{%{status: "fixed"}}")
    refute has_element?(view, "#report-#{r1.id}")
    assert has_element?(view, "#report-#{r2.id}")
  end

  test "a withdrawn report has its badge, its filter, and when and from what it was withdrawn", %{conn: conn, admin: admin} do
    kept = report(admin.id)
    r = report(admin.id)
    {:ok, _} = BugReports.withdraw(admin.id, r.id, ~U[2026-12-28 20:15:00.000000Z])

    {:ok, view, _} = live(conn, ~p"/admin/bug-reports")
    assert has_element?(view, "#report-#{r.id} .badge", "withdrawn")
    assert has_element?(view, "#status-counts", "withdrawn: 1")
    view |> form("form[phx-change=filter]", %{"status" => "withdrawn"}) |> render_change()
    assert has_element?(view, "#report-#{r.id}")
    refute has_element?(view, "#report-#{kept.id}")

    {:ok, view, _} = live(conn, ~p"/admin/bug-reports/#{r.id}")
    assert has_element?(view, "#withdrawn", "withdrew this report on 2026-12-28 20:15 UTC. It was received before. They get no mail about it.")

    # Open again without an undo (a server on the release before ran its sync): the line would be wrong.
    {:ok, _} = BugReports.update(BugReports.get(r.id), %{status: "filed", bead_id: "bz-again"})
    {:ok, view, _} = live(conn, ~p"/admin/bug-reports/#{r.id}")
    refute has_element?(view, "#withdrawn")

    {:ok, view, _} = live(conn, ~p"/admin/bug-reports/#{kept.id}")
    refute has_element?(view, "#withdrawn")

    # Nothing in the server sets the status without a date; the page opens even so.
    {:ok, _} = BugReports.update(kept, %{status: "withdrawn"})
    {:ok, view, _} = live(conn, ~p"/admin/bug-reports/#{kept.id}")
    refute has_element?(view, "#withdrawn")
  end

  test "opening a report shows the captured context and writes an audit entry", %{conn: conn, admin: admin} do
    {:ok, r} = BugReports.update(report(admin.id), %{bead_id: "bz-abc", status: "filed"})

    {:ok, view, _} = live(conn, ~p"/admin/bug-reports")
    view |> element("a", "#{r.id}") |> render_click()
    assert_patch(view, ~p"/admin/bug-reports/#{r.id}")

    assert has_element?(view, "#bead-id", "bz-abc")
    assert has_element?(view, "#report-text", "the tracker says 0")
    assert has_element?(view, "#ctx-who", "Northern Wilds")
    assert has_element?(view, "#ctx-who", "Warrior level 3")
    assert has_element?(view, "#ctx-quest", "objective 767")
    assert has_element?(view, "#ctx-quest", "2/10")
    assert has_element?(view, "#ctx-casts", "Rapid Strike")
    assert has_element?(view, "#ctx-events", "combat.kill")
    assert has_element?(view, "#ctx-log", "something odd")
    assert has_element?(view, "#ctx-recording", "unit 77 dies")

    audit = Repo.one(from a in AdminAuditLog, where: a.action == "bugs.view_report" and a.target_id == ^r.id)
    assert audit.admin_account_id == admin.id
    assert audit.target_type == "bug_report"
  end

  test "staff can filter challenge reports and inspect the selected challenge", %{
    conn: conn,
    admin: admin
  } do
    quest = report(admin.id)
    attrs = %{source: "field_kit", area: "challenge", quest_id: nil, context: %{}}
    unselected = report(admin.id, attrs)

    challenge = %{
      "id" => 71,
      "title" => "Pilfering Pearls",
      "active" => true,
      "count" => 4,
      "goal" => 10,
      "tier" => 1,
      "remaining_ms" => 4200,
      "unlocked" => true,
      "last_tier" => 0,
      "cooldown_ms" => 0,
      "completion_count" => 2,
      "failure_count" => 0
    }

    r = report(admin.id, %{attrs | context: %{"challenge" => challenge}})
    {:ok, view, _} = live(conn, ~p"/admin/bug-reports")
    view |> form("form[phx-change=filter]", %{"area" => "challenge"}) |> render_change()
    assert_patch(view, ~p"/admin/bug-reports?#{%{area: "challenge"}}")
    refute has_element?(view, "#report-#{quest.id}")
    assert has_element?(view, "#report-#{unselected.id}", "Challenges")
    assert has_element?(view, "#report-#{r.id}", "Pilfering Pearls (id 71)")

    view |> element("#report-#{r.id} a") |> render_click()
    assert has_element?(view, "#ctx-challenge", "Pilfering Pearls (id 71)")
    assert has_element?(view, "#ctx-challenge", "progress 4/10, tier 1, 4200 ms left")
    assert has_element?(view, "#ctx-challenge", "2 completions, 0 failures")
    refute has_element?(view, "#ctx-challenge", "Cooldown")
    refute has_element?(view, "#ctx-challenge", "Last tier")
    refute has_element?(view, "#ctx-quest")

    {:ok, dashboard, _} = live(conn, ~p"/dashboard")
    assert has_element?(dashboard, "#my-report-#{unselected.id}", "Challenges")
    assert has_element?(dashboard, "#my-report-#{r.id}", "Pilfering Pearls (id 71)")
    refute has_element?(dashboard, "#my-report-#{r.id}", "4200 ms")
  end

  test "an error the Field Kit caught in itself shows its message, place, step, version and stack", %{conn: conn, admin: admin} do
    r =
      report(admin.id, %{
        source: "field_kit_error",
        area: "other",
        quest_id: nil,
        description: "Field Kit error: attempt to call method 'GetState' (a nil value) at Tester.lua:109",
        context: %{
          "addon_error" => %{
            "message" => "attempt to call method 'GetState' (a nil value)",
            "where" => "Tester.lua:109",
            "step" => "OnQuestLogChanged",
            "version" => "1.0.1",
            "count" => 3,
            "stack" => "stack traceback:\n\tTester.lua:109: in function 'TesterQuestsInLog'"
          }
        }
      })

    {:ok, view, _} = live(conn, ~p"/admin/bug-reports/#{r.id}")
    assert has_element?(view, "#ctx-addon-error", "at Tester.lua:109")
    assert has_element?(view, "#ctx-addon-error", "While OnQuestLogChanged; Field Kit 1.0.1;")
    assert has_element?(view, "#ctx-addon-error", "in function 'TesterQuestsInLog'")
  end

  test "the list itself is not audited, a missing report goes back to the list", %{conn: conn, admin: admin} do
    report(admin.id)
    {:ok, _view, _} = live(conn, ~p"/admin/bug-reports")
    assert Repo.aggregate(from(a in AdminAuditLog, where: a.action == "bugs.view_report"), :count) == 0

    assert {:error, {:live_redirect, %{to: "/admin/bug-reports"}}} = live(conn, ~p"/admin/bug-reports/999999")
  end

  test "the sync button needs bugs.manage", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/bug-reports")
    refute has_element?(view, "#sync-now")
    html = render_hook(view, "sync", %{})
    assert html =~ "bugs.manage"
  end

  describe "with bugs.manage" do
    @describetag permissions: ["bugs.view", "bugs.manage"]

    test "the sync button runs the sync, audited", %{conn: conn, admin: admin} do
      {:ok, view, _} = live(conn, ~p"/admin/bug-reports")
      assert has_element?(view, "#sync-now")
      render_click(element(view, "#sync-now"))
      assert Repo.aggregate(from(a in AdminAuditLog, where: a.action == "bugs.sync" and a.admin_account_id == ^admin.id), :count) == 1
    end
  end

  describe "the player's own list (dashboard)" do
    test "shows my reports with their status and the reply, not other players' reports", %{conn: conn, admin: me} do
      {:ok, other} = BezgelorDb.Accounts.create_account("other#{System.unique_integer([:positive])}@test.local", "password")
      mine = report(me.id, %{description: "my words"})
      {:ok, mine} = BugReports.update(mine, %{status: "fixed", reply_note: "Live after the next restart."})
      theirs = report(other.id, %{description: "their words"})

      {:ok, view, _} = live(conn, ~p"/dashboard")
      assert has_element?(view, "#my-report-#{mine.id}", "Reporting for Duty")
      assert has_element?(view, "#my-report-#{mine.id}", "my words")
      assert has_element?(view, "#my-report-#{mine.id}", "fixed")
      assert has_element?(view, "#my-report-#{mine.id}", "Live after the next restart.")
      refute has_element?(view, "#my-report-#{theirs.id}")
      refute render(view) =~ "their words"
    end

    test "with none, it says how to start", %{conn: conn} do
      {:ok, view, _} = live(conn, ~p"/dashboard")
      assert has_element?(view, "#my-bug-reports", "/c bug")
    end
  end
end
