defmodule BezgelorPortal.Notifier do
  @moduledoc """
  Email notifications for the Account Portal.

  Handles sending verification emails, password resets, and other
  account-related notifications.

  ## Usage

      Notifier.deliver_verification_email(account)
      Notifier.deliver_password_reset_email(account)
  """

  import Swoosh.Email

  alias BezgelorPortal.Mailer
  alias BezgelorDb.Accounts
  alias BezgelorDb.Schema.{Account, AccountSuspension}
  alias BezgelorPortalWeb.Community

  # Token validity: 24 hours for verification, 1 hour for password reset
  @verification_token_max_age 86_400
  @password_reset_token_max_age 3_600

  @from_email {"Bezgelor", "noreply@bezgelor.com"}

  @doc """
  Send email verification link to a newly registered account.
  """
  @spec deliver_verification_email(Account.t()) :: {:ok, Swoosh.Email.t()} | {:error, any()}
  def deliver_verification_email(account) do
    token = generate_verification_token(account)
    verification_url = url("/verify/#{token}")

    email =
      new()
      |> to(account.email)
      |> from(@from_email)
      |> subject("Verify your Bezgelor account")
      |> html_body(verification_email_html(account, verification_url))
      |> text_body(verification_email_text(account, verification_url))

    Mailer.deliver(email)
  end

  @doc """
  Send password reset link to an account.
  """
  @spec deliver_password_reset_email(Account.t()) :: {:ok, Swoosh.Email.t()} | {:error, any()}
  def deliver_password_reset_email(account) do
    # After "#": a browser never sends that part, so the code is in no request address,
    # server or proxy log, or referrer.
    reset_url = url("/reset-password#" <> password_reset_token(account))

    email =
      new()
      |> to(account.email)
      |> from(@from_email)
      |> subject("Reset your Bezgelor password")
      |> html_body(password_reset_email_html(account, reset_url))
      |> text_body(password_reset_email_text(account, reset_url))

    Mailer.deliver(email)
  end

  @doc """
  Verify an email verification token.

  Returns `{:ok, account_id}` if valid, `{:error, reason}` otherwise.
  """
  @spec verify_email_token(String.t()) :: {:ok, integer()} | {:error, atom()}
  def verify_email_token(token) do
    case Phoenix.Token.verify(
           BezgelorPortalWeb.Endpoint,
           "email_verification",
           token,
           max_age: @verification_token_max_age
         ) do
      {:ok, account_id} -> {:ok, account_id}
      {:error, :expired} -> {:error, :token_expired}
      {:error, :invalid} -> {:error, :invalid_token}
    end
  end

  @doc """
  The code of a password reset link: the account and a keyed digest of its address, salt and
  verifier, so it stops working as soon as any of them changes (a reset, a change of password
  or of address).
  """
  @spec password_reset_token(Account.t(), keyword()) :: String.t()
  def password_reset_token(%Account{} = account, opts \\ []) do
    data = {account.id, credential_stamp(account)}
    Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "password_reset", data, opts)
  end

  @doc """
  Verify a password reset token: signed by us, at most an hour old, the account's credentials
  unchanged since, and the account one a reset is offered to.

  Returns `{:ok, account}`, the account as `Accounts.reset_password/2` takes it.
  """
  @spec verify_password_reset_token(String.t()) ::
          {:ok, Account.t()} | {:error, :token_expired | :invalid_token}
  def verify_password_reset_token(token) do
    with {:ok, {account_id, stamp}} when is_integer(account_id) and is_binary(stamp) <-
           Phoenix.Token.verify(BezgelorPortalWeb.Endpoint, "password_reset", token,
             max_age: @password_reset_token_max_age
           ),
         {:ok, account} <- unchanged_account(account_id, stamp) do
      {:ok, account}
    else
      {:error, :expired} -> {:error, :token_expired}
      _ -> {:error, :invalid_token}
    end
  end

  # Keyed with the site's secret: whoever holds a code can read it, and it must say nothing
  # about the salt or verifier.
  defp credential_stamp(%Account{} = account) do
    key = BezgelorPortalWeb.Endpoint.config(:secret_key_base)

    :hmac
    |> :crypto.mac(:sha256, key, [account.email, 0, account.salt, 0, account.verifier])
    |> binary_part(0, 16)
    |> Base.url_encode64(padding: false)
  end

  @doc """
  Tell an account's owner that someone tried to create an account with their address. The
  sign-up page answers such an attempt as it answers a new account (it does not tell which
  addresses are registered), so this mail is how the owner learns of it.
  """
  @spec deliver_existing_account_notice(Account.t()) :: {:ok, Swoosh.Email.t()} | {:error, any()}
  def deliver_existing_account_notice(account) do
    sign_in = url("/login")
    reset = url("/forgot-password")

    text = """
    Someone tried to create a Bezgelor account with this email address.

    This address already has an account, so no new account was created. If it was you, sign in
    at #{sign_in}. If you have forgotten your password, you can reset it at #{reset}.

    If it was not you, you can ignore this email. Your account has not changed.

    --
    Bezgelor
    """

    html = """
    <!DOCTYPE html>
    <html>
    <head><meta charset="UTF-8"></head>
    <body style="font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; line-height: 1.6; color: #333;">
      <div style="max-width: 600px; margin: 0 auto; padding: 20px;">
        <div style="text-align: center; padding: 20px 0;">
          <img src="#{logo_url()}" alt="Bezgelor" width="200" style="display: block; margin: 0 auto; width: 200px; max-width: 100%; height: auto; border: 0;">
        </div>
        <div style="background: #f9fafb; border-radius: 8px; padding: 30px; margin: 20px 0;">
          <p>Someone tried to create a Bezgelor account with this email address.</p>
          <p>This address already has an account, so no new account was created. If it was you,
            <a href="#{sign_in}">sign in</a>. If you have forgotten your password, you can
            <a href="#{reset}">reset it</a>.</p>
          <p>If it was not you, you can ignore this email. Your account has not changed.</p>
        </div>
      </div>
    </body>
    </html>
    """

    new()
    |> to(account.email)
    |> from(@from_email)
    |> subject("You already have a Bezgelor account")
    |> html_body(html)
    |> text_body(text)
    |> Mailer.deliver()
  end

  @doc """
  Tell a player that staff suspended or banned their account: until when (UTC), or that it is for good, and where to
  write. The reason staff entered is not in the message, as it is not on the sign-in page either.
  """
  @spec deliver_account_suspended(Account.t(), AccountSuspension.t()) :: {:ok, Swoosh.Email.t()} | {:error, any()}
  def deliver_account_suspended(account, %AccountSuspension{end_time: end_time}) do
    {subject, what} =
      if end_time do
        {"Your Bezgelor account is suspended",
         "Your Bezgelor account is suspended until #{Calendar.strftime(end_time, "%Y-%m-%d %H:%M")} UTC."}
      else
        {"Your Bezgelor account is banned", "Your Bezgelor account has been permanently banned."}
      end

    new()
    |> to(account.email)
    |> from(@from_email)
    |> subject(subject)
    |> html_body(account_suspended_html(subject, what))
    |> text_body(account_suspended_text(what))
    |> Mailer.deliver()
  end

  @doc """
  Send email change verification to a new email address.

  The token encodes both the account ID and the new email address.
  """
  @spec deliver_email_change_verification(Account.t(), String.t()) :: {:ok, Swoosh.Email.t()} | {:error, any()}
  def deliver_email_change_verification(account, new_email) do
    token = email_change_token(account, new_email)
    verification_url = url("/verify-email-change/#{token}")

    email =
      new()
      |> to(new_email)
      |> from(@from_email)
      |> subject("Verify your new email address")
      |> html_body(email_change_html(new_email, verification_url))
      |> text_body(email_change_text(new_email, verification_url))

    Mailer.deliver(email)
  end

  @doc """
  The code of a change-of-address link: the account, the new address and the same keyed digest
  as a password reset code, so it stops working once used and when the password or address
  changes by other means.
  """
  @spec email_change_token(Account.t(), String.t(), keyword()) :: String.t()
  def email_change_token(%Account{} = account, new_email, opts \\ []) do
    data = {account.id, new_email, credential_stamp(account)}
    Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "email_change", data, opts)
  end

  @doc """
  Verify an email change token: signed by us, at most 24 hours old, the account's credentials
  unchanged since, and the account one that could sign in.

  Returns `{:ok, {account, new_email}}`, the account as `Accounts.change_email/3` takes it.
  """
  @spec verify_email_change_token(String.t()) ::
          {:ok, {Account.t(), String.t()}} | {:error, :token_expired | :invalid_token}
  def verify_email_change_token(token) do
    with {:ok, {account_id, new_email, stamp}}
         when is_integer(account_id) and is_binary(new_email) and is_binary(stamp) <-
           Phoenix.Token.verify(BezgelorPortalWeb.Endpoint, "email_change", token,
             max_age: @verification_token_max_age
           ),
         {:ok, account} <- unchanged_account(account_id, stamp) do
      {:ok, {account, new_email}}
    else
      {:error, :expired} -> {:error, :token_expired}
      _ -> {:error, :invalid_token}
    end
  end

  # The account of a code, if its credentials are still those of the code's digest and it
  # could sign in.
  defp unchanged_account(account_id, stamp) do
    with %Account{} = account <- Accounts.get_by_id(account_id),
         true <- Plug.Crypto.secure_compare(stamp, credential_stamp(account)),
         :ok <- Accounts.password_reset_eligibility(account) do
      {:ok, account}
    else
      _ -> :error
    end
  end

  # Generate a signed token for email verification
  defp generate_verification_token(account) do
    Phoenix.Token.sign(BezgelorPortalWeb.Endpoint, "email_verification", account.id)
  end

  # Generate URL helper
  defp url(path) do
    BezgelorPortalWeb.Endpoint.url() <> path
  end

  # The site logo for an email header: an absolute URL, since a mail client cannot resolve a
  # path. A small trimmed copy of the site logotype; the alt text shows when images are blocked.
  defp logo_url, do: url("/images/bezgelor_logotype_email.png")

  # Email templates

  defp verification_email_html(_account, url) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; line-height: 1.6; color: #333; }
        .container { max-width: 600px; margin: 0 auto; padding: 20px; }
        .header { text-align: center; padding: 20px 0; }
        .header h1 { color: #6366f1; margin: 0; }
        .content { background: #f9fafb; border-radius: 8px; padding: 30px; margin: 20px 0; }
        .button { display: inline-block; background: #6366f1; color: white; padding: 12px 30px; text-decoration: none; border-radius: 6px; font-weight: 500; }
        .button:hover { background: #4f46e5; }
        .footer { text-align: center; color: #6b7280; font-size: 14px; padding: 20px 0; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <img src="#{logo_url()}" alt="Bezgelor" width="200" style="display: block; margin: 0 auto; width: 200px; max-width: 100%; height: auto; border: 0;">
        </div>
        <div class="content">
          <h2>Welcome to Bezgelor!</h2>
          <p>Thank you for creating an account. Please verify your email address by clicking the button below:</p>
          <p style="text-align: center; margin: 30px 0;">
            <a href="#{url}" class="button">Verify Email Address</a>
          </p>
          <p>Or copy and paste this link into your browser:</p>
          <p style="word-break: break-all; color: #6366f1;">#{url}</p>
          <p><strong>This link will expire in 24 hours.</strong></p>
        </div>
        <div class="footer">
          <p>If you didn't create an account, you can safely ignore this email.</p>
          <p>&copy; Bezgelor</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp verification_email_text(_account, url) do
    """
    Welcome to Bezgelor!

    Thank you for creating an account. Please verify your email address by visiting the link below:

    #{url}

    This link will expire in 24 hours.

    If you didn't create an account, you can safely ignore this email.

    --
    Bezgelor
    """
  end

  defp password_reset_email_html(_account, url) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; line-height: 1.6; color: #333; }
        .container { max-width: 600px; margin: 0 auto; padding: 20px; }
        .header { text-align: center; padding: 20px 0; }
        .header h1 { color: #6366f1; margin: 0; }
        .content { background: #f9fafb; border-radius: 8px; padding: 30px; margin: 20px 0; }
        .button { display: inline-block; background: #6366f1; color: white; padding: 12px 30px; text-decoration: none; border-radius: 6px; font-weight: 500; }
        .footer { text-align: center; color: #6b7280; font-size: 14px; padding: 20px 0; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <img src="#{logo_url()}" alt="Bezgelor" width="200" style="display: block; margin: 0 auto; width: 200px; max-width: 100%; height: auto; border: 0;">
        </div>
        <div class="content">
          <h2>Password Reset Request</h2>
          <p>We received a request to reset your password. Click the button below to choose a new password:</p>
          <p style="text-align: center; margin: 30px 0;">
            <a href="#{url}" class="button">Reset Password</a>
          </p>
          <p>Or copy and paste this link into your browser:</p>
          <p style="word-break: break-all; color: #6366f1;">#{url}</p>
          <p><strong>This link works once and expires in 1 hour.</strong></p>
        </div>
        <div class="footer">
          <p>If you didn't request a password reset, you can safely ignore this email.</p>
          <p>&copy; Bezgelor</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp password_reset_email_text(_account, url) do
    """
    Password Reset Request

    We received a request to reset your password. Visit the link below to choose a new password:

    #{url}

    This link works once and expires in 1 hour.

    If you didn't request a password reset, you can safely ignore this email.

    --
    Bezgelor
    """
  end

  defp account_suspended_html(subject, what) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; line-height: 1.6; color: #333; }
        .container { max-width: 600px; margin: 0 auto; padding: 20px; }
        .header { text-align: center; padding: 20px 0; }
        .content { background: #f9fafb; border-radius: 8px; padding: 30px; margin: 20px 0; }
        .footer { text-align: center; color: #6b7280; font-size: 14px; padding: 20px 0; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <img src="#{logo_url()}" alt="Bezgelor" width="200" style="display: block; margin: 0 auto; width: 200px; max-width: 100%; height: auto; border: 0;">
        </div>
        <div class="content">
          <h2>#{subject}</h2>
          <p>#{what}</p>
          <p>You cannot sign in to the game or the website with it.</p>
          <p>If you have a question, write to <a href="mailto:#{Community.contact_email()}">#{Community.contact_email()}</a>.</p>
        </div>
        <div class="footer">
          <p>&copy; Bezgelor</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp account_suspended_text(what) do
    """
    #{what}

    You cannot sign in to the game or the website with it.

    If you have a question, write to #{Community.contact_email()}.

    --
    Bezgelor
    """
  end

  defp email_change_html(new_email, url) do
    """
    <!DOCTYPE html>
    <html>
    <head>
      <meta charset="UTF-8">
      <style>
        body { font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, sans-serif; line-height: 1.6; color: #333; }
        .container { max-width: 600px; margin: 0 auto; padding: 20px; }
        .header { text-align: center; padding: 20px 0; }
        .header h1 { color: #6366f1; margin: 0; }
        .content { background: #f9fafb; border-radius: 8px; padding: 30px; margin: 20px 0; }
        .button { display: inline-block; background: #6366f1; color: white; padding: 12px 30px; text-decoration: none; border-radius: 6px; font-weight: 500; }
        .footer { text-align: center; color: #6b7280; font-size: 14px; padding: 20px 0; }
      </style>
    </head>
    <body>
      <div class="container">
        <div class="header">
          <img src="#{logo_url()}" alt="Bezgelor" width="200" style="display: block; margin: 0 auto; width: 200px; max-width: 100%; height: auto; border: 0;">
        </div>
        <div class="content">
          <h2>Verify Your New Email Address</h2>
          <p>You've requested to change your email address to <strong>#{new_email}</strong>.</p>
          <p>Click the button below, then enter your account's current password to confirm the change:</p>
          <p style="text-align: center; margin: 30px 0;">
            <a href="#{url}" class="button">Confirm New Email</a>
          </p>
          <p>Or copy and paste this link into your browser:</p>
          <p style="word-break: break-all; color: #6366f1;">#{url}</p>
          <p><strong>This link will expire in 24 hours.</strong></p>
        </div>
        <div class="footer">
          <p>If you didn't request this change, you can safely ignore this email.</p>
          <p>&copy; Bezgelor</p>
        </div>
      </div>
    </body>
    </html>
    """
  end

  defp email_change_text(new_email, url) do
    """
    Verify Your New Email Address

    You've requested to change your email address to #{new_email}.

    Visit the link below, then enter your account's current password to confirm the change:

    #{url}

    This link will expire in 24 hours.

    If you didn't request this change, you can safely ignore this email.

    --
    Bezgelor
    """
  end
end
