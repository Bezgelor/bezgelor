defmodule BezgelorPortalWeb.Admin.RoleLossEndsPagesTest do
  @moduledoc """
  An account that loses a role, or whose role loses a permission, has its open website pages
  disconnected at once (`BezgelorPortal.SessionEnd`), as a ban does.

  Most admin pages check an action against the permissions they read when they opened (the Server
  page's kick and broadcast, for example), so a page left open kept the powers of a role that had
  been taken away until it was reloaded. A disconnected page comes back through the mount check,
  which reads the roles again.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data
  @moduletag permissions: [
               "server.view_logs",
               "server.kick_players",
               "users.view",
               "admin.assign_roles"
             ]

  alias BezgelorDb.Authorization
  alias BezgelorDb.Authorization.Sync
  alias BezgelorPortal.Auth
  alias BezgelorPortalWeb.Endpoint
  alias Phoenix.Socket.Broadcast

  # The topic a "disconnect" for the account's pages goes out on; the test listens on it.
  defp watch(account) do
    topic = Auth.live_socket_id(account.id)
    :ok = Endpoint.subscribe(topic)
    topic
  end

  defp role_of(account) do
    [role] = Authorization.get_account_roles(account)
    role
  end

  test "taking the role away disconnects the account's pages, and the page does not open again",
       %{conn: conn, admin: admin} do
    assert {:ok, _view, _html} = live(conn, ~p"/admin/server")
    mine = watch(admin)
    other = watch(admin_account(["server.view_logs"]))

    assert {:ok, 1} = Authorization.remove_role(admin, role_of(admin))

    assert_receive %Broadcast{topic: ^mine, event: "disconnect"}
    refute_received %Broadcast{topic: ^other}
    assert {:error, {:redirect, %{to: "/dashboard"}}} = live(conn, ~p"/admin/server")
  end

  test "a role unticked on the account's admin page disconnects that account, not the admin",
       %{conn: conn, admin: admin} do
    moderator = admin_account(["server.view_logs", "server.kick_players"])
    theirs = watch(moderator)
    mine = watch(admin)

    {:ok, view, _html} = live(conn, ~p"/admin/users/#{moderator.id}")
    render_click(view, "toggle_role", %{"role-id" => to_string(role_of(moderator).id)})

    assert Authorization.get_account_roles(moderator) == []
    assert_receive %Broadcast{topic: ^theirs, event: "disconnect"}
    refute_received %Broadcast{topic: ^mine}
  end

  test "removing a role the account does not hold disconnects nothing", %{admin: admin} do
    {:ok, role} =
      Authorization.create_role(%{name: "Unheld #{System.unique_integer([:positive])}"})

    mine = watch(admin)

    assert {:ok, 0} = Authorization.remove_role(admin, role)

    refute_received %Broadcast{topic: ^mine}
  end

  test "deleting a role disconnects the accounts it was assigned to", %{admin: admin} do
    mine = watch(admin)
    other = watch(admin_account(["server.view_logs"]))

    assert {:ok, _} = Authorization.delete_role(role_of(admin))

    assert Authorization.get_account_roles(admin) == []
    assert_receive %Broadcast{topic: ^mine, event: "disconnect"}
    refute_received %Broadcast{topic: ^other}
  end

  test "a role's permissions set again: a lost permission disconnects its accounts, the same set and a gained one do not",
       %{admin: admin} do
    role = role_of(admin)
    [first | rest] = ids = Enum.map(role.permissions, & &1.id)
    mine = watch(admin)

    assert {:ok, _} = Authorization.set_role_permissions(role, ids)
    refute_received %Broadcast{topic: ^mine}

    assert {:ok, _} = Authorization.set_role_permissions(role, rest)
    assert_receive %Broadcast{topic: ^mine, event: "disconnect"}

    assert {:ok, _} = Authorization.set_role_permissions(role, [first | rest])
    refute_received %Broadcast{topic: ^mine}
  end

  test "a role's rule narrowed and applied disconnects its accounts; widened, it does not", %{
    admin: admin
  } do
    Sync.permissions()
    name = "Helpers #{System.unique_integer([:positive])}"
    {:ok, role} = Authorization.create_role(%{name: name, rule: %{"tiers" => ["read"]}})
    Sync.apply_rules([role])
    {:ok, _} = Authorization.assign_role(admin, role)
    mine = watch(admin)

    {:ok, role} = Authorization.update_role(role, %{rule: %{"tiers" => ["read", "assist"]}})
    Sync.apply_rules([role])
    refute_received %Broadcast{topic: ^mine}

    {:ok, role} = Authorization.update_role(role, %{rule: %{"tiers" => ["read"]}})
    Sync.apply_rules([role])
    assert_receive %Broadcast{topic: ^mine, event: "disconnect"}
  end
end
