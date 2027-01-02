defmodule BezgelorPortal.Auth do
  @moduledoc """
  Authentication context for the Account Portal.

  ## Overview

  This module provides web authentication using the existing SRP6 credentials
  stored in the database. Unlike the game client flow (which uses full SRP6
  handshake), web login simply verifies the password against stored credentials.

  ## Usage

      # Authenticate a user
      case Auth.authenticate("user@example.com", "password") do
        {:ok, account} -> # success
        {:error, :invalid_credentials} -> # wrong email or password
        {:error, :account_closed} -> # right password, the account is closed
        {:error, :account_banned} -> # permanently banned
        {:error, {:account_suspended, days}} -> # temporarily suspended
        {:error, :email_not_verified} -> # right password, email not verified yet
      end

      # Get current user from session
      account = Auth.get_current_account(conn)
  """

  alias BezgelorDb.{Accounts, Schema.Account}
  alias BezgelorCrypto.Password

  @session_key :current_account_id

  # A salt and verifier to check a password against when no account has the email (find_account/1).
  @decoy_credentials Password.generate_salt_and_verifier("nobody@decoy.invalid", "decoy")
  # The account's session epoch at sign-in (session_epoch/1): a password reset changes the
  # account's, and every session and sign-in token holding the earlier one stops working.
  @epoch_key :session_epoch
  # When the session signed in (Unix seconds): a session ends session_max_age_seconds/0 after it.
  @signed_in_key :signed_in_at
  @default_session_max_age_seconds 30 * 86_400

  @doc """
  Authenticate a user by email and password.

  Verifies the password against stored SRP6 credentials, then that the
  account is not closed, then checks for any active suspensions or bans and
  that the email is verified. These come after the password, so only someone
  who knows the password learns the state of the account.

  ## Parameters

  - `email` - The user's email address
  - `password` - The user's plaintext password

  ## Returns

  - `{:ok, account}` on successful authentication
  - `{:error, :invalid_credentials}` if email not found or password wrong
  - `{:error, :account_closed}` if the account is closed
  - `{:error, :account_banned}` if account is permanently banned
  - `{:error, {:account_suspended, days}}` if account is temporarily suspended
  - `{:error, :email_not_verified}` if the password is right but the email
    has not been verified yet (the link in the verification email)
  """
  @spec authenticate(String.t(), String.t()) ::
          {:ok, Account.t()}
          | {:error, :invalid_credentials}
          | {:error, :account_closed}
          | {:error, :account_banned}
          | {:error, {:account_suspended, float()}}
          | {:error, :email_not_verified}
  def authenticate(email, password) when is_binary(email) and is_binary(password) do
    with {:ok, account} <- find_account(email, password),
         :ok <- verify_password(account, password),
         :ok <- check_open(account),
         :ok <- check_suspension(account),
         :ok <- Accounts.check_email_verified(account) do
      {:ok, account}
    end
  end

  defp find_account(email, password) do
    case Accounts.get_by_email(email) do
      nil ->
        # The same check as for an account, so the time of the answer does not tell which
        # addresses have accounts.
        {salt, verifier} = @decoy_credentials
        Accounts.matching_password(%Account{email: email, salt: salt, verifier: verifier}, password)
        {:error, :invalid_credentials}

      account ->
        {:ok, account}
    end
  end

  defp verify_password(account, password) do
    case Accounts.matching_password(account, password) do
      {:ok, _} -> :ok
      :error -> {:error, :invalid_credentials}
    end
  end

  defp check_open(account) do
    if Accounts.deleted?(account), do: {:error, :account_closed}, else: :ok
  end

  defp check_suspension(account) do
    Accounts.check_suspension(account)
  end

  @doc """
  Log in a user by putting their account ID in the session.

  ## Parameters

  - `conn` - The Plug connection
  - `account` - The authenticated account

  ## Returns

  Updated connection with session set.
  """
  @spec login(Plug.Conn.t(), Account.t()) :: Plug.Conn.t()
  def login(conn, %Account{id: account_id} = account) do
    conn
    |> Plug.Conn.put_session(@session_key, account_id)
    |> Plug.Conn.put_session(@epoch_key, session_epoch(account))
    |> Plug.Conn.put_session(@signed_in_key, System.system_time(:second))
    |> Plug.Conn.put_session(:live_socket_id, live_socket_id(account_id))
    |> Plug.Conn.configure_session(renew: true)
  end

  @doc """
  Log out the current user by clearing the session.

  ## Parameters

  - `conn` - The Plug connection

  ## Returns

  Updated connection with session cleared.
  """
  @spec logout(Plug.Conn.t()) :: Plug.Conn.t()
  def logout(conn) do
    conn
    |> Plug.Conn.configure_session(drop: true)
  end

  @doc """
  The account a session may act as: nil when there is no such account, it is closed, banned or
  suspended, its password has been reset or changed since the session was made (`epoch` is the
  session's `session_epoch/1`), or the session signed in longer ago than
  `session_max_age_seconds/0` (`signed_in_at`, Unix seconds). Such a session opens no further page.
  Its open pages are disconnected (`end_sessions/1`, `end_other_sessions/2`), or end themselves at
  the maximum age (`BezgelorPortalWeb.Live.Hooks`); an event that reaches one all the same is
  refused.

  `signed_in_at` nil is a session from before sign-in times were recorded (or a sign-in token,
  which has its own 60-second limit): `BezgelorPortalWeb.Plugs.FetchCurrentAccount` gives such a
  session a sign-in time at its next page.
  """
  @spec open_account(integer(), integer() | nil, integer() | nil) :: Account.t() | nil
  def open_account(account_id, epoch, signed_in_at \\ nil) do
    with true <- fresh?(signed_in_at),
         %Account{deleted_at: nil} = account <- Accounts.get_by_id(account_id),
         true <- session_epoch(account) == epoch,
         :ok <- Accounts.check_suspension(account) do
      account
    else
      _ -> nil
    end
  end

  defp fresh?(nil), do: true

  defp fresh?(signed_in_at) when is_integer(signed_in_at),
    do: System.system_time(:second) - signed_in_at <= session_max_age_seconds()

  defp fresh?(_), do: false

  @doc """
  How long a website session lasts after its sign-in, in seconds (`config :bezgelor_portal,
  :session_max_age_seconds`, set from `SESSION_MAX_AGE_DAYS` in production; 30 days by default).
  """
  @spec session_max_age_seconds() :: pos_integer()
  def session_max_age_seconds,
    do:
      Application.get_env(
        :bezgelor_portal,
        :session_max_age_seconds,
        @default_session_max_age_seconds
      )

  @doc """
  Seconds until a session that signed in at `signed_in_at` (Unix seconds) is over its maximum age,
  0 when it is already; nil for a session without a sign-in time.
  """
  @spec session_seconds_left(integer() | nil) :: non_neg_integer() | nil
  def session_seconds_left(signed_in_at) when is_integer(signed_in_at),
    do: max(signed_in_at + session_max_age_seconds() + 1 - System.system_time(:second), 0)

  def session_seconds_left(_), do: nil

  @doc "The session key that holds the sign-in time (Unix seconds)."
  @spec signed_in_key() :: atom()
  def signed_in_key, do: @signed_in_key

  @doc """
  When the account's sessions were last ended, as a number (a password reset or change, an email
  change, two-factor authentication turned on), nil for an account where they never were.
  """
  @spec session_epoch(Account.t()) :: integer() | nil
  def session_epoch(%Account{web_sessions_revoked_at: nil}), do: nil
  def session_epoch(%Account{web_sessions_revoked_at: at}), do: DateTime.to_unix(at, :microsecond)

  @doc "The topic of an account's LiveView connections."
  @spec live_socket_id(integer()) :: String.t()
  def live_socket_id(account_id), do: "account_sessions:#{account_id}"

  @doc """
  Why a signed-in account may no longer use the website because of its state: `:banned`,
  `{:suspended, days}` (days left), `:closed`, or nil (none of these; a session can still have
  ended for another reason, `open_account/3`).
  """
  @spec account_refusal(integer() | nil) :: :banned | {:suspended, number()} | :closed | nil
  def account_refusal(account_id) when is_integer(account_id) do
    case Accounts.get_by_id(account_id) do
      nil ->
        nil

      %Account{deleted_at: closed} when closed != nil ->
        :closed

      account ->
        case Accounts.check_suspension(account) do
          {:error, :account_banned} -> :banned
          {:error, {:account_suspended, days}} -> {:suspended, days}
          :ok -> nil
        end
    end
  end

  def account_refusal(_), do: nil

  @doc """
  Sign the browser out because its account is banned, suspended or closed: the session's account
  keys go, and the flash `:account_refused` carries the reason to the sign-in page
  (`BezgelorPortalWeb.LoginLive`).
  """
  @spec end_refused_session(Plug.Conn.t(), atom() | tuple()) :: Plug.Conn.t()
  def end_refused_session(conn, refusal) do
    conn
    |> Plug.Conn.delete_session(@session_key)
    |> Plug.Conn.delete_session(@epoch_key)
    |> Plug.Conn.delete_session(@signed_in_key)
    |> Plug.Conn.delete_session(:live_socket_id)
    |> Plug.Conn.configure_session(renew: true)
    |> Phoenix.Controller.put_flash(:account_refused, refusal)
  end

  @doc "Disconnect the account's open pages; they come back to a session that no longer works."
  @spec end_sessions(Account.t()) :: :ok
  def end_sessions(%Account{id: id}) do
    BezgelorPortalWeb.Endpoint.broadcast(live_socket_id(id), "disconnect", %{})
    :ok
  end

  @doc """
  `end_sessions/1` for every connection but `own`, the transport process of the page that asks
  (`Phoenix.LiveView.transport_pid/1`): the settings page after a password change, which still has
  to sign its own browser in again.
  """
  @spec end_other_sessions(Account.t(), pid()) :: :ok
  def end_other_sessions(%Account{id: id}, own) when is_pid(own) do
    BezgelorPortalWeb.Endpoint.broadcast_from(own, live_socket_id(id), "disconnect", %{})
    :ok
  end

  # ---- Sign-in handoff tokens --------------------------------------------------
  # Each carries the session epoch of the password check that started the sign-in, left
  # out while there has been no reset.

  @doc "Password accepted, no second factor: `{account_id, email}`, for `/auth/callback`."
  @spec login_token(Account.t()) :: String.t()
  def login_token(%Account{} = account),
    do: sign("login_token", with_epoch({account.id, account.email}, session_epoch(account)))

  @doc "Password accepted, the two-factor code still to come: `{account_id, time}`."
  @spec totp_pending_token(Account.t()) :: String.t()
  def totp_pending_token(%Account{} = account),
    do:
      sign(
        "totp_pending",
        with_epoch({account.id, System.system_time(:second)}, session_epoch(account))
      )

  @doc "The two-factor code accepted: the account id, for `/auth/callback`."
  @spec totp_login_token(integer(), integer() | nil) :: String.t()
  def totp_login_token(account_id, nil), do: sign("totp_verified_login", account_id)
  def totp_login_token(account_id, epoch), do: sign("totp_verified_login", {account_id, epoch})

  defp with_epoch(tuple, nil), do: tuple
  defp with_epoch(tuple, epoch), do: Tuple.insert_at(tuple, tuple_size(tuple), epoch)

  defp sign(salt, data), do: Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, salt, data)

  @doc """
  Get the current authenticated account from the session.

  ## Parameters

  - `conn` - The Plug connection

  ## Returns

  - `Account` struct if logged in
  - `nil` if not logged in
  """
  @spec get_current_account(Plug.Conn.t()) :: Account.t() | nil
  def get_current_account(conn) do
    if account_id = Plug.Conn.get_session(conn, @session_key) do
      open_account(
        account_id,
        Plug.Conn.get_session(conn, @epoch_key),
        Plug.Conn.get_session(conn, @signed_in_key)
      )
    end
  end

  @doc """
  Get the current account ID from the session without loading the account.

  ## Parameters

  - `conn` - The Plug connection

  ## Returns

  - Account ID (integer) if logged in
  - `nil` if not logged in
  """
  @spec get_current_account_id(Plug.Conn.t()) :: integer() | nil
  def get_current_account_id(conn) do
    Plug.Conn.get_session(conn, @session_key)
  end

  @doc """
  True when a LiveView session names an account that still exists and is not closed.

  The sign-in and sign-up pages send a signed-in visitor to the dashboard. A session whose account has
  since been deleted must show the page instead: the dashboard sends it back to sign in, and the two
  bounced the browser between them until it gave up (a redirect loop).
  """
  @spec session_account_exists?(map()) :: boolean()
  def session_account_exists?(session) do
    case session[Atom.to_string(@session_key)] do
      id when is_integer(id) ->
        open_account(
          id,
          session[Atom.to_string(@epoch_key)],
          session[Atom.to_string(@signed_in_key)]
        ) != nil

      _ ->
        false
    end
  end

  @doc """
  Check if a user is logged in.

  ## Parameters

  - `conn` - The Plug connection

  ## Returns

  `true` if logged in, `false` otherwise.
  """
  @spec logged_in?(Plug.Conn.t()) :: boolean()
  def logged_in?(conn) do
    get_current_account(conn) != nil
  end
end
