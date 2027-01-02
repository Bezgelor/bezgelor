defmodule BezgelorPortalWeb.Admin.StaffTargetTest do
  @moduledoc """
  What a staff member may do to another staff account: nothing when it holds staff permissions they
  lack (`BezgelorDb.Authorization.may_act_on?/2`), with the built-in roles as the server seeds them
  (`BezgelorDb.Authorization.Sync`). Everyone signs in through the sign-in and two-factor pages, and
  a ban goes through the page's own button and form, or is sent as the page's event where it shows none.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Ecto.Query
  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Authorization, Repo, TwoFactor}
  alias BezgelorDb.Schema.{Account, AdminAuditLog}
  alias BezgelorPortalWeb.Admin.UserDetailLive
  alias BezgelorPortalWeb.AdminEvents

  @password "a long password 1"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Authorization.Sync.run()
    :ok
  end

  # An account with the built-in role, two-factor authentication on: `{account, secret}`.
  defp staff(role_name) do
    name = role_name |> String.downcase() |> String.replace(" ", "-")

    {:ok, account} =
      Accounts.create_account(
        "#{name}#{System.unique_integer([:positive])}@test.local",
        @password
      )

    secret = Totp.new_secret()
    {:ok, account} = TwoFactor.enable(account, secret, [])
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name(role_name))
    {Repo.get!(Account, account.id), secret}
  end

  defp player do
    {:ok, account} =
      Accounts.create_account("player#{System.unique_integer([:positive])}@test.local", @password)

    account
  end

  # Each sign-in comes from an address of its own: the sign-in page counts tries per address.
  defp visitor do
    n = System.unique_integer([:positive])
    ip = "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
    build_conn() |> put_req_header("x-forwarded-for", ip)
  end

  # Password page, two-factor page, then the POST the two-factor page submits.
  defp sign_in({account, secret}) do
    {:ok, view, _} = live(visitor(), ~p"/login")

    {:error, {:live_redirect, %{to: verify}}} =
      render_submit(view, "login", %{
        "login" => %{"email" => account.email, "password" => @password}
      })

    {:ok, view, _} = live(visitor(), verify)

    html =
      render_submit(view, "verify", %{
        "totp" => %{"code" => Totp.code(secret, System.os_time(:second))}
      })

    [_, token] = Regex.run(~r/name="totp_token" value="([^"]+)"/, html)
    conn = post(visitor(), ~p"/auth/callback", %{"totp_token" => token})
    assert redirected_to(conn) == ~p"/dashboard"
    recycle(conn)
  end

  defp ban(conn, account) do
    {:ok, view, _html} = live(conn, ~p"/admin/users/#{account.id}")

    if has_element?(view, "button", "Ban/Suspend") do
      view |> element("button", "Ban/Suspend") |> render_click()

      view
      |> form("#ban-modal form[phx-submit=ban_account]", %{"reason" => "x", "permanent" => "on"})
      |> render_submit()
    else
      # The page shows no button: the event itself.
      render_submit(view, "ban_account", %{
        "reason" => "x",
        "permanent" => "on",
        "duration" => "7"
      })
    end
  end

  defp banned?(account), do: Accounts.get_active_suspension(account) != nil

  describe "an account that holds more" do
    test "a Super Admin is not a Moderator's to ban" do
      {owner, _} = boss = staff("Super Admin")
      owner_conn = sign_in(boss)
      assert {:ok, _, _} = live(owner_conn, ~p"/admin/roles")

      ban(sign_in(staff("Moderator")), owner)

      refute banned?(owner), "the Super Admin is banned"
      assert {:ok, _, _} = live(owner_conn, ~p"/admin/roles")
    end

    test "an Admin is not a Moderator's to ban" do
      {admin, _} = staff("Admin")
      ban(sign_in(staff("Moderator")), admin)
      refute banned?(admin), "the Admin is banned"
    end

    test "a Super Admin is not an Admin's to ban" do
      {owner, _} = staff("Super Admin")
      ban(sign_in(staff("Admin")), owner)
      refute banned?(owner), "the Super Admin is banned"
    end

    test "a Super Admin's account is not an Admin's to delete" do
      {owner, _} = staff("Super Admin")
      {:ok, view, _} = live(sign_in(staff("Admin")), ~p"/admin/users/#{owner.id}")
      render_click(view, "delete_account", %{})

      refute Accounts.deleted?(Repo.get!(Account, owner.id)),
             "the Super Admin's account is deleted"
    end

    test "a Super Admin's second factor is not an Admin's to reset" do
      {owner, _} = staff("Super Admin")
      {:ok, view, _} = live(sign_in(staff("Admin")), ~p"/admin/users/#{owner.id}")
      render_click(view, "reset_2fa", %{})

      assert Repo.get!(Account, owner.id).totp_enabled_at,
             "the Super Admin's second factor is gone"
    end

    test "of a Super Admin, an Admin and a Moderator, a Moderator bans the Moderator only" do
      names = ["Super Admin", "Admin", "Moderator"]
      colleagues = for name <- names, do: {name, elem(staff(name), 0)}
      conn = sign_in(staff("Moderator"))
      for {_, account} <- colleagues, do: ban(conn, account)

      assert for({name, account} <- colleagues, banned?(account), do: name) == ["Moderator"]
    end
  end

  describe "the page of an account that holds more" do
    test "says why there is nothing to press" do
      {owner, _} = staff("Super Admin")
      {:ok, view, html} = live(sign_in(staff("Admin")), ~p"/admin/users/#{owner.id}")

      assert has_element?(
               view,
               "#account-holds-more",
               "This account holds staff permissions you don't have"
             )

      # The account can still be looked at.
      assert html =~ owner.email

      actions =
        for {event, key} <- AdminEvents.all() |> Map.new() |> Map.fetch!(UserDetailLive),
            key != :open,
            do: event

      for event <- ["show_ban_modal", "show_role_modal" | actions],
          do: refute(has_element?(view, "[phx-click=#{event}]"))
    end

    test "refuses every action of the page" do
      {owner, _} = staff("Super Admin")
      {:ok, view, _} = live(sign_in(staff("Admin")), ~p"/admin/users/#{owner.id}")
      before = Repo.get!(Account, owner.id)
      events = AdminEvents.all() |> Map.new() |> Map.fetch!(UserDetailLive)

      # What the Admin role has no key for is refused for that; the rest for the account it is about.
      for {event, key} <- events, key != :open do
        html = render_hook(view, event, %{"reason" => "x", "duration" => "7", "role-id" => "1"})

        expected =
          if key == "admin.assign_roles",
            do: "the #{key} permission",
            else: "This account holds staff permissions"

        assert html =~ expected, event
      end

      assert Repo.get!(Account, owner.id) == before
      refute banned?(owner)
      assert Repo.all(from(l in AdminAuditLog, where: l.target_id == ^owner.id)) == []
    end

    test "leaves its currencies and account items alone" do
      {moderator, _} = staff("Moderator")
      {:ok, view, _} = live(sign_in(staff("Senior GM")), ~p"/admin/users/#{moderator.id}")
      assert has_element?(view, "#account-holds-more")
      refute has_element?(view, "#currency-table th", "Change")
      refute has_element?(view, "#account-layer form[phx-submit=currency]")
      refute has_element?(view, "#account-layer #entitlement-form")
      refute has_element?(view, "#account-layer #item-form")

      # The Change heading and both grant forms use the same permissions even
      # when there are no client currency definitions to populate the table.
      {:ok, view, _} = live(sign_in(staff("Senior GM")), ~p"/admin/users/#{player().id}")
      refute has_element?(view, "#account-holds-more")
      assert has_element?(view, "#currency-table th", "Change")
      assert has_element?(view, "#account-layer #entitlement-form")
      assert has_element?(view, "#account-layer #item-form")

      if BezgelorData.DataDir.available?() do
        assert has_element?(view, "#account-layer form[phx-submit=currency]")
      end
    end

    test "a role given while the page is open counts at the next press" do
      {colleague, _} = staff("Moderator")
      {:ok, view, _} = live(sign_in(staff("Moderator")), ~p"/admin/users/#{colleague.id}")
      assert has_element?(view, "button", "Ban/Suspend")

      {:ok, _} = Authorization.assign_role(colleague, Authorization.get_role_by_name("Admin"))
      html = render_hook(view, "ban_account", %{"reason" => "x", "duration" => "7"})

      assert html =~ "This account holds staff permissions"
      refute banned?(colleague)
    end
  end

  describe "what must stay as it is" do
    test "a Moderator bans a player" do
      player = player()
      ban(sign_in(staff("Moderator")), player)
      assert banned?(player)
    end

    test "staff ban who holds less, or the same" do
      for {actor, target} <- [
            {"Super Admin", "Moderator"},
            {"Super Admin", "Super Admin"},
            {"Admin", "Moderator"},
            {"Admin", "Senior GM"},
            {"Moderator", "Moderator"}
          ] do
        {account, _} = staff(target)
        ban(sign_in(staff(actor)), account)
        assert banned?(account), "a #{actor} could not ban a #{target}"
      end
    end

    test "a Super Admin gives and takes roles, and lifts another Super Admin's ban" do
      {other, _} = staff("Super Admin")
      {:ok, _} = Accounts.create_suspension(other, "x", nil)
      {:ok, view, _} = live(sign_in(staff("Super Admin")), ~p"/admin/users/#{other.id}")

      render_click(view, "unban", %{})
      refute banned?(other)

      role = Authorization.get_role_by_name("Super Admin")
      render_click(view, "toggle_role", %{"role-id" => to_string(role.id)})
      refute role.id in Enum.map(Authorization.get_account_roles(other), & &1.id)
    end

    test "the actions a role lacks are refused: a Moderator deletes nobody, a Game Master bans nobody" do
      player = player()
      {:ok, view, _} = live(sign_in(staff("Moderator")), ~p"/admin/users/#{player.id}")

      assert render_click(view, "delete_account", %{}) =~
               "You don&#39;t have the users.delete permission."

      refute Accounts.deleted?(Repo.get!(Account, player.id))

      ban(sign_in(staff("Game Master")), player)
      refute banned?(player)
    end
  end
end
