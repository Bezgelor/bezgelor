defmodule BezgelorPortal.TOTP do
  @moduledoc """
  The portal's side of two-factor authentication: enrolment helpers (QR code)
  over the shared context `BezgelorDb.TwoFactor`, which the auth server uses
  for game login too (issue #21, `docs/research/2026-10-11-game-2fa.md`).

      {:ok, setup} = TOTP.generate_setup("user@example.com")
      {:ok, step} = TOTP.validate_setup_code(setup.secret, "123456")
      {codes, hashed} = TOTP.generate_backup_codes()
      {:ok, _} = TOTP.enable_totp(account, setup.secret, hashed, step)
      {:ok, :totp} = TOTP.verify_login_code(account, "654321", ip: "203.0.113.5")
  """

  alias BezgelorCrypto.Totp
  alias BezgelorDb.Schema.Account
  alias BezgelorDb.TwoFactor

  @issuer "Bezgelor"
  @backup_codes_salt "backup_codes"

  @doc """
  A new TOTP setup: `:secret` (raw), `:secret_base32` (manual entry),
  `:otpauth_uri` and `:qr_code_svg`.
  """
  @spec generate_setup(String.t()) :: {:ok, map()}
  def generate_setup(email) do
    secret = Totp.new_secret()
    otpauth_uri = Totp.otpauth_uri("#{@issuer}:#{email}", secret, @issuer)

    {:ok,
     %{
       secret: secret,
       secret_base32: Base.encode32(secret, padding: false),
       otpauth_uri: otpauth_uri,
       qr_code_svg: otpauth_uri |> EQRCode.encode() |> EQRCode.svg(width: 200)
     }}
  end

  @doc """
  Check an enrolment code against a not-yet-saved secret. Returns the code's
  time step (pass it to `enable_totp/4` so it can't be replayed).
  """
  @spec validate_setup_code(binary(), String.t()) :: {:ok, integer()} | {:error, :invalid_code}
  def validate_setup_code(secret, code) do
    case Totp.match_step(secret, code, System.os_time(:second)) do
      nil -> {:error, :invalid_code}
      step -> {:ok, step}
    end
  end

  @doc "New backup codes: `{plaintext, hashed}`."
  @spec generate_backup_codes() :: {[String.t()], [String.t()]}
  defdelegate generate_backup_codes(), to: Totp

  @doc """
  Backup codes sealed for the one page that shows them. Turning 2FA on ends every session, so the
  codes go through the sign-in that follows (`BezgelorPortalWeb.AuthController.callback/2`): in a
  form field, then in the flash, which the browser keeps in its cookie until that page.
  """
  @spec seal_backup_codes(Account.t(), [String.t()]) :: String.t()
  def seal_backup_codes(%Account{id: id}, codes),
    do: Phoenix.Token.encrypt(BezgelorPortalWeb.Endpoint, @backup_codes_salt, {id, codes})

  @doc "The codes sealed for this account in the last ten minutes, else nil."
  @spec open_backup_codes(Account.t(), term()) :: [String.t()] | nil
  def open_backup_codes(%Account{id: id}, sealed) when is_binary(sealed) do
    case Phoenix.Token.decrypt(BezgelorPortalWeb.Endpoint, @backup_codes_salt, sealed, max_age: 600) do
      {:ok, {^id, codes}} -> codes
      _ -> nil
    end
  end

  def open_backup_codes(_account, _sealed), do: nil

  @doc "Turn 2FA on; every website session of the account ends."
  @spec enable_totp(Account.t(), binary(), [String.t()], integer() | nil) ::
          {:ok, Account.t()} | {:error, :already_enabled}
  def enable_totp(account, secret, hashed_backup_codes, step \\ nil),
    do: TwoFactor.enable(account, secret, hashed_backup_codes, step)

  @doc "Turn 2FA off."
  defdelegate disable_totp(account), to: TwoFactor, as: :disable

  @doc "Whether 2FA is on."
  defdelegate enabled?(account), to: TwoFactor

  @doc "Unused backup codes left."
  defdelegate remaining_backup_codes(account), to: TwoFactor

  @doc """
  Check a TOTP or backup code for a portal action (login, disabling 2FA,
  trusting an IP for the game). Rate-limited and replay-protected by
  `BezgelorDb.TwoFactor.verify/3`.
  """
  @spec verify_login_code(Account.t(), String.t(), keyword()) :: TwoFactor.verify_result()
  def verify_login_code(account, code, opts \\ []),
    do: TwoFactor.verify(account, code, Keyword.put_new(opts, :channel, :portal))

  @doc "A user-facing message for a refused code."
  @spec error_message(atom()) :: String.t()
  def error_message(:locked),
    do: "Too many wrong codes. Two-factor verification is locked for #{div(TwoFactor.lockout_seconds(), 60)} minutes."

  def error_message(:not_enabled), do: "Two-factor authentication is not enabled on this account."
  def error_message(_), do: "Invalid code. Please try again."
end
