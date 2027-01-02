defmodule BezgelorPortalWeb.Live.Hooks do
  @moduledoc """
  LiveView lifecycle hooks for authentication and authorization.

  ## Usage

  In your LiveView:

      on_mount {BezgelorPortalWeb.Live.Hooks, :require_auth}

  Or in your router for a group of LiveViews:

      live_session :authenticated, on_mount: [{BezgelorPortalWeb.Live.Hooks, :require_auth}] do
        live "/dashboard", DashboardLive
      end

  ## Available Hooks

  - `:fetch_current_account` - Loads the current account if logged in (does not require auth)
  - `:require_auth` - Requires authentication, redirects to login if not authenticated
  - `:require_verified` - `:require_auth`, and a verified email address
  - `:require_admin` - Requires authentication AND at least one admin permission AND TOTP enabled
  - `:require_admin_page` - `:require_admin`, and the key the page declares in
    `BezgelorPortalWeb.AdminPages` (every admin LiveView route uses it); then each event the page
    receives needs the key `BezgelorPortalWeb.AdminEvents` names for it
  - `{:require_permission, key}` - `:require_admin`, and the permission `key` (Phoenix LiveDashboard
    uses `"server.view_metrics"`)

  `:require_admin` and `{:require_permission, key}` apply `BezgelorPortalWeb.AdminAccess.check/2`,
  the rule `BezgelorPortalWeb.GrafanaAuthController` applies too.
  """

  import Phoenix.LiveView
  import Phoenix.Component

  alias BezgelorDb.{Accounts, Authorization}
  alias BezgelorPortalWeb.{AdminAccess, AdminEvents, AdminPages}

  @session_key :current_account_id

  @doc """
  Mount callback for fetching current account or requiring authentication.

  - `:fetch_current_account` - Loads the current account if logged in (does not require auth)
  - `:require_auth` - Requires authentication, redirects to login if not authenticated
  - `:require_admin` - Requires authentication AND at least one admin permission
  """
  def on_mount(action, params, session, socket)

  def on_mount(:fetch_current_account, _params, session, socket) do
    socket = assign_current_account(socket, session)
    {:cont, socket}
  end

  def on_mount(:require_auth, _params, session, socket) do
    socket = assign_current_account(socket, session)

    if socket.assigns.current_account do
      socket =
        socket
        |> watch_session(session)
        |> assign(:has_admin_access, AdminAccess.staff?(socket.assigns.current_account))
        |> assign_server_status()
        |> maybe_schedule_status_refresh()

      {:cont, socket}
    else
      {:halt, to_login(socket, session)}
    end
  end

  # Signed in and with a verified email address: sign-in refuses an unverified account, and this
  # holds for a session that was made some other way or before the address changed.
  def on_mount(:require_verified, params, session, socket) do
    case on_mount(:require_auth, params, session, socket) do
      {:cont, socket} ->
        if Accounts.email_verified?(socket.assigns.current_account) do
          {:cont, socket}
        else
          socket =
            socket
            |> put_flash(:error, "Verify your email address to use this page.")
            |> redirect(to: "/dashboard")

          {:halt, socket}
        end

      {:halt, socket} ->
        {:halt, socket}
    end
  end

  def on_mount(:require_admin, _params, session, socket) do
    socket = assign_current_account(socket, session)

    case socket.assigns.current_account do
      nil ->
        {:halt, to_login(socket, session)}

      account ->
        case AdminAccess.check(account) do
          :ok -> {:cont, watch_session(socket, session)}
          {:error, refusal} -> {:halt, refuse(socket, refusal)}
        end
    end
  end

  def on_mount(:require_admin_page, params, session, socket) do
    case on_mount(:require_admin, params, session, socket) do
      {:cont, socket} ->
        keys =
          socket.assigns.current_account
          |> Authorization.get_account_permissions()
          |> Enum.map(& &1.key)

        if AdminPages.allowed?(socket.view, keys) do
          {:cont, guard_events(socket)}
        else
          requirement = describe(AdminPages.requirement(socket.view))

          socket =
            socket
            |> put_flash(:error, "You don't have the #{requirement} permission.")
            |> redirect(to: "/admin")

          {:halt, socket}
        end

      {:halt, socket} ->
        {:halt, socket}
    end
  end

  # The same rule as BezgelorPortalWeb.GrafanaAuthController's, through AdminAccess.check/2.
  def on_mount({:require_permission, key}, _params, session, socket) do
    socket = assign_current_account(socket, session)

    case AdminAccess.check(socket.assigns.current_account, key) do
      :ok -> {:cont, watch_session(socket, session)}
      {:error, refusal} -> {:halt, refuse(socket, refusal)}
    end
  end

  defp refuse(socket, :not_signed_in) do
    socket
    |> put_flash(:error, "You must be logged in to access this page.")
    |> redirect(to: "/login")
  end

  defp refuse(socket, :not_staff) do
    socket
    |> put_flash(:error, "You don't have permission to access the admin panel.")
    |> redirect(to: "/dashboard")
  end

  # Admin users must have TOTP enabled
  defp refuse(socket, :totp_required) do
    socket
    |> put_flash(
      :warning,
      "Two-factor authentication is required for admin access. Please set it up first."
    )
    |> redirect(to: "/settings/totp/setup")
  end

  defp refuse(socket, {:missing_permission, key}) do
    socket
    |> put_flash(:error, "You don't have the #{key} permission.")
    |> redirect(to: "/admin")
  end

  # A page left open outlives the check at mount: each event asks again, so a password reset or
  # change, a closed, banned or suspended account, or the session's maximum age ends it even when
  # the socket was never disconnected. Beside this check on the page's own events, whatever ends a
  # session disconnects its open pages (BezgelorPortal.Auth.end_sessions/1), and at the maximum age
  # they end themselves (end_at_max_age/2).
  defp watch_session(socket, session) do
    # Some pages run the mount check twice (live_session and the module's own on_mount)
    socket
    |> detach_hook(:session_open, :handle_event)
    |> attach_hook(:session_open, :handle_event, fn _event, _params, socket ->
      id = socket.assigns.current_account.id

      if BezgelorPortal.Auth.open_account(id, session["session_epoch"], session["signed_in_at"]),
        do: {:cont, socket},
        else: {:halt, to_login(socket, session, nil)}
    end)
    |> end_at_max_age(session)
  end

  # Nothing happens to the account when a session gets too old, so nothing disconnects its pages:
  # each one ends itself then, whether or not anybody presses anything on it. A session that still
  # has time left when the timer fires (the clock was set back) is looked at again.
  defp end_at_max_age(socket, session) do
    if connected?(socket) and schedule_session_check(session) do
      socket
      |> detach_hook(:session_age, :handle_info)
      |> attach_hook(:session_age, :handle_info, &check_session_age(&1, &2, session))
    else
      socket
    end
  end

  defp check_session_age(:check_session_age, socket, session) do
    id = socket.assigns.current_account.id

    if BezgelorPortal.Auth.open_account(id, session["session_epoch"], session["signed_in_at"]) do
      schedule_session_check(session)
      {:halt, socket}
    else
      {:halt, to_login(socket, session, nil)}
    end
  end

  defp check_session_age(_message, socket, _session), do: {:cont, socket}

  # nil for a session without a sign-in time: it has no maximum age until its next page gives it one
  # (BezgelorPortalWeb.Plugs.FetchCurrentAccount).
  defp schedule_session_check(session) do
    if left = BezgelorPortal.Auth.session_seconds_left(session["signed_in_at"]) do
      Process.send_after(self(), :check_session_age, :timer.seconds(max(left, 1)))
    end
  end

  # Off to the sign-in page. A banned, suspended or closed account is told why there
  # (`:account_refused`, BezgelorPortalWeb.LoginLive); the cookie's account keys go at that
  # page's request (BezgelorPortalWeb.Plugs.FetchCurrentAccount).
  defp to_login(socket, session, other \\ "You must be logged in to access this page.") do
    account_id = session[Atom.to_string(@session_key)] || session["current_account_id"]

    socket =
      case BezgelorPortal.Auth.account_refusal(account_id) do
        nil when other != nil -> put_flash(socket, :error, other)
        nil -> socket
        refusal -> put_flash(socket, :account_refused, refusal)
      end

    redirect(socket, to: "/login")
  end

  # The page opened; each action on it is checked again on the server (BezgelorPortalWeb.AdminEvents):
  # a hidden button is not a check, an event can be pushed by hand. Runs after :session_open.
  defp guard_events(socket) do
    socket
    |> detach_hook(:admin_event_permission, :handle_event)
    |> attach_hook(:admin_event_permission, :handle_event, fn event, _params, socket ->
      case AdminEvents.check(socket.view, event, socket.assigns.current_account, socket.assigns) do
        :ok -> {:cont, socket}
        {:error, message} -> {:halt, put_flash(socket, :error, message)}
      end
    end)
  end

  defp describe(nil), do: "page's"
  defp describe(:staff), do: "admin"
  defp describe(keys), do: keys |> List.wrap() |> Enum.join(" or ")

  defp assign_current_account(socket, session) do
    case session[@session_key] || session["current_account_id"] do
      nil ->
        assign(socket, :current_account, nil)

      account_id ->
        account = BezgelorPortal.Auth.open_account(account_id, session["session_epoch"], session["signed_in_at"])
        assign(socket, :current_account, account)
    end
  end

  # Server status helpers
  @status_refresh_interval :timer.seconds(30)

  defp assign_server_status(socket) do
    assign(socket, :server_status, fetch_server_status())
  end

  defp maybe_schedule_status_refresh(socket) do
    if connected?(socket) do
      attach_hook(socket, :server_status_refresh, :handle_info, &handle_status_refresh/2)
      |> tap(fn _ -> Process.send_after(self(), :refresh_server_status, @status_refresh_interval) end)
    else
      socket
    end
  end

  defp handle_status_refresh(:refresh_server_status, socket) do
    Process.send_after(self(), :refresh_server_status, @status_refresh_interval)
    {:halt, assign(socket, :server_status, fetch_server_status())}
  end

  defp handle_status_refresh(_msg, socket), do: {:cont, socket}

  # nil when the world server does not answer: the navbar then shows no status at all
  defp fetch_server_status, do: BezgelorPortalWeb.ServerStatus.navbar()
end
