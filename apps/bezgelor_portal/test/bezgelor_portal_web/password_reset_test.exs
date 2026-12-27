defmodule BezgelorPortalWeb.PasswordResetTest do
  @moduledoc """
  "Forgot your password?": the request page and the page the mailed link opens.

  The link carries its code after `#`, which a browser never sends: not in the request address,
  the server and proxy logs or a referrer. The page posts it in the body of a CSRF protected form.
  The code works for an hour and once, and not after the password changes by any other means.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import ExUnit.CaptureLog
  import Phoenix.LiveViewTest

  alias BezgelorCrypto.{Password, Totp}
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.{Auth, Notifier}
  alias Swoosh.Adapters.Local.Storage.Memory, as: Mailbox

  @old "oldpassword1"
  @new "newpassword2"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    Mailbox.delete_all()
    # Sign-in is limited per client, and other tests sign in from the same one.
    Hammer.delete_buckets("login:127.0.0.1")
    :ok
  end

  # ---- helpers -----------------------------------------------------------------

  defp email(prefix), do: "#{prefix}#{System.unique_integer([:positive])}@example.invalid"

  defp verified do
    {:ok, account} = Accounts.create_account(email("player"), @old)
    reload(account)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  defp signs_in?(account, password) do
    account = reload(account)
    Password.verify_password(account.email, password, account.salt, account.verifier)
  end

  # A visitor behind the proxy: loopback peer, the address in X-Forwarded-For.
  defp visitor(ip \\ unique_ip()), do: build_conn() |> put_req_header("x-forwarded-for", ip)

  defp unique_ip do
    n = System.unique_integer([:positive])
    "10.#{rem(div(n, 65_536), 256)}.#{rem(div(n, 256), 256)}.#{rem(n, 256)}"
  end

  defp request_reset(conn, address),
    do: post(conn, "/forgot-password", %{"reset" => %{"email" => address}})

  defp mails_to(address), do: Enum.filter(Mailbox.all(), &(&1.to == [{"", address}]))

  # The mail goes out from its own process: wait for it.
  defp wait_for_mail(address, tries \\ 100) do
    case mails_to(address) do
      [] when tries > 0 ->
        Process.sleep(20)
        wait_for_mail(address, tries - 1)

      mails ->
        mails
    end
  end

  # Nothing arrives: give the sending process time to do what it should not.
  defp no_mail(address) do
    Process.sleep(200)
    assert mails_to(address) == []
  end

  defp link_token(mail) do
    [_, token] = Regex.run(~r{/reset-password#([A-Za-z0-9_.\-]+)}, mail.text_body)
    token
  end

  defp token_for(account) do
    {:ok, _} = Notifier.deliver_password_reset_email(reload(account))
    [mail | _] = wait_for_mail(account.email)
    Mailbox.delete_all()
    link_token(mail)
  end

  defp submit(token, password \\ @new, confirmation \\ nil, conn \\ nil) do
    post(conn || visitor(), "/reset-password", %{
      "token" => token,
      "reset" => %{"password" => password, "password_confirmation" => confirmation || password}
    })
  end

  defp assert_dead(conn) do
    html = html_response(conn, 200)
    assert html =~ "This link does not work"
    assert html =~ ~s(href="/forgot-password")
    refute html =~ ~s(name="reset[password]")
  end

  defp signed_in(account) do
    token = Auth.login_token(reload(account))
    conn = post(build_conn(), "/auth/callback", %{"login_token" => token})
    assert get_session(conn, :current_account_id) == account.id
    conn
  end

  # ---- the request page ----------------------------------------------------------

  describe "asking for a link" do
    test "the sign-in page links to it", %{conn: conn} do
      html = conn |> get("/login") |> html_response(200)
      assert html =~ "Forgot your password?"
      assert html =~ ~s(href="/forgot-password")
      refute html =~ "There is no reset yet"
    end

    test "the page has a form with a CSRF token", %{conn: conn} do
      html = conn |> get("/forgot-password") |> html_response(200)
      assert html =~ ~s(action="/forgot-password")
      assert html =~ ~s(name="_csrf_token")
      assert html =~ ~s(name="reset[email]")
    end

    test "a registered address gets a mail with a link that carries the code after #" do
      account = verified()

      assert visitor()
             |> request_reset("  " <> String.upcase(account.email) <> " ")
             |> html_response(200)

      assert [mail] = wait_for_mail(account.email)
      assert mail.text_body =~ "/reset-password#"
      refute mail.text_body =~ "/reset-password/"
      assert mail.html_body =~ "/reset-password#" <> link_token(mail)
      assert mail.text_body =~ "1 hour"
      assert mail.text_body =~ "once"
    end

    test "the answer is the same with and without an account" do
      account = verified()
      known = visitor() |> request_reset(account.email)
      unknown_address = email("nobody")
      unknown = visitor() |> request_reset(unknown_address)

      strip =
        &String.replace(&1, ~r/(csrf-token" content=|name="_csrf_token"[^>]*value=)"[^"]*"/, "")

      assert known.status == unknown.status
      assert strip.(html_response(known, 200)) == strip.(html_response(unknown, 200))
      assert html_response(known, 200) =~ "If this address belongs to an account"
      no_mail(unknown_address)
      wait_for_mail(account.email)
    end

    test "the request itself reads nothing from the database, so its time says nothing" do
      account = verified()
      test = self()

      :telemetry.attach(
        "reset-query-test",
        [:bezgelor_db, :repo, :query],
        fn _, _, _, _ -> if self() == test, do: send(test, :query_in_request) end,
        nil
      )

      on_exit(fn -> :telemetry.detach("reset-query-test") end)

      for address <- [account.email, email("nobody")] do
        visitor() |> request_reset(address) |> html_response(200)
        refute_received :query_in_request
      end

      wait_for_mail(account.email)
    end

    test "accounts that cannot sign in get no mail, and the answer does not change" do
      {:ok, unverified} = Accounts.register_account(email("unverified"), @old)
      banned = verified()
      {:ok, _} = Accounts.create_suspension(banned, "test", nil)
      suspended = verified()
      {:ok, _} = Accounts.create_suspension(suspended, "test", 3)
      closed = verified()
      {:ok, _} = Accounts.soft_delete_account(closed)

      for account <- [unverified, banned, suspended, closed] do
        assert visitor() |> request_reset(account.email) |> html_response(200) =~
                 "If this address belongs to an account"

        no_mail(account.email)
      end
    end

    test "limited per address, known or not, whatever its letter case" do
      for address <- [verified().email, email("nobody")] do
        for _ <- 1..3, do: assert(visitor() |> request_reset(address) |> html_response(200))
        conn = visitor() |> request_reset(String.upcase(address))
        assert html_response(conn, 429) =~ "Too many"
      end
    end

    test "limited per client address, read from the proxy's header" do
      ip = unique_ip()
      for _ <- 1..10, do: assert(visitor(ip) |> request_reset(email("n")) |> html_response(200))

      account = verified()
      assert visitor(ip) |> request_reset(account.email) |> html_response(429) =~ "Too many"
      no_mail(account.email)

      # Another visitor behind the same proxy is not affected, and the refused one did not
      # use up the address's allowance.
      assert visitor() |> request_reset(account.email) |> html_response(200)
      assert [_] = wait_for_mail(account.email)
    end

    test "odd input is answered like any other and sends nothing" do
      for params <- [
            %{},
            %{"reset" => "x"},
            %{"reset" => %{"email" => ["a"]}},
            %{"reset" => %{"email" => ""}}
          ] do
        assert visitor() |> post("/forgot-password", params) |> html_response(200) =~
                 "If this address belongs to an account"
      end
    end

    test "CSRF protected" do
      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        visitor()
        |> put_private(:plug_skip_csrf_protection, false)
        |> request_reset("someone@example.invalid")
      end
    end
  end

  # ---- the reset page ------------------------------------------------------------

  describe "the page the link opens" do
    test "takes the code from the address bar, removes it, and is neither stored nor referred", %{
      conn: conn
    } do
      conn = get(conn, "/reset-password")
      html = html_response(conn, 200)

      assert html =~ ~s(name="token")
      assert html =~ ~s(name="_csrf_token")
      assert html =~ ~s(name="reset[password]")
      refute html =~ ~r/name="reset\[password\]"[^>]*maxlength=/
      refute html =~ ~r/name="reset\[password_confirmation\]"[^>]*maxlength=/
      assert html =~ "location.hash"
      assert html =~ "replaceState"
      assert get_resp_header(conn, "referrer-policy") == ["no-referrer"]
      assert get_resp_header(conn, "cache-control") == ["no-store"]
    end

    test "there is no address that takes the code as a path", %{conn: conn} do
      assert conn |> get("/reset-password/anything") |> Map.fetch!(:status) == 404
    end

    test "CSRF protected" do
      account = verified()
      token = token_for(account)

      assert_raise Plug.CSRFProtection.InvalidCSRFTokenError, fn ->
        submit(token, @new, nil, visitor() |> put_private(:plug_skip_csrf_protection, false))
      end

      assert signs_in?(account, @old)
    end

    test "sets the password, signs nobody in, and works once" do
      account = verified()
      token = token_for(account)

      conn = submit(token)
      assert redirected_to(conn) == "/login"
      assert Phoenix.Flash.get(conn.assigns.flash, :info) =~ "password is changed"
      refute get_session(conn, :current_account_id)
      assert signs_in?(account, @new)
      assert {:ok, _} = Auth.authenticate(String.upcase(account.email), @new)

      assert_dead(submit(token, "anotherpass3"))
      assert signs_in?(account, @new)
    end

    test "stops working when the password changes by other means" do
      account = verified()
      token = token_for(account)
      {:ok, _} = Accounts.update_password(account, "changedelsewhere")

      assert_dead(submit(token))
      refute signs_in?(account, @new)
    end

    test "stops working when the address changes" do
      account = verified()
      token = token_for(account)
      {:ok, _} = Accounts.change_email(account, email("moved"), @old)
      assert_dead(submit(token))
    end

    test "expires after an hour" do
      account = verified()
      now = System.system_time(:second)

      assert_dead(submit(Notifier.password_reset_token(account, signed_at: now - 3_601)))
      assert signs_in?(account, @old)

      assert redirected_to(submit(Notifier.password_reset_token(account, signed_at: now - 3_500))) ==
               "/login"
    end

    test "forged, foreign and missing codes get the same plain message" do
      account = verified()

      for token <- [
            "",
            "forged",
            Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "password_reset", account.id),
            Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "email_verification", account.id),
            Auth.login_token(account)
          ] do
        assert_dead(submit(token))
      end

      assert_dead(post(visitor(), "/reset-password", %{"token" => ["x"]}))
      assert_dead(post(visitor(), "/reset-password", %{}))
      assert signs_in?(account, @old)
    end

    test "does not get around a ban, a suspension or a closed account" do
      for block <- [
            &Accounts.create_suspension(&1, "test", nil),
            &Accounts.create_suspension(&1, "test", 3),
            &Accounts.soft_delete_account/1
          ] do
        account = verified()
        token = token_for(account)
        {:ok, _} = block.(account)
        assert_dead(submit(token))
        assert signs_in?(account, @old)
      end
    end

    test "does not verify an unverified address" do
      {:ok, unverified} = Accounts.register_account(email("unverified"), @old)
      assert_dead(submit(Notifier.password_reset_token(unverified)))
      refute Accounts.email_verified?(reload(unverified))
    end

    test "says what is wrong with a password and keeps the code for another try" do
      account = verified()
      token = token_for(account)

      for {password, confirmation, message} <- [
            {"short", "short", "at least 8"},
            {String.duplicate("a", 17), String.duplicate("a", 17), "at most 16"},
            {@new, "different999", "do not match"}
          ] do
        html = html_response(submit(token, password, confirmation), 200)
        assert html =~ message
        assert html =~ ~s(value="#{token}")
        refute html =~ ~s(value="#{password}")
      end

      assert redirected_to(submit(token)) == "/login"
    end

    test "2-Step Verification stays on and is asked for at the next sign-in" do
      account = verified()
      secret = Totp.new_secret()
      {:ok, _} = TwoFactor.enable(account, secret, [])

      conn = submit(token_for(account))
      refute get_session(conn, :current_account_id)
      assert TwoFactor.enabled?(reload(account))

      {:ok, view, _} = live(build_conn(), ~p"/login")
      render_submit(view, "login", %{"login" => %{"email" => account.email, "password" => @new}})
      {path, _flash} = assert_redirect(view)
      assert path =~ "/auth/totp-verify"
    end

    test "neither the code nor the password reaches the log, which records the reset" do
      account = verified()
      level = Logger.level()
      Logger.configure(level: :debug)
      on_exit(fn -> Logger.configure(level: level) end)

      {token, log} =
        with_log(fn ->
          visitor() |> request_reset(account.email)
          [mail] = wait_for_mail(account.email)
          token = link_token(mail)
          submit(token, @new, "different999")
          submit(token)
          submit(token)
          token
        end)

      Logger.configure(level: level)

      assert log =~ "/reset-password"
      assert log =~ "[PasswordReset] password changed for account #{account.id}"
      assert log =~ "[PasswordReset] link sent for account #{account.id}"
      refute log =~ token
      refute log =~ String.slice(token, -20, 20)
      refute log =~ @new
      refute log =~ "different999"
    end

    test "the parameter filter covers codes as well as passwords" do
      filtered =
        Phoenix.Logger.filter_values(%{"token" => "abc", "reset" => %{"password" => "p"}})

      assert filtered == %{"token" => "[FILTERED]", "reset" => %{"password" => "[FILTERED]"}}
    end
  end

  # ---- sessions and other codes --------------------------------------------------

  describe "what a reset ends" do
    test "a signed-in browser is signed out, and its open pages are disconnected" do
      account = verified()
      conn = signed_in(account)
      assert conn |> recycle() |> get("/dashboard") |> html_response(200)

      socket_id = get_session(conn, :live_socket_id)
      assert socket_id
      BezgelorPortalWeb.Endpoint.subscribe(socket_id)

      submit(token_for(account))

      assert_receive %Phoenix.Socket.Broadcast{event: "disconnect"}
      assert conn |> recycle() |> get("/dashboard") |> redirected_to() == "/login"
      # The sign-in page shows itself rather than bouncing to the dashboard.
      assert conn |> recycle() |> get("/login") |> html_response(200)
    end

    test "a session made before sessions recorded the last reset ends too" do
      account = verified()
      old = init_test_session(build_conn(), %{current_account_id: account.id})
      assert old |> get("/dashboard") |> html_response(200)

      submit(token_for(account))

      assert old |> get("/dashboard") |> redirected_to() == "/login"
    end

    test "signing in again afterwards works, and another account is untouched" do
      account = verified()
      other = verified()
      other_conn = signed_in(other)

      submit(token_for(account))

      assert signed_in(account) |> recycle() |> get("/dashboard") |> html_response(200)
      assert other_conn |> recycle() |> get("/dashboard") |> html_response(200)
    end

    test "a half finished sign-in with the old password cannot be finished" do
      account = verified()
      login = Auth.login_token(account)
      second_step = Auth.totp_login_token(account.id, Auth.session_epoch(account))
      pending = Auth.totp_pending_token(account)

      submit(token_for(account))

      for params <- [%{"login_token" => login}, %{"totp_token" => second_step}] do
        conn = post(build_conn(), "/auth/callback", params)
        assert redirected_to(conn) == "/login"
        refute get_session(conn, :current_account_id)
      end

      {:ok, _} = TwoFactor.enable(reload(account), Totp.new_secret(), [])

      assert {:error, {:live_redirect, %{to: "/login"}}} =
               live(build_conn(), ~p"/auth/totp-verify?pending=#{pending}")
    end

    test "a two-factor page already open before the reset signs nobody in" do
      account = verified()
      secret = Totp.new_secret()
      {:ok, account} = TwoFactor.enable(account, secret, [])

      {:ok, view, _} =
        live(build_conn(), ~p"/auth/totp-verify?pending=#{Auth.totp_pending_token(account)}")

      submit(token_for(account))

      render_submit(view, "verify", %{
        "totp" => %{"code" => Totp.code(secret, System.os_time(:second))}
      })

      assert {"/login", _} = assert_redirect(view)
    end

    test "a change of address asked for before the reset cannot be confirmed after it" do
      account = verified()
      attacker = email("attacker")
      {:ok, _} = Notifier.deliver_email_change_verification(account, attacker)
      [mail] = wait_for_mail(attacker)
      [_, change] = Regex.run(~r{/verify-email-change/([A-Za-z0-9_.\-]+)}, mail.text_body)

      submit(token_for(account))

      post(build_conn(), "/verify-email-change/#{change}", %{"confirm" => %{"password" => @new}})
      assert reload(account).email == account.email
    end

    test "a change of address asked for after a reset still works" do
      account = verified()
      submit(token_for(account))
      address = email("later")
      {:ok, _} = Notifier.deliver_email_change_verification(reload(account), address)
      [mail] = wait_for_mail(address)
      [_, change] = Regex.run(~r{/verify-email-change/([A-Za-z0-9_.\-]+)}, mail.text_body)

      post(build_conn(), "/verify-email-change/#{change}", %{"confirm" => %{"password" => @new}})
      assert reload(account).email == address
    end
  end

  # ---- pages left open, and a borrowed session --------------------------------------

  describe "a page left open across a reset" do
    # The test client does not act on the disconnect: as a socket the broadcast does not reach.
    test "cannot set the password back with the old one" do
      account = verified()
      {:ok, view, _} = live(signed_in(account) |> recycle(), ~p"/settings")

      submit(token_for(account))

      result =
        render_submit(view, "change_password", %{
          "password_change" => %{
            "current_password" => @old,
            "new_password" => "intruderpass1",
            "new_password_confirmation" => "intruderpass1"
          }
        })

      assert {:error, {:redirect, %{to: "/login"}}} = result
      assert signs_in?(account, @new)
      refute signs_in?(account, "intruderpass1")
    end

    test "still works while nothing has ended the session" do
      account = verified()
      {:ok, view, _} = live(signed_in(account) |> recycle(), ~p"/settings")

      render_submit(view, "change_password", %{
        "password_change" => %{
          "current_password" => @old,
          "new_password" => @new,
          "new_password_confirmation" => @new
        }
      })

      assert signs_in?(account, @new)
    end
  end

  describe "a borrowed session and the attacker's own mailbox" do
    # Ask for the account to move to the attacker's address, confirm from there, then reset the
    # password of "their" address. Without the current password it must stop at the confirmation.
    test "cannot take the account over" do
      account = verified()
      attacker = email("attacker")
      {:ok, view, _} = live(signed_in(account) |> recycle(), ~p"/settings")
      render_submit(view, "change_email", %{"email_change" => %{"new_email" => attacker}})
      [mail] = wait_for_mail(attacker)
      [path] = Regex.run(~r{/verify-email-change/[A-Za-z0-9_.\-]+}, mail.text_body)
      Mailbox.delete_all()

      session = signed_in(account)
      get(recycle(session), path)
      post(recycle(session), path, %{})
      post(visitor(), path, %{"confirm" => %{"password" => ""}})
      post(visitor(), path, %{"confirm" => %{"password" => "guessedwrong1"}})

      assert reload(account).email == account.email
      visitor() |> request_reset(attacker)
      no_mail(attacker)
      assert signs_in?(account, @old)
    end
  end

  # ---- pages that talk about it ----------------------------------------------------

  test "the download page and the privacy policy describe the reset", %{conn: conn} do
    download = conn |> get("/download") |> html_response(200)
    assert download =~ ~s(href="/forgot-password")
    refute download =~ "no self-service reset"

    privacy = conn |> get("/privacy") |> html_response(200)
    assert privacy =~ "reset a password"
  end
end
