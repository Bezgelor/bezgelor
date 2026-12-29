defmodule BezgelorPortalWeb.Admin.RolesLiveTest do
  @moduledoc """
  The Role Management page checks `roles.create`, `roles.edit` and `roles.delete`; the seeds must
  define them and give them to Super Admin, or nobody can create, edit or delete a role.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  import ExUnit.CaptureIO

  alias BezgelorDb.Authorization

  @keys ["roles.create", "roles.edit", "roles.delete"]

  defp seed do
    dir = Application.app_dir(:bezgelor_db, "priv/repo/seeds")

    capture_io(fn ->
      for file <- ["permissions.exs", "roles.exs"], do: Code.eval_file(Path.join(dir, file))
    end)
  end

  test "the seeds define the role permissions and give them to Super Admin only" do
    seed()

    roles = Map.new(Authorization.list_roles(), &{&1.name, Authorization.get_role_permissions(&1)})

    for key <- @keys do
      assert key in Enum.map(roles["Super Admin"], & &1.key)
      refute key in Enum.map(roles["Admin"], & &1.key)
    end
  end

  test "an admin with the role permissions sees the create button and the roles" do
    seed()
    account = admin_account(@keys ++ ["admin.manage_roles"])
    {:ok, role} = Authorization.create_role(%{name: "Custom #{System.unique_integer([:positive])}"})

    conn =
      Phoenix.ConnTest.build_conn()
      |> Phoenix.ConnTest.init_test_session(%{current_account_id: account.id})

    {:ok, view, _html} = live(conn, ~p"/admin/roles")
    assert render(view) =~ "Create Role"
    assert render(view) =~ role.name
  end

  describe "rules" do
    setup do
      seed()
      account = admin_account(@keys ++ ["admin.manage_roles"])

      conn =
        Phoenix.ConnTest.build_conn()
        |> Phoenix.ConnTest.init_test_session(%{current_account_id: account.id})

      {:ok, conn: conn}
    end

    # Sorted: the database gives a role's permissions in no fixed order.
    defp keys(role_id) do
      {:ok, role} = Authorization.get_role(role_id)
      role.permissions |> Enum.map(& &1.key) |> Enum.sort()
    end

    test "the list shows each role's rule", %{conn: conn} do
      {:ok, _view, html} = live(conn, ~p"/admin/roles")
      assert html =~ "Game Master"
      assert html =~ "Senior GM"
      assert html =~ "tiers read; domains social"
    end

    test "a new role starts with an empty rule; ticking a tier and saving gives it that tier", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/admin/roles")
      view |> element("button", "Create Role") |> render_click()
      view |> form("#create-role-form", %{"name" => "Helpers", "description" => "Help"}) |> render_submit()

      role = Authorization.get_role_by_name("Helpers")
      assert role.rule == %{}
      assert keys(role.id) == []

      {:ok, view, _html} = live(conn, ~p"/admin/roles/#{role.id}/edit")
      view |> element("#tier-assist") |> render_click()
      assert render(view) =~ "tiers assist"
      view |> element("#save-role") |> render_click()

      assert Authorization.get_role_by_name("Helpers").rule == %{"tiers" => ["assist"]}
      assert "characters.teleport" in keys(role.id)
      refute "characters.view" in keys(role.id)
      assert [%{action: "role.update"} | _] = Authorization.list_audit_log(action: "role.update")
    end

    test "ticking a permission the rule does not give includes it; unticking one it gives excludes it", %{conn: conn} do
      {:ok, role} = Authorization.create_role(%{name: "Readers", rule: %{"tiers" => ["read"]}})

      {:ok, view, _html} = live(conn, ~p"/admin/roles/#{role.id}/edit")
      view |> element("#perm-characters\\.teleport") |> render_click()
      view |> element("#perm-users\\.view") |> render_click()
      view |> element("#save-role") |> render_click()

      assert Authorization.get_role_by_name("Readers").rule == %{
               "tiers" => ["read"],
               "include" => ["characters.teleport"],
               "exclude" => ["users.view"]
             }

      assert "characters.teleport" in keys(role.id)
      refute "users.view" in keys(role.id)
      assert "characters.view" in keys(role.id)
    end

    test "a built-in role's rule is shown, not edited", %{conn: conn} do
      role = Authorization.get_role_by_name("Moderator")
      before = keys(role.id)

      {:ok, view, html} = live(conn, ~p"/admin/roles/#{role.id}/edit")
      assert html =~ "Built-in roles keep the rule the server gives them"
      assert view |> element("#tier-assist[disabled]") |> has_element?()

      render_click(view, "toggle_tier", %{"tier" => "assist"})
      refute render(view) =~ "tiers assist, read"
      assert Authorization.get_role_by_name("Moderator").rule == %{"tiers" => ["read"], "domains" => ["social"]}
      assert keys(role.id) == before
    end
  end
end
