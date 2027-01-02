defmodule BezgelorPortalWeb.ClosedAccountTest do
  @moduledoc """
  A closed account (Account Settings, Close Account, or a staff member) cannot sign in on the website,
  and a browser session it already has stops working at the next page. The settings page and the privacy
  policy both say so.
  """

  use BezgelorPortalWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.Auth

  @password "A1bbbbbbbbbbbb"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    # Sign-in is limited per client, and other tests sign in from the same one.
    Hammer.delete_buckets("login:127.0.0.1")

    {:ok, account} =
      Accounts.create_account("closed-#{System.unique_integer([:positive])}@example.invalid", @password)

    %{account: account}
  end

  defp close(account) do
    {:ok, closed} = Accounts.soft_delete_account(account)
    closed
  end

  defp with_session(%Account{} = account) do
    Plug.Test.init_test_session(build_conn(), %{
      "current_account_id" => account.id,
      "session_epoch" => Auth.session_epoch(account)
    })
  end

  defp with_session(account_id) do
    Plug.Test.init_test_session(build_conn(), %{"current_account_id" => account_id})
  end

  test "the password no longer signs a closed account in", %{account: account} do
    assert {:ok, _} = Auth.authenticate(account.email, @password)
    close(account)
    assert {:error, :account_closed} = Auth.authenticate(account.email, @password)
  end

  test "a wrong password does not tell that the account is closed", %{account: account} do
    close(account)
    assert {:error, :invalid_credentials} = Auth.authenticate(account.email, "wrong-password")
  end

  test "the sign-in page says the account is closed", %{account: account} do
    close(account)
    {:ok, view, _html} = live(build_conn(), ~p"/login")

    html = render_submit(view, "login", %{"login" => %{"email" => account.email, "password" => @password}})

    assert html =~ "This account is closed."
  end

  test "the sign-in page refuses an account copied from live, which has no password", %{account: account} do
    account |> Ecto.Changeset.change(salt: "handoff:no-password", verifier: "handoff:no-password") |> BezgelorDb.Repo.update!()
    {:ok, view, _html} = live(build_conn(), ~p"/login")

    html = render_submit(view, "login", %{"login" => %{"email" => account.email, "password" => @password}})

    assert html =~ "Invalid email or password"
  end

  test "a session made before the account was closed no longer opens signed-in pages", %{account: account} do
    close(account)

    assert {:error, {:redirect, %{to: "/login"}}} = live(with_session(account.id), ~p"/dashboard")
    assert {:error, {:redirect, %{to: "/login"}}} = live(with_session(account.id), ~p"/settings")
  end

  test "that session does not download the account's activity", %{account: account} do
    close(account)
    conn = get(with_session(account.id), "/activity/export/json")
    assert redirected_to(conn) == "/login"
  end

  test "the sign-in page opens for it instead of looping to the dashboard", %{account: account} do
    close(account)
    {:ok, _view, html} = live(with_session(account.id), ~p"/login")
    assert html =~ "Sign In"
  end

  test "a sign-in started before the account was closed does not finish", %{account: account} do
    token = Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "login_token", {account.id, account.email})
    second = Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "totp_verified_login", account.id)
    close(account)

    for params <- [%{"login_token" => token}, %{"totp_token" => second}] do
      conn =
        build_conn()
        |> Plug.Test.init_test_session(%{})
        |> post(~p"/auth/callback", params)

      assert redirected_to(conn) == "/login"
      refute get_session(conn, :current_account_id)
    end
  end

  describe "closing it on the settings page" do
    defp settings_form(account, fields) do
      {:ok, view, _html} = live(with_session(account), ~p"/settings")
      render_click(view, "switch_tab", %{"tab" => "account"})
      render_click(view, "show_delete_modal", %{})
      form(view, "form[phx-submit=delete_account]", delete_account: fields)
    end

    defp closed?(account), do: Accounts.get_by_id(account.id).deleted_at != nil

    test "takes the address and the password", %{account: account} do
      form = settings_form(account, confirm_email: account.email, password: @password)

      assert {:error, {:redirect, %{to: "/logout"}}} = render_submit(form)
      assert closed?(account)
    end

    test "a wrong or empty password closes nothing", %{account: account} do
      for wrong <- ["not-the-password", ""] do
        form = settings_form(account, confirm_email: account.email, password: wrong)
        assert render_submit(form) =~ "Current password is incorrect."
      end

      refute closed?(account)
    end

    test "with two-factor authentication on, takes a code too", %{account: account} do
      secret = Totp.new_secret()
      {:ok, account} = TwoFactor.enable(account, secret, [])
      code = Totp.code(secret, System.os_time(:second))
      wrong = if code == "000000", do: "000001", else: "000000"
      fields = [confirm_email: account.email, password: @password]

      form = settings_form(account, fields ++ [code: wrong])
      assert render_submit(form) =~ "Invalid code."

      # As a page without the field sends it.
      {:ok, view, _html} = live(with_session(account), ~p"/settings")
      render_submit(view, "delete_account", %{"delete_account" => Map.new(fields, fn {k, v} -> {to_string(k), v} end)})
      refute closed?(account)

      # A right code does not stand in for the password.
      form = settings_form(account, confirm_email: account.email, password: "not-the-password", code: code)
      assert render_submit(form) =~ "Current password is incorrect."
      refute closed?(account)

      assert {:error, {:redirect, %{to: "/logout"}}} = render_submit(settings_form(account, fields ++ [code: code]))
      assert closed?(account)
    end

    test "a backup code will do", %{account: account} do
      {[code | _], hashes} = Totp.generate_backup_codes()
      {:ok, account} = TwoFactor.enable(account, Totp.new_secret(), hashes)

      form = settings_form(account, confirm_email: account.email, password: @password, code: code)
      assert {:error, {:redirect, %{to: "/logout"}}} = render_submit(form)
      assert closed?(account)
    end

    test "without it, asks for no code", %{account: account} do
      {:ok, view, _html} = live(with_session(account), ~p"/settings")
      render_click(view, "switch_tab", %{"tab" => "account"})
      html = render_click(view, "show_delete_modal", %{})

      assert html =~ "delete_account[password]"
      refute html =~ "delete_account[code]"
    end

    test "the address alone closes nothing", %{account: account} do
      {:ok, view, _html} = live(with_session(account.id), ~p"/settings")
      render_submit(view, "delete_account", %{"delete_account" => %{"confirm_email" => account.email}})

      refute closed?(account)
    end

    test "after five wrong passwords the right one has to wait", %{account: account} do
      form = settings_form(account, confirm_email: account.email, password: "not-the-password")
      for _ <- 1..5, do: assert(render_submit(form) =~ "Current password is incorrect.")

      form = settings_form(account, confirm_email: account.email, password: @password)
      assert render_submit(form) =~ "Too many wrong passwords."
      refute closed?(account)
    end
  end

  test "an account staff restored signs in again", %{account: account} do
    {:ok, _} = account |> close() |> Accounts.restore_account()
    assert {:ok, _} = Auth.authenticate(account.email, @password)
  end
end
