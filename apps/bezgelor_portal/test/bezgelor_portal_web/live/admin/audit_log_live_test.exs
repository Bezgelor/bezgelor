defmodule BezgelorPortalWeb.Admin.AuditLogLiveTest do
  @moduledoc """
  The audit log is for `read` holders (`admin.view_audit_log`): GM chat commands show there with the
  command and the outcome; exporting needs `admin.export_audit_log`.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["admin.view_audit_log"]

  alias BezgelorDb.Authorization

  test "a GM command is listed for read holders, without the export buttons", %{
    conn: conn,
    admin: admin
  } do
    {:ok, _} =
      Authorization.log_gm_command(admin.id, %{
        verb: "teleport",
        character_id: 77,
        character: "Porter",
        command: "tp next",
        args: ["next"],
        permission: "characters.teleport",
        outcome: "ran"
      })

    {:ok, _view, html} = live(conn, ~p"/admin/audit-log?action=gm_command.*")
    assert html =~ "gm_command.teleport"
    refute html =~ "Export CSV"
  end

  describe "the result of a command" do
    setup %{admin: admin} do
      for {verb, outcome} <- [{"teleport", "ran"}, {"additem", "failed"}, {"level", "denied"}] do
        {:ok, _} =
          Authorization.log_gm_command(admin.id, %{
            verb: verb,
            character_id: 77,
            command: verb,
            outcome: outcome
          })
      end

      {:ok, _} = Authorization.log_action(admin, "user.ban", "account", admin.id)
      :ok
    end

    test "is Granted, Denied, or a dash for an entry without an outcome", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/audit-log")

      assert results(view) == %{
               "gm_command.teleport" => "Granted",
               "gm_command.additem" => "Granted",
               "gm_command.level" => "Denied",
               "user.ban" => "-"
             }
    end

    test "filters the list", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/audit-log")

      view |> element("form[phx-submit=filter]") |> render_submit(%{"result" => "denied"})
      assert_patch(view, ~p"/admin/audit-log?result=denied")
      assert results(view) == %{"gm_command.level" => "Denied"}
      assert has_element?(view, "select[name=result] option[value=denied][selected]")

      view |> element("form[phx-submit=filter]") |> render_submit(%{"result" => "granted"})

      assert results(view) == %{
               "gm_command.teleport" => "Granted",
               "gm_command.additem" => "Granted"
             }
    end

    test "stays filtered on the next page", %{conn: conn, admin: admin} do
      for n <- 1..51 do
        {:ok, _} =
          Authorization.log_gm_command(admin.id, %{
            verb: "verb#{n}",
            command: "x",
            outcome: "denied"
          })
      end

      {:ok, view, _html} = live(conn, ~p"/admin/audit-log?result=denied")
      view |> element("a", "Next") |> render_click()
      assert map_size(results(view)) == 2
      assert results(view) |> Map.values() |> Enum.uniq() == ["Denied"]
    end

    @tag permissions: ["admin.view_audit_log", "admin.export_audit_log"]
    test "filters the export", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/audit-log?result=denied")
      view |> element("button", "Export JSON") |> render_click()
      assert_push_event(view, "download", %{content: json})
      assert ["gm_command.level"] = json |> Jason.decode!() |> Enum.map(& &1["action"])
    end
  end

  # The Result cell of each listed entry, by action.
  defp results(view) do
    for row <-
          view
          |> render()
          |> LazyHTML.from_fragment()
          |> LazyHTML.query("tr[phx-click=toggle_expand]"),
        into: %{} do
      [_, _, _, action, result | _] =
        row |> LazyHTML.query("td") |> Enum.map(&String.trim(LazyHTML.text(&1)))

      {action, result}
    end
  end

  @tag permissions: ["admin.view_audit_log", "admin.export_audit_log"]
  test "export holders see the export buttons", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/admin/audit-log")
    assert html =~ "Export CSV"
  end

  @tag permissions: ["chat.mute"]
  test "the page needs admin.view_audit_log", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/admin", flash: %{"error" => message}}}} =
             live(conn, ~p"/admin/audit-log")

    assert message =~ "admin.view_audit_log"
  end
end
