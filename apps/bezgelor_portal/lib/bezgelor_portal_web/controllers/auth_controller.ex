defmodule BezgelorPortalWeb.AuthController do
  @moduledoc """
  Controller for authentication actions that require session manipulation.

  LiveView cannot directly modify Plug sessions, so we use this controller
  for login callbacks and logout.
  """
  use BezgelorPortalWeb, :controller

  alias BezgelorPortal.Auth

  # The page a sign-in returns to (put_return_to/2), read once by sign_in/2.
  @return_to_key :return_to

  @doc """
  Finish a sign-in started in a LiveView (the sign-in page or the two-factor page).

  The LiveView signs a token valid for 60 seconds and submits it in a POST form
  (`phx-trigger-action`, CSRF-protected by the `:browser` pipeline), so the token never
  travels in a URL: a URL lands in the server log (Phoenix's navigate warning), the browser
  history and proxy logs. Production report 21 stored such a URL, with an e-mail address.

    * `login_token` (password sign-in, salt "login_token") holds `{account_id, email}`: the
      account must still exist and still have that address.
    * `totp_token` (after the two-factor code, salt "totp_verified_login") holds the account id.
      The two-factor setup page adds `backup_codes_token`, the codes it still has to show
      (`BezgelorPortal.TOTP.seal_backup_codes/2`): this sign-in goes back to that page.

  A closed account is refused. Anything else, an expired or forged token included, goes back to the sign-in page.
  """
  def callback(conn, %{"login_token" => token}) when is_binary(token) do
    case Phoenix.Token.verify(BezgelorPortalWeb.Endpoint, "login_token", token, max_age: 60) do
      {:ok, {account_id, email}} ->
        finish_password(conn, account_id, email, nil)

      {:ok, {account_id, email, epoch}} ->
        finish_password(conn, account_id, email, epoch)

      _ ->
        refuse(conn, "Login session expired. Please try again.")
    end
  end

  def callback(conn, %{"totp_token" => token} = params) when is_binary(token) do
    case Phoenix.Token.verify(BezgelorPortalWeb.Endpoint, "totp_verified_login", token,
           max_age: 60
         ) do
      {:ok, account_id} when is_integer(account_id) ->
        finish_totp(conn, account_id, nil, params)

      {:ok, {account_id, epoch}} when is_integer(account_id) ->
        finish_totp(conn, account_id, epoch, params)

      _ ->
        refuse(conn, "Login session expired. Please try again.")
    end
  end

  def callback(conn, _params), do: refuse(conn, "Invalid login attempt.")

  # The account exists, is open, has had no password reset since the check, and still has the
  # address it signed in with.
  defp finish_password(conn, account_id, email, epoch) do
    case Auth.open_account(account_id, epoch) do
      %{email: ^email} = account -> sign_in(conn, account)
      _ -> refuse(conn, "Invalid login attempt.")
    end
  end

  defp finish_totp(conn, account_id, epoch, params) do
    case {Auth.open_account(account_id, epoch), params} do
      {nil, _} -> refuse(conn, "Account not found.")
      {account, %{"backup_codes_token" => sealed}} -> show_backup_codes(conn, account, sealed)
      {account, _} -> sign_in(conn, account)
    end
  end

  defp show_backup_codes(conn, account, sealed) do
    conn
    |> Auth.login(account)
    |> put_flash(:backup_codes, sealed)
    |> redirect(to: ~p"/settings/totp/setup")
  end

  defp sign_in(conn, account) do
    return_to = get_session(conn, @return_to_key)

    conn
    |> delete_session(@return_to_key)
    |> Auth.login(account)
    |> put_flash(:info, "Welcome back!")
    |> redirect(to: if(local_path?(return_to), do: return_to, else: ~p"/dashboard"))
  end

  @doc """
  Remember the page to come back to after the next sign-in (`BezgelorPortalWeb.GrafanaAuthController`
  sends a visitor without a session to sign in). Only a path on this site is kept; anything else
  is ignored, so the sign-in cannot be made to send anyone to another site.
  """
  @spec put_return_to(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def put_return_to(conn, path) do
    if local_path?(path), do: put_session(conn, @return_to_key, path), else: conn
  end

  @doc """
  Whether `path` is a path on this site: it starts with one "/" (not "//", which a browser reads
  as another host, nor "/\\"), and holds no backslash, whitespace or control character.
  """
  @spec local_path?(term()) :: boolean()
  def local_path?("/" <> rest = path) when byte_size(path) <= 2048 do
    not String.starts_with?(rest, ["/", "\\"]) and
      not String.contains?(path, "\\") and
      String.printable?(path) and
      not String.match?(path, ~r/[\s\x00-\x1f\x7f]/u)
  end

  def local_path?(_), do: false

  defp refuse(conn, message) do
    conn
    |> put_flash(:error, message)
    |> redirect(to: ~p"/login")
  end

  @doc """
  Log out the current user.
  """
  def logout(conn, _params) do
    conn
    |> Auth.logout()
    |> put_flash(:info, "You have been logged out.")
    |> redirect(to: ~p"/")
  end
end
