defmodule BezgelorPortalWeb.TwoFactorLiveTest do
  @moduledoc """
  Two-factor authentication pages (issue #21): enrolment, web-login
  verification with the shared attempt limit, the player's game-login section
  (trusted IPs, new backup codes) and the admin's status view and audited
  reset.
  """
  use BezgelorPortalWeb.AdminLiveCase, async: false
  @moduletag :no_client_data

  @moduletag permissions: ["users.view", "users.reset_2fa"]

  import Ecto.Query

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.{Account, AdminAuditLog}

  defp player(opts \\ []) do
    {:ok, account} =
      Accounts.create_account("p#{System.unique_integer([:positive])}@test.local", "password")

    if Keyword.get(opts, :two_factor, false) do
      secret = Totp.new_secret()
      {codes, hashes} = Totp.generate_backup_codes()
      {:ok, account} = TwoFactor.enable(account, secret, hashes)
      {Repo.get!(Account, account.id), secret, codes}
    else
      {account, nil, nil}
    end
  end

  defp login_as(account),
    do:
      Phoenix.ConnTest.build_conn()
      |> init_test_session(%{
        current_account_id: account.id,
        session_epoch: BezgelorPortal.Auth.session_epoch(account)
      })

  # The backup codes a page shows, each the whole text of its element. The page around them has random text too: a
  # form's CSRF token looks like a code one time in about 770.
  defp shown_codes(html) do
    for [_, code] <- Regex.scan(~r/>\s*([A-Z2-9]{5}-[A-Z2-9]{5})\s*</, html), do: code
  end

  describe "enrolment" do
    test "scan, enter a code, see backup codes; the account has 2FA" do
      {account, _, _} = player()
      {:ok, view, _} = live(login_as(account), ~p"/settings/totp/setup")

      html = render_click(view, "toggle_secret", %{})
      [_, b32] = Regex.run(~r/select-all">([A-Z2-7]+)</, html)
      secret = Base.decode32!(b32, padding: false)

      render_submit(view, "verify_code", %{
        "verify" => %{
          "password" => "password",
          "code" => Totp.code(secret, System.os_time(:second))
        }
      })

      # The page signs this browser in again (turning it on ends the sessions) and comes back.
      conn = follow_trigger_action(form(view, "#enabled-callback"), login_as(account))
      assert redirected_to(conn) == ~p"/settings/totp/setup"
      {:ok, _view, html} = live(recycle(conn), ~p"/settings/totp/setup")

      # Each code is the whole text of its element (a form's CSRF token can look like one).
      assert html =~ "Save Your Backup Codes"
      assert length(shown_codes(html)) == Totp.backup_code_count()

      account = Repo.get!(Account, account.id)
      assert TwoFactor.enabled?(account)
      # The enrolment code can't be replayed
      assert account.totp_last_step
    end

    test "a wrong code doesn't enable it" do
      {account, _, _} = player()
      {:ok, view, _} = live(login_as(account), ~p"/settings/totp/setup")

      verify = %{"password" => "password", "code" => "000000"}
      assert render_submit(view, "verify_code", %{"verify" => verify}) =~ "Invalid code"

      refute TwoFactor.enabled?(Repo.get!(Account, account.id))
    end
  end

  # A session alone, a browser left signed in for one, does not put an authenticator on the account.
  describe "enrolment asks for the account's password" do
    defp setup_page(account) do
      {:ok, view, _} = live(login_as(account), ~p"/settings/totp/setup")
      html = render_click(view, "toggle_secret", %{})
      [_, b32] = Regex.run(~r/select-all">([A-Z2-7]+)</, html)
      {view, Base.decode32!(b32, padding: false)}
    end

    defp verify({view, secret}, password) do
      code = Totp.code(secret, System.os_time(:second))
      render_submit(view, "verify_code", %{"verify" => %{"password" => password, "code" => code}})
    end

    test "a right code with a wrong password, or none, doesn't enable it; the right password then does" do
      {account, _, _} = player()
      {view, _} = page = setup_page(account)
      assert has_element?(view, ~s(input[type="password"][name="verify[password]"]))

      for wrong <- ["not the password", ""] do
        assert verify(page, wrong) =~ "Invalid password."
        refute TwoFactor.enabled?(Repo.get!(Account, account.id))
        assert Repo.get!(Account, account.id).web_sessions_revoked_at == nil
      end

      verify(page, "password")
      assert TwoFactor.enabled?(Repo.get!(Account, account.id))
    end

    test "after too many wrong passwords the right one waits too" do
      {account, _, _} = player()
      page = setup_page(account)

      assert Enum.any?(1..30, fn _ -> verify(page, "wrong") =~ "Too many wrong passwords" end)
      assert verify(page, "password") =~ "Too many wrong passwords"
      refute TwoFactor.enabled?(Repo.get!(Account, account.id))
    end
  end

  describe "web login verification" do
    test "five wrong codes lock it; the right code is then refused" do
      {account, secret, _} = player(two_factor: true)

      token = BezgelorPortal.Auth.totp_pending_token(account)

      {:ok, view, _} = live(Phoenix.ConnTest.build_conn(), ~p"/auth/totp-verify?pending=#{token}")

      for _ <- 1..(TwoFactor.max_failures() - 1) do
        assert render_submit(view, "verify", %{"totp" => %{"code" => "000000"}}) =~ "Invalid code"
      end

      assert render_submit(view, "verify", %{"totp" => %{"code" => "000000"}}) =~
               "Too many wrong codes"

      assert render_submit(view, "verify", %{
               "totp" => %{"code" => Totp.code(secret, System.os_time(:second))}
             }) =~
               "Too many wrong codes"
    end

    test "a backup code logs in once" do
      {account, _secret, [code | _]} = player(two_factor: true)

      token = BezgelorPortal.Auth.totp_pending_token(account)

      {:ok, view, _} = live(Phoenix.ConnTest.build_conn(), ~p"/auth/totp-verify?pending=#{token}")

      # The sign-in finishes with a POST of the token, never a URL.
      refute render_submit(view, "verify", %{"totp" => %{"code" => code}}) =~ "/auth/callback?"
      assert has_element?(view, "#totp-callback[phx-trigger-action]")

      assert TwoFactor.remaining_backup_codes(Repo.get!(Account, account.id)) ==
               Totp.backup_code_count() - 1

      conn = follow_trigger_action(form(view, "#totp-callback"), Phoenix.ConnTest.build_conn())
      assert redirected_to(conn) == ~p"/dashboard"
      assert get_session(conn, :current_account_id) == account.id
    end
  end

  describe "turning it off" do
    test "takes a backup code, and the field has room for one" do
      {account, _secret, [code | _]} = player(two_factor: true)
      {:ok, view, _html} = live(login_as(account), ~p"/settings/totp/disable")

      field = view |> element("input[name='disable[code]']") |> render()
      [_, room] = Regex.run(~r/maxlength="(\d+)"/, field)
      assert String.to_integer(room) >= String.length(code)
      refute field =~ "pattern="

      form = form(view, "form[phx-submit=disable]", disable: %{password: "password", code: code})
      assert {:error, {:live_redirect, %{to: "/settings"}}} = render_submit(form)
      refute TwoFactor.enabled?(Repo.get!(Account, account.id))
    end
  end

  describe "player settings: game login" do
    test "shows and forgets trusted IPs" do
      {account, _, _} = player(two_factor: true)
      {:ok, _} = TwoFactor.trust_ip(account.id, "198.51.100.7")
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      html = render_click(view, "switch_tab", %{"tab" => "security"})
      assert html =~ "Game login"
      assert html =~ "198.51.100.7"

      [t] = TwoFactor.list_trusted_ips(account.id)
      refute render_click(view, "forget_trusted_ip", %{"id" => to_string(t.id)}) =~ "198.51.100.7"
      assert TwoFactor.list_trusted_ips(account.id) == []
    end

    test "new backup codes need an authenticator code" do
      {account, secret, _} = player(two_factor: true)
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      render_click(view, "switch_tab", %{"tab" => "security"})

      assert render_submit(view, "regenerate_backup_codes", %{
               "backup_codes" => %{"code" => "000000"}
             }) =~
               "Invalid code"

      html =
        render_submit(view, "regenerate_backup_codes", %{
          "backup_codes" => %{"code" => Totp.code(secret, System.os_time(:second))}
        })

      assert html =~ "won&#39;t be shown again"
      assert length(shown_codes(html)) == Totp.backup_code_count()
    end

    test "no game-login section without 2FA" do
      {account, _, _} = player()
      {:ok, view, _} = live(login_as(account), ~p"/settings")
      refute render_click(view, "switch_tab", %{"tab" => "security"}) =~ "Trusted IPs"
    end
  end

  describe "admin user page" do
    test "shows 2FA details and resets it with an audit entry", %{conn: conn, admin: admin} do
      {user, _, _} = player(two_factor: true)
      {:ok, _} = TwoFactor.trust_ip(user.id, "203.0.113.9")
      {:ok, view, html} = live(conn, ~p"/admin/users/#{user.id}")

      assert html =~ "Backup codes left: #{Totp.backup_code_count()}"
      assert html =~ "203.0.113.9"
      assert has_element?(view, "#reset-2fa")

      html = render_click(view, "reset_2fa", %{})
      assert html =~ "Two-factor authentication reset"
      refute has_element?(view, "#reset-2fa")
      refute TwoFactor.enabled?(Repo.get!(Account, user.id))
      assert TwoFactor.list_trusted_ips(user.id) == []

      assert [log] =
               Repo.all(
                 from(l in AdminAuditLog,
                   where:
                     l.action == "user.reset_2fa" and l.target_id == ^user.id and
                       l.admin_account_id == ^admin.id
                 )
               )

      assert log.details["trusted_ips_forgotten"] == 1
    end

    @tag permissions: ["users.view"]
    test "no reset without users.reset_2fa", %{conn: conn} do
      {user, _, _} = player(two_factor: true)
      {:ok, view, _} = live(conn, ~p"/admin/users/#{user.id}")
      refute has_element?(view, "#reset-2fa")
      assert render_click(view, "reset_2fa", %{}) =~ "permission"
      assert TwoFactor.enabled?(Repo.get!(Account, user.id))
    end
  end
end
