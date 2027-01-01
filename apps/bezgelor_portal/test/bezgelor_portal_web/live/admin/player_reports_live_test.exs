defmodule BezgelorPortalWeb.Admin.PlayerReportsLiveTest do
  @moduledoc """
  The staff queue of the Report Player window (`reports.view`, audited; deciding needs
  `reports.handle`), docs/design/player-reports.md.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import Ecto.Query

  alias BezgelorDb.{ChatModeration, Mail, PlayerReports, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  @moduletag permissions: ["reports.view"]

  defp report(overrides \\ %{}) do
    {:ok, r, :new} =
      PlayerReports.file(
        Map.merge(
          %{
            realm_id: 1,
            reporter_account_id: 1001,
            reporter_character_id: 11,
            reporter_name: "Reporter",
            target_account_id: 2002,
            target_character_id: 22,
            target_name: "Goldseller",
            reason: "spam",
            source: "chat",
            text: "cheap <b>gold</b> here"
          },
          overrides
        ),
        100
      )

    r
  end

  defp audits(action),
    do: Repo.all(from a in AdminAuditLog, where: a.action == ^action, order_by: a.id)

  test "needs reports.view: bug reports and the chat log do not open it", %{conn: conn} do
    r = report()
    other = admin_account(["bugs.view", "chat.view_logs", "server.view_logs"])
    conn = Phoenix.ConnTest.init_test_session(conn, %{current_account_id: other.id})
    assert {:error, {:redirect, %{to: "/admin"}}} = live(conn, ~p"/admin/player-reports")
    assert {:error, {:redirect, %{to: "/admin"}}} = live(conn, ~p"/admin/player-reports/#{r.id}")
  end

  test "the list shows the open reports without their text, and filters", %{conn: conn} do
    open = report()
    acted = report(%{target_name: "Botter", reason: "bot", source: "in_world", text: nil})
    {:ok, _} = PlayerReports.handle(acted, "acted", 1, nil)

    {:ok, view, html} = live(conn, ~p"/admin/player-reports")
    assert has_element?(view, "#report-#{open.id}", "Goldseller")
    assert has_element?(view, "#report-#{open.id}", "a chat line")
    refute has_element?(view, "#report-#{acted.id}")
    refute html =~ "gold</b>" or html =~ "cheap"
    assert has_element?(view, "#status-counts", "Action taken: 1")
    refute has_element?(view, "#older")

    view |> form("#filter-form", %{"status" => "all", "reason" => "bot"}) |> render_change()
    assert_patch(view, ~p"/admin/player-reports?#{%{reason: "bot", status: "all"}}")
    assert has_element?(view, "#report-#{acted.id}", "Botting")
    refute has_element?(view, "#report-#{open.id}")
    assert audits("reports.view_report") == []
  end

  test "opening a report shows it and is audited, without the text or a name", %{
    conn: conn,
    admin: admin
  } do
    r = report()
    report(%{reporter_account_id: 1002})

    {:ok, view, _} = live(conn, ~p"/admin/player-reports")
    view |> element("#report-#{r.id} a") |> render_click()
    assert_patch(view, ~p"/admin/player-reports/#{r.id}")

    assert has_element?(view, "#report-text", "cheap <b>gold</b> here")
    refute has_element?(view, "#report-text b")
    assert has_element?(view, "#report-target", "Goldseller")

    assert has_element?(
             view,
             "#report-target",
             "Other reports about this account: 1, from 1 account(s); 1 open."
           )

    assert has_element?(view, "#report-from", "Reporter")
    # the server's own records need their own permissions
    refute has_element?(view, "#chat-record")
    refute has_element?(view, "#mail-record")

    assert [audit] = audits("reports.view_report")
    assert audit.admin_account_id == admin.id
    assert {audit.target_type, audit.target_id} == {"player_report", r.id}
    refute inspect(audit.details) =~ "gold"
    refute inspect(audit.details) =~ "Goldseller"
  end

  test "a report that does not exist goes back to the list", %{conn: conn} do
    for id <- ["999999", "x", "99999999999999999999999"],
        do:
          assert(
            {:error, {:live_redirect, %{to: "/admin/player-reports"}}} =
              live(conn, ~p"/admin/player-reports/#{id}")
          )
  end

  test "without reports.handle there is no form and a pushed event is refused", %{conn: conn} do
    r = report()
    {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{r.id}")
    refute has_element?(view, "#handle-form")
    html = render_hook(view, "handle", %{"status" => "acted", "note" => "x"})
    assert html =~ "You don&#39;t have the reports.handle permission"
    assert PlayerReports.get(r.id).status == "open"
    assert audits("reports.handle") == []
  end

  describe "with reports.handle" do
    @describetag permissions: ["reports.view", "reports.handle"]

    test "a decision is saved with its note and audited, without the note", %{
      conn: conn,
      admin: admin
    } do
      r = report()
      {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{r.id}")

      view
      |> form("#handle-form", %{"status" => "acted", "note" => "muted for a day"})
      |> render_submit()

      assert has_element?(view, "#report-status", "Action taken")
      assert has_element?(view, "#decision", admin.email)

      assert %{status: "acted", note: "muted for a day", handled_by: by} = PlayerReports.get(r.id)
      assert by == admin.id
      assert [audit] = audits("reports.handle")
      assert audit.target_id == r.id
      assert audit.details == %{"status" => "acted"} or audit.details == %{status: "acted"}
    end

    test "the second of two decisions is told about the first", %{conn: conn} do
      r = report()
      {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{r.id}")
      {:ok, _} = PlayerReports.handle(r, "dismissed", 1, "looked at it")

      html = view |> form("#handle-form", %{"status" => "acted", "note" => ""}) |> render_submit()
      assert html =~ "Somebody else decided this report first"
      assert has_element?(view, "#report-status", "No action")
      assert PlayerReports.get(r.id).status == "dismissed"
    end

    test "an unknown decision, or one from the list, changes nothing", %{conn: conn} do
      r = report()
      {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{r.id}")
      render_hook(view, "handle", %{"status" => "bogus", "note" => ""})
      {:ok, list, _} = live(conn, ~p"/admin/player-reports")
      render_hook(list, "handle", %{"status" => "acted", "note" => ""})
      assert PlayerReports.get(r.id).status == "open"
    end
  end

  describe "with the chat log's permission" do
    @describetag permissions: ["reports.view", "chat.view_logs"]

    test "the log's own lines stand beside the report; whispers to others do not", %{conn: conn} do
      line = %{
        channel_type: 4,
        channel_name: "Say",
        sender_character_id: 22,
        text: "cheap <b>gold</b> here"
      }

      whisper =
        Map.merge(line, %{
          text: "a private word",
          recipient_character_id: 33,
          recipient_name: "Friend"
        })

      ChatModeration.insert_logs([line, whisper])
      r = report()
      forged = report(%{text: "a line nobody wrote"})

      {:ok, view, html} = live(conn, ~p"/admin/player-reports/#{r.id}")
      assert has_element?(view, "#chat-record li.font-bold", "cheap <b>gold</b> here")
      refute has_element?(view, "#line-not-logged")
      refute html =~ "a private word"

      {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{forged.id}")
      assert has_element?(view, "#line-not-logged")
    end
  end

  describe "with the mail log's permission" do
    @describetag permissions: ["reports.view", "mail.view_log"]

    test "the logged mail stands beside the report, and a mail to somebody else does not", %{
      conn: conn
    } do
      log = %{
        event: "sent",
        mail_id: 900,
        sender_type: 0,
        sender_id: 22,
        recipient_id: 11,
        message: "Real text"
      }

      {:ok, _} = Mail.log(log)
      {:ok, _} = Mail.log(%{log | mail_id: 901, recipient_id: 33, message: "Private text"})
      mine = report(%{source: "mail", mail_id: 900})
      other = report(%{source: "mail", mail_id: 901, text: "x"})

      {:ok, view, _} = live(conn, ~p"/admin/player-reports/#{mine.id}")
      assert has_element?(view, "#mail-record", "Real text")

      {:ok, view, html} = live(conn, ~p"/admin/player-reports/#{other.id}")
      assert has_element?(view, "#mail-record", "has no such mail")
      refute html =~ "Private text"
    end
  end
end
