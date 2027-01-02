defmodule BezgelorPortalWeb.TwoFactorSessionsTest do
  @moduledoc """
  Turning two-factor authentication on ends the account's other website sessions, as a password
  change does: they signed in with the password alone. The browser that turned it on is signed in
  again and shows the backup codes.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Authorization, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.{Auth, TOTP}
  alias BezgelorPortalWeb.Endpoint
  alias Phoenix.Socket.Broadcast

  @password "a password 1"

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp account do
    {:ok, account} =
      Accounts.create_account("two#{System.unique_integer([:positive])}@test.local", @password)

    reload(account)
  end

  defp staff do
    Authorization.Sync.run()
    account = account()
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Super Admin"))
    reload(account)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  # A browser signed in with the password alone.
  defp signed_in(account) do
    token = Auth.login_token(reload(account))
    recycle(post(build_conn(), "/auth/callback", %{"login_token" => token}))
  end

  # The setup page, and the secret it shows.
  defp setup_page(conn) do
    {:ok, view, _} = live(conn, ~p"/settings/totp/setup")
    [_, b32] = Regex.run(~r/select-all">([A-Z2-7]+)</, render_click(view, "toggle_secret", %{}))
    {view, Base.decode32!(b32, padding: false)}
  end

  defp turn_on({view, secret}) do
    code = Totp.code(secret, System.os_time(:second))
    render_submit(view, "verify_code", %{"verify" => %{"password" => @password, "code" => code}})
  end

  describe "the account's other sessions" do
    test "end: a session signed in with the password alone does not reach the admin pages" do
      account = staff()
      other = signed_in(account)
      assert {:error, {:redirect, %{to: "/settings/totp/setup"}}} = live(other, ~p"/admin/users")

      turn_on(setup_page(signed_in(account)))

      assert TwoFactor.enabled?(reload(account))
      assert {:error, {:redirect, %{to: "/login"}}} = live(other, ~p"/admin/users")
      assert redirected_to(get(other, ~p"/dashboard")) == "/login"
    end

    test "the account keeps the authenticator it was turned on with" do
      account = account()
      stale = setup_page(signed_in(account))
      turn_on(setup_page(signed_in(account)))
      secret = reload(account).totp_secret_encrypted

      turn_on(stale)

      assert reload(account).totp_secret_encrypted == secret
    end

    # In a test the page's own connection is the test process (Phoenix.LiveView.transport_pid/1).
    test "are disconnected at once, the page that turned it on is not" do
      account = account()
      topic = Auth.live_socket_id(account.id)
      page = setup_page(signed_in(account))
      :ok = Endpoint.subscribe(topic)
      test = self()

      other =
        spawn_link(fn ->
          :ok = Endpoint.subscribe(topic)
          send(test, :listening)
          receive do: (message -> send(test, {:other, message}))
        end)

      assert_receive :listening
      assert Process.alive?(other)

      turn_on(page)

      assert_receive {:other, %Broadcast{event: "disconnect"}}
      refute_received %Broadcast{event: "disconnect"}
    end

    test "stay when the code is wrong" do
      account = account()
      other = signed_in(account)
      {view, _} = setup_page(signed_in(account))
      :ok = Endpoint.subscribe(Auth.live_socket_id(account.id))

      verify = %{"password" => @password, "code" => "000000"}
      assert render_submit(view, "verify_code", %{"verify" => verify}) =~ "Invalid code"

      assert html_response(get(other, ~p"/dashboard"), 200)
      assert reload(account).web_sessions_revoked_at == nil
      refute_received %Broadcast{}
    end
  end

  describe "the browser that turned it on" do
    # The page's own form, sent as the browser sends it.
    defp turned_on(account) do
      conn = signed_in(account)
      {view, _} = page = setup_page(conn)
      turn_on(page)
      back = follow_trigger_action(form(view, "#enabled-callback"), conn)
      assert redirected_to(back) == ~p"/settings/totp/setup"
      recycle(back)
    end

    # Each code is the whole text of its element (a form's CSRF token can look like one).
    defp codes(html) do
      for [_, code] <- Regex.scan(~r/>\s*([A-Z2-9]{5}-[A-Z2-9]{5})\s*</, html), do: code
    end

    test "is signed in again and shows the backup codes that work" do
      account = staff()
      conn = turned_on(account)
      {:ok, view, html} = live(conn, ~p"/settings/totp/setup")

      assert html =~ "Save Your Backup Codes"
      assert length(codes(html)) == Totp.backup_code_count()
      # The connected page shows the same ones, and its buttons still answer: copying is the browser's work
      # (`BackupCodesButtonsTest`), the file comes from the server.
      assert codes(render(view)) == codes(html)
      assert has_element?(view, ~s(#copy-backup-codes[data-copy-lines="#backup-codes code"]))
      view |> element("button", "Download") |> render_click()
      assert_push_event(view, "download", %{content: file})
      assert Enum.filter(String.split(file, "\n"), &(&1 in codes(html))) == codes(html)
      assert TwoFactor.verify(reload(account), hd(codes(html))) == {:ok, :backup}

      assert {:ok, _, _} = live(conn, ~p"/admin/users")
    end

    test "shows them once: opened again, the page says it is on already" do
      conn = get(turned_on(account()), ~p"/settings/totp/setup")
      assert length(codes(html_response(conn, 200))) == Totp.backup_code_count()
      # The browser keeps no copy of the page.
      assert get_resp_header(conn, "cache-control") == ["no-store"]

      assert {:error, {:live_redirect, %{to: "/settings"}}} =
               live(recycle(conn), ~p"/settings/totp/setup")
    end

    test "has the codes sealed, never readable, on the way" do
      account = account()
      {view, _} = page = setup_page(signed_in(account))
      html = turn_on(page)

      assert has_element?(view, "#enabled-callback[phx-trigger-action]")
      assert codes(html) == []
      [_, sealed] = Regex.run(~r/name="backup_codes_token" value="([^"]+)"/, html)
      assert length(TOTP.open_backup_codes(account, sealed)) == Totp.backup_code_count()
      assert TOTP.open_backup_codes(account(), sealed) == nil
      assert TOTP.open_backup_codes(account, sealed <> "x") == nil
      assert TOTP.open_backup_codes(account, nil) == nil
    end

    test "has ten minutes to open the page of codes" do
      account = account()
      now = System.system_time(:second)

      sealed = fn at ->
        Phoenix.Token.encrypt(Endpoint, "backup_codes", {account.id, ["AAAAA-AAAAA"]}, signed_at: at)
      end

      assert TOTP.open_backup_codes(account, sealed.(now - 590)) == ["AAAAA-AAAAA"]
      assert TOTP.open_backup_codes(account, sealed.(now - 610)) == nil
    end

    test "gets no page of codes for a token that is not its own" do
      account = account()
      {:ok, account} = TwoFactor.enable(account, Totp.new_secret(), [])
      other = account()

      for sealed <- [TOTP.seal_backup_codes(other, ["AAAAA-AAAAA"]), "made up"] do
        token = Auth.totp_login_token(account.id, Auth.session_epoch(account))
        params = %{"totp_token" => token, "backup_codes_token" => sealed}
        conn = post(build_conn(), "/auth/callback", params)

        assert {:error, {:live_redirect, %{to: "/settings"}}} =
                 live(recycle(conn), ~p"/settings/totp/setup")
      end
    end

    test "is not signed in by a sign-in token from before a later password change" do
      account = account()
      {view, _} = page = setup_page(signed_in(account))
      turn_on(page)
      {:ok, _} = Accounts.update_password(reload(account), "new password 2")

      conn = follow_trigger_action(form(view, "#enabled-callback"), build_conn())
      assert redirected_to(conn) == "/login"
      refute get_session(conn, :current_account_id)
    end
  end
end
