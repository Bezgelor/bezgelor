defmodule BezgelorPortalWeb.Admin.ApiKeysLiveTest do
  @moduledoc "Admin, API Keys: making, replacing and revoking a key, shown once and never logged."
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: ["api_keys.manage"]

  import Ecto.Query

  alias BezgelorDb.{ApiKeys, Repo}
  alias BezgelorDb.Schema.AdminAuditLog

  setup do
    :ok = ApiKeys.refresh()
  end

  defp shown(view) do
    [key] = Regex.run(~r/bak_[A-Za-z0-9_-]{43}/, render(view))
    key
  end

  defp make(view, fields \\ %{}) do
    fields =
      Map.merge(
        %{name: "Run viewer", contact: "its author", per_minute: 30, permissions: ["runs.read"]},
        fields
      )

    view |> form("#new-key-form", key: fields) |> render_submit()
  end

  test "a key is shown once, works, and is in the audit log without the key", %{
    conn: conn,
    admin: admin
  } do
    {:ok, view, _} = live(conn, ~p"/admin/api-keys")
    make(view)
    key = shown(view)
    assert {:ok, %{permissions: ["runs.read"], per_minute: 30}} = ApiKeys.check(key)

    view |> element("#hide-key") |> render_click()
    refute render(view) =~ key
    {:ok, _view, html} = live(conn, ~p"/admin/api-keys")
    assert html =~ "Run viewer"
    refute html =~ "bak_"

    log = Repo.one!(from(l in AdminAuditLog, where: l.action == "api_keys.make"))
    assert log.admin_account_id == admin.id
    assert log.details["permissions"] == ["runs.read"]
    refute inspect(log) =~ key
  end

  test "a replaced key works next to the new one until it is revoked", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/api-keys")
    make(view)
    old = shown(view)
    [row] = ApiKeys.list()

    view |> element("#key-#{row.id} button", "Replace") |> render_click()
    new = shown(view)
    assert new != old
    assert {:ok, _} = ApiKeys.check(old)

    view |> element("#key-#{row.id} button", "Revoke") |> render_click()
    assert {:error, :unknown} = ApiKeys.check(old)
    assert {:ok, _} = ApiKeys.check(new)
    assert view |> element("#key-#{row.id}") |> render() =~ "Revoked"

    actions = Repo.all(from(l in AdminAuditLog, order_by: l.id, select: l.action))
    assert actions == ["api_keys.make", "api_keys.replace", "api_keys.revoke"]
  end

  test "the last day counts whole; one in the past and no permission are refused", %{conn: conn} do
    {:ok, view, _} = live(conn, ~p"/admin/api-keys")
    assert make(view, %{last_day: "2020-01-01"}) =~ "is in the past"
    assert ApiKeys.list() == []

    day = Date.add(Date.utc_today(), 7)
    make(view, %{last_day: Date.to_iso8601(day)})
    assert [%{expires_at: at}] = ApiKeys.list()
    assert at == DateTime.new!(Date.add(day, 1), ~T[00:00:00])

    assert render_hook(view, "make", %{
             "key" => %{"name" => "n", "contact" => "c", "per_minute" => "5"}
           }) =~
             "choose at least one"
  end

  @tag permissions: ["bots.manage"]
  test "not without the permission", %{conn: conn} do
    assert {:error, {:redirect, _}} = live(conn, ~p"/admin/api-keys")
  end
end
