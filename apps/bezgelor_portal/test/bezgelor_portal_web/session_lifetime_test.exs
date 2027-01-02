defmodule BezgelorPortalWeb.SessionLifetimeTest do
  @moduledoc """
  When a website session ends besides signing out: a password change on the settings page ends the
  account's other sessions (the browser that changed it gets a new one), a ban or suspension ends
  them all, and every session ends at the maximum age after its sign-in
  (`BezgelorPortal.Auth.session_max_age_seconds/0`).

  A page that is already open goes too: it is disconnected, or ends itself at the maximum age.
  """
  use BezgelorPortalWeb.ConnCase, async: false
  @moduletag :database
  @moduletag :no_client_data

  import Phoenix.LiveViewTest

  alias BezgelorCrypto.Password
  alias BezgelorDb.{Accounts, Authorization, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account
  alias BezgelorPortal.Auth
  alias BezgelorPortalWeb.Endpoint
  alias Phoenix.Socket.Broadcast

  @old "oldpassword1"
  @new "newpassword2"
  @day 86_400

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
    :ok
  end

  defp verified do
    {:ok, account} =
      Accounts.create_account(
        "session#{System.unique_integer([:positive])}@example.invalid",
        @old
      )

    Repo.get!(Account, account.id)
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  defp signed_in(account) do
    conn =
      post(build_conn(), "/auth/callback", %{"login_token" => Auth.login_token(reload(account))})

    assert get_session(conn, :current_account_id) == account.id
    conn
  end

  # A browser after a response: the session comes back from its cookie.
  defp works?(conn), do: dashboard?(recycle(conn))

  defp dashboard?(conn) do
    case get(conn, "/dashboard") do
      %{status: 200} ->
        true

      %{status: 302} = res ->
        if redirected_to(res) == "/login", do: false, else: flunk("redirected elsewhere")
    end
  end

  defp change_password(view, fields \\ %{}) do
    render_submit(view, "change_password", %{
      "password_change" =>
        Map.merge(
          %{
            "current_password" => @old,
            "new_password" => @new,
            "new_password_confirmation" => @new
          },
          fields
        )
    })
  end

  # A process that listens for "disconnect" as an open page's connection does, and passes it on.
  defp other_page(topic) do
    test = self()

    pid =
      spawn_link(fn ->
        :ok = Endpoint.subscribe(topic)
        send(test, {self(), :listening})

        receive do
          message -> send(test, {self(), message})
        end
      end)

    assert_receive {^pid, :listening}
    pid
  end

  defp max_age(seconds) do
    before = Application.fetch_env(:bezgelor_portal, :session_max_age_seconds)
    Application.put_env(:bezgelor_portal, :session_max_age_seconds, seconds)

    on_exit(fn ->
      case before do
        {:ok, value} -> Application.put_env(:bezgelor_portal, :session_max_age_seconds, value)
        :error -> Application.delete_env(:bezgelor_portal, :session_max_age_seconds)
      end
    end)
  end

  defp staff do
    account = verified()
    {:ok, account} = TwoFactor.enable(account, BezgelorCrypto.Totp.new_secret(), [])
    Authorization.Sync.run()
    {:ok, _} = Authorization.assign_role(account, Authorization.get_role_by_name("Super Admin"))
    reload(account)
  end

  # The page left for the sign-in page, and its process is gone: nothing can be sent to it.
  defp assert_ended(view, timeout) do
    ref = Process.monitor(view.pid)
    assert_redirect(view, "/login", timeout)
    assert_receive {:DOWN, ^ref, :process, _, _}
  end

  # A sign-in time that leaves the session one or two seconds of `max`.
  defp nearly(max), do: System.system_time(:second) - max + 1

  defp session_at(account, signed_in_at) do
    init_test_session(build_conn(), %{
      current_account_id: account.id,
      session_epoch: Auth.session_epoch(account),
      signed_in_at: signed_in_at
    })
  end

  describe "a password change on the settings page" do
    test "ends the account's other sessions" do
      account = verified()
      changer = signed_in(account)
      other = signed_in(account)
      {:ok, view, _} = live(recycle(changer), ~p"/settings")

      change_password(view)

      assert Password.verify_password(
               account.email,
               @new,
               reload(account).salt,
               reload(account).verifier
             )

      refute works?(other)
    end

    test "gives the browser that changed it a new session" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      html = change_password(view)

      assert [_, token] = Regex.run(~r/name="login_token" value="([^"]+)"/, html)
      renewed = post(build_conn(), "/auth/callback", %{"login_token" => token})
      assert get_session(renewed, :current_account_id) == account.id
      assert works?(renewed)
    end

    # In a test the page's own connection is the test process (Phoenix.LiveView.transport_pid/1):
    # it listens where the connection does, and another process stands for another open page.
    test "disconnects the account's other open pages, not the page that changed it" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")
      topic = Auth.live_socket_id(account.id)
      :ok = Endpoint.subscribe(topic)
      other = other_page(topic)
      bystander = other_page(Auth.live_socket_id(verified().id))

      change_password(view)

      assert_receive {^other, %Broadcast{event: "disconnect"}}
      refute_received %Broadcast{event: "disconnect"}
      refute_received {^bystander, _}
    end

    test "that is refused disconnects nothing" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")
      other = other_page(Auth.live_socket_id(account.id))

      assert change_password(view, %{"current_password" => "not the password"}) =~ "settings"
      change_password(view, %{"new_password" => "short", "new_password_confirmation" => "short"})
      change_password(view, %{"new_password_confirmation" => "something else"})

      assert Auth.session_epoch(reload(account)) == nil
      refute_received {^other, _}
    end

    test "leaves another account's sessions alone" do
      account = verified()
      bystander = signed_in(verified())
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      change_password(view)

      assert works?(bystander)
    end
  end

  describe "a ban or suspension" do
    test "a ban ends a signed-in session" do
      account = verified()
      conn = signed_in(account)
      assert works?(conn)

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      refute works?(conn)
    end

    test "a timed suspension ends it too" do
      account = verified()
      conn = signed_in(account)

      {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

      refute works?(conn)
    end

    test "a page left open stops at its next event" do
      account = verified()
      {:ok, view, _} = live(recycle(signed_in(account)), ~p"/settings")

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      assert {:error, {:redirect, %{to: "/login"}}} = change_password(view)

      assert Password.verify_password(
               account.email,
               @old,
               reload(account).salt,
               reload(account).verifier
             )
    end

    test "open_account/2 refuses a suspended account" do
      account = verified()
      assert Auth.open_account(account.id, Auth.session_epoch(account))

      {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

      refute Auth.open_account(account.id, Auth.session_epoch(account))
    end
  end

  describe "the maximum age" do
    test "signing in records the time" do
      conn = signed_in(verified())
      at = get_session(conn, :signed_in_at)
      assert is_integer(at)
      assert abs(System.system_time(:second) - at) < 60
    end

    test "is 30 days unless configured" do
      assert Auth.session_max_age_seconds() == 30 * @day
    end

    test "a session older than the maximum age is refused" do
      account = verified()
      refute dashboard?(session_at(account, System.system_time(:second) - 31 * @day))
    end

    test "a session younger than the maximum age works" do
      account = verified()
      assert dashboard?(session_at(account, System.system_time(:second) - 29 * @day))
    end

    # The page opens inside the maximum age; the maximum is then lowered under the session's age, as
    # time passing would do.
    test "a page left open past the maximum age stops at its next event" do
      account = verified()

      {:ok, view, _} =
        live(session_at(account, System.system_time(:second) - 10 * @day), ~p"/settings")

      max_age(5 * @day)

      assert {:error, {:redirect, %{to: "/login"}}} = change_password(view)
    end

    test "a page left open ends by itself when the time is up, with nothing pressed on it" do
      max_age(10 * @day)
      {:ok, view, _} = live(session_at(verified(), nearly(10 * @day)), ~p"/settings")

      assert_ended(view, 4_000)
    end

    # A page made of LiveComponents (the account page) and one that refreshes itself (Metrics, which
    # also runs the mount check twice) are among them.
    test "admin pages end by themselves too" do
      account = staff()
      max_age(10 * @day)

      # Each page with a sign-in time of its own: three pages take longer to open than one has left.
      views =
        for path <- ["/admin/users/#{account.id}", "/admin/metrics", "/admin/characters"] do
          {:ok, view, _} = live(session_at(account, nearly(10 * @day)), path)
          view
        end

      for view <- views, do: assert_ended(view, 4_000)
    end

    # 365 days is the longest setting.
    test "a page is left alone while its session has time left" do
      max_age(365 * @day)
      account = verified()
      {:ok, new, _} = live(recycle(signed_in(account)), ~p"/settings")
      in_100_s = System.system_time(:second) - 365 * @day + 100
      {:ok, old, _} = live(session_at(account, in_100_s), ~p"/settings")
      for view <- [new, old], do: :erlang.trace(view.pid, true, [:receive])

      refute_receive {:trace, _, :receive, :check_session_age}, 500
      for view <- [new, old], do: assert(render(view) =~ account.email)
    end

    # The clock set back while the page is open, told by a longer maximum.
    test "a page whose time is not up yet when it looks stays, and looks again" do
      max_age(10 * @day)
      account = verified()
      {:ok, view, _} = live(session_at(account, nearly(10 * @day)), ~p"/settings")
      max_age(10 * @day + 2)
      :erlang.trace(view.pid, true, [:receive])

      assert_receive {:trace, _, :receive, :check_session_age}, 4_000
      assert render(view) =~ account.email
      assert_ended(view, 4_000)
    end

    test "session_seconds_left/1 reaches 0 when the session is refused, not before" do
      account = verified()
      now = System.system_time(:second)

      for age <- [0, 30 * @day - 5, 30 * @day + 5, 400 * @day] do
        open? = Auth.open_account(account.id, nil, now - age) != nil
        assert open? == Auth.session_seconds_left(now - age) > 0, "at the age of #{age} s"
      end

      # The last whole second counts (and a second may pass between the two readings of the clock).
      assert Auth.session_seconds_left(System.system_time(:second) - 30 * @day + 5) in 5..6
      assert Auth.session_seconds_left(nil) == nil
    end

    test "a session from before sign-in times were recorded gets one and keeps working" do
      account = verified()

      conn =
        init_test_session(build_conn(), %{current_account_id: account.id}) |> get("/dashboard")

      assert html_response(conn, 200)
      assert is_integer(get_session(conn, :signed_in_at))
    end
  end
end
