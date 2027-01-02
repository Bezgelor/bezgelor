defmodule BezgelorPortalWeb.AdminLiveCase do
  @moduledoc """
  LiveView tests for admin pages: a database sandbox shared with the LiveView
  process, and a logged-in admin (role with the given permissions, TOTP
  enabled, as `Live.Hooks.:require_admin` demands).

  Tests using it are tagged `:database`.
  """
  use ExUnit.CaseTemplate

  import Ecto.Query

  alias BezgelorDb.{Accounts, Authorization, Repo}
  alias BezgelorDb.Schema.{Account, Permission}

  using do
    quote do
      @endpoint BezgelorPortalWeb.Endpoint
      @moduletag :database

      use BezgelorPortalWeb, :verified_routes

      import Plug.Conn
      import Phoenix.ConnTest
      import Phoenix.LiveViewTest
      import BezgelorPortalWeb.AdminLiveCase
    end
  end

  setup tags do
    :ok = BezgelorDb.DataCase.checkout_sandbox(tags)

    permissions = Map.get(tags, :permissions, ["server.view_logs"])
    admin = admin_account(permissions)

    conn =
      Phoenix.ConnTest.build_conn()
      |> Phoenix.ConnTest.init_test_session(%{current_account_id: admin.id})

    {:ok, conn: conn, admin: admin}
  end

  @doc "An account holding a role with `permission_keys`, TOTP enabled."
  def admin_account(permission_keys) do
    email = "admin#{System.unique_integer([:positive])}@test.local"
    {:ok, account} = Accounts.create_account(email, "password")

    # A real (random) TOTP secret: BezgelorDb.TwoFactor.enabled?/1 needs one. Turning 2FA on ends the
    # sessions from before it (web_sessions_revoked_at); cleared here, as tests make a session of the
    # account id alone.
    {:ok, account} = BezgelorDb.TwoFactor.enable(account, BezgelorCrypto.Totp.new_secret(), [])
    Repo.update!(Ecto.Changeset.change(account, web_sessions_revoked_at: nil))

    {:ok, role} =
      Authorization.create_role(%{name: "Test admin #{System.unique_integer([:positive])}"})

    ids = Enum.map(permission_keys, &permission_id/1)
    {:ok, role} = Authorization.set_role_permissions(role, ids)
    {:ok, _} = Authorization.assign_role(account, role)

    Repo.get!(Account, account.id)
  end

  defp permission_id(key) do
    case Repo.one(from p in Permission, where: p.key == ^key, select: p.id) do
      nil ->
        [category | _] = String.split(key, ".")
        Repo.insert!(%Permission{key: key, category: category, description: key}).id

      id ->
        id
    end
  end
end
