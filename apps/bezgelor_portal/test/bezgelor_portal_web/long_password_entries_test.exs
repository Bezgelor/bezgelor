defmodule BezgelorPortalWeb.LongPasswordEntriesTest do
  @moduledoc """
  The game client takes 16 characters of a password at most. The sign-up, reset and settings fields used to cut a
  longer pasted password to 16 without a word: the reset page saved the cut one, and on the other two the cut
  field did not match the one that repeats it. The pages
  that set a password now keep the whole entry and refuse it with the message; the pages that check one try the
  whole entry first and then its first 16 characters, as one attempt.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.{Password, Totp}
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.{Auth, Notifier}

  @too_long "must be at most 16 characters (the game client takes no more)"
  @sixteen "Aa1bcdefghijklmn"
  @long @sixteen <> "opqrst"
  @wrong_long "Xa1bcdefghijklmn" <> "opqrst"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  # A visitor address of its own, through the local proxy (BezgelorPortalWeb.ClientIp).
  defp unique_ip do
    n = System.unique_integer([:positive])
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp visitor(ip \\ unique_ip()), do: build_conn() |> put_req_header("x-forwarded-for", ip)

  defp reload(account), do: Repo.get!(Account, account.id)

  defp account_with(password) do
    {:ok, account} = Accounts.create_account(email("long"), password)
    reload(account)
  end

  # The settings page as the signed-in account, with a client address of its own.
  defp settings_page(account, ip \\ unique_ip()) do
    conn =
      visitor(ip)
      |> init_test_session(%{current_account_id: account.id})

    {:ok, view, _html} = live(conn, ~p"/settings")
    render_click(view, "switch_tab", %{"tab" => "security"})
    view
  end

  defp password_form(view, current, new_password, confirmation \\ nil) do
    render_submit(view, "change_password", %{
      "password_change" => %{
        "current_password" => current,
        "new_password" => new_password,
        "new_password_confirmation" => confirmation || new_password
      }
    })
  end

  defp login(email, password, ip \\ unique_ip()) do
    {:ok, view, _html} = live(visitor(ip), ~p"/login")
    html = render_submit(view, "login", %{"login" => %{"email" => email, "password" => password}})
    {view, html}
  end

  defp signs_in?(view), do: has_element?(view, ~s(#login-callback input[name="login_token"]))

  # The game's own check, called as the client does: at most 16 characters.
  defp game_signs_in?(account, typed) do
    account = reload(account)
    Password.verify_password(account.email, Accounts.client_password(typed), account.salt, account.verifier)
  end

  describe "pages that set a password keep the whole entry" do
    test "the register form has no maxlength on its password fields and refuses 17 characters" do
      {:ok, view, html} = live(visitor(), ~p"/register")
      assert html =~ ~s(name="registration[password]")
      refute html =~ ~r/name="registration\[password\]"[^>]*maxlength=/
      refute html =~ ~r/name="registration\[password_confirmation\]"[^>]*maxlength=/

      address = email("reg")

      html =
        render_submit(view, "register", %{
          "registration" => %{
            "email" => address,
            "password" => @sixteen <> "a",
            "password_confirmation" => @sixteen <> "a",
            "terms_accepted" => "true"
          }
        })

      assert html =~ @too_long
      assert Accounts.get_by_email(address) == nil
    end

    test "the reset page has no maxlength on its password fields and refuses 17 characters" do
      account = account_with(@sixteen)
      token = Notifier.password_reset_token(account)

      html = visitor() |> get("/reset-password") |> html_response(200)
      assert html =~ ~s(name="reset[password]")
      refute html =~ ~r/name="reset\[password\]"[^>]*maxlength=/
      refute html =~ ~r/name="reset\[password_confirmation\]"[^>]*maxlength=/

      conn =
        post(visitor(), "/reset-password", %{
          "token" => token,
          "reset" => %{"password" => @sixteen <> "a", "password_confirmation" => @sixteen <> "a"}
        })

      assert html_response(conn, 200) =~ "The password " <> @too_long <> "."
      assert reload(account).verifier == account.verifier
    end

    test "the settings page has no maxlength and refuses a new password of 17 characters" do
      account = account_with(@sixteen)
      view = settings_page(account)
      html = render(view)
      refute html =~ ~r/name="password_change\[new_password\]"[^>]*maxlength=/

      html = password_form(view, @sixteen, @sixteen <> "a", @sixteen <> "a")
      assert html =~ "New password " <> @too_long
      assert reload(account).verifier == account.verifier
    end
  end

  describe "ten emoji, which are 20 characters to the client's box" do
    @emoji String.duplicate("\u{1F600}", 10)

    test "the register form refuses them" do
      {:ok, view, _html} = live(visitor(), ~p"/register")
      address = email("emoji")

      html =
        render_submit(view, "register", %{
          "registration" => %{
            "email" => address,
            "password" => @emoji,
            "password_confirmation" => @emoji,
            "terms_accepted" => "true"
          }
        })

      assert html =~ @too_long
      assert Accounts.get_by_email(address) == nil
    end

    test "the reset page refuses them" do
      account = account_with(@sixteen)

      conn =
        post(visitor(), "/reset-password", %{
          "token" => Notifier.password_reset_token(account),
          "reset" => %{"password" => @emoji, "password_confirmation" => @emoji}
        })

      assert html_response(conn, 200) =~ "The password " <> @too_long <> "."
      assert reload(account).verifier == account.verifier
    end

    test "the settings page refuses them" do
      account = account_with(@sixteen)
      html = password_form(settings_page(account), @sixteen, @emoji)
      assert html =~ "New password " <> @too_long
      assert reload(account).verifier == account.verifier
    end
  end

  describe "signing in with a long entry" do
    test "an account set with 16 signs in with those 16 plus more, and not with a wrong long one" do
      account = account_with(@sixteen)

      {view, _html} = login(account.email, @long)
      assert signs_in?(view)

      {view, html} = login(account.email, @wrong_long)
      refute signs_in?(view)
      assert html =~ "Invalid email or password."
    end

    test "one wrong long entry counts one attempt" do
      account = account_with(@sixteen)
      ip = unique_ip()

      for _ <- 1..5 do
        {view, html} = login(account.email, @wrong_long, ip)
        assert html =~ "Invalid email or password."
        refute signs_in?(view)
      end

      # The sixth is refused before the password is checked.
      {view, html} = login(account.email, @long, ip)
      assert html =~ "Too many sign-in attempts"
      refute signs_in?(view)
    end
  end

  describe "settings with a long entry" do
    test "the current password accepts the 16 plus more and refuses a wrong long one" do
      account = account_with(@sixteen)
      view = settings_page(account)

      html = password_form(view, @wrong_long, "newpassword12")
      assert html =~ "Current password is incorrect."
      assert game_signs_in?(reload(account), @sixteen)

      html = password_form(view, @long, "newpassword12")
      assert html =~ "Password updated successfully."
      assert game_signs_in?(reload(account), "newpassword12")
    end

    test "turning 2-Step Verification off accepts the 16 plus more" do
      account = account_with(@sixteen)
      secret = Totp.new_secret()
      {_codes, hashes} = Totp.generate_backup_codes()
      {:ok, account} = TwoFactor.enable(account, secret, hashes)
      account = reload(account)

      conn =
        visitor()
        |> init_test_session(%{
          current_account_id: account.id,
          session_epoch: Auth.session_epoch(account)
        })

      {:ok, view, _html} = live(conn, ~p"/settings/totp/disable")

      result =
        render_submit(view, "disable", %{
          "disable" => %{
            "password" => @long,
            "code" => Totp.code(secret, System.os_time(:second))
          }
        })

      assert {:error, {:live_redirect, %{to: "/settings"}}} = result
      refute TwoFactor.enabled?(reload(account))
    end

    test "the email change with a long entry remakes the credentials from the 16 that matched" do
      account = account_with(@sixteen)
      new_address = email("changed")
      token = Notifier.email_change_token(account, new_address)

      conn =
        post(visitor(), "/verify-email-change/#{token}", %{"confirm" => %{"password" => @long}})

      assert redirected_to(conn) == "/login"
      changed = reload(account)
      assert changed.email == new_address
      assert game_signs_in?(changed, @long)
      assert {:ok, _} = Auth.authenticate(new_address, @sixteen)
      assert {:error, :invalid_credentials} = Auth.authenticate(new_address, @wrong_long)
    end

    test "a wrong long current password on settings counts one attempt" do
      account = account_with(@sixteen)
      ip = unique_ip()
      view = settings_page(account, ip)

      for _ <- 1..5 do
        html = password_form(view, @wrong_long, "newpassword12")
        assert html =~ "Current password is incorrect."
      end

      html = password_form(view, @long, "newpassword12")
      assert html =~ "Too many wrong passwords"
      assert reload(account).verifier == account.verifier
    end
  end
end
