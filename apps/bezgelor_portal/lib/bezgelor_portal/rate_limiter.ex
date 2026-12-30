defmodule BezgelorPortal.RateLimiter do
  @moduledoc """
  Rate limiting for portal actions using Hammer.

  Provides rate limiting for security-sensitive operations:
  - Registration: 20 valid sign-ups per hour per IP, then 120 per hour site-wide
  - Login: 10 attempts per 15 minutes per IP
  - Password attempts at one account (sign-in, and the signed-in pages that ask for the
    password): 5 per 15 minutes per client; after 20 from all clients, 1 per client
  - Password reset: 3 attempts per hour per email, 10 per hour per IP
  - Password on the change-of-address page: 5 attempts per 15 minutes per account
  - Crash reports (Plugs.CrashReport): 10 older reports deleted per hour per IP to make
    room in a full store, and 10 bug reports per hour per IP for crashes without an open one
  - Signing in to another site (OidcController): 60 requests per 15 minutes per visitor's IP,
    20 sign-ins and 3 mails to confirm the address per 15 minutes per account, and 20 wrong client passwords per 15 minutes per IP; a right one is never counted or refused

  "IP" is `BezgelorPortalWeb.ClientIp.rate_limit_key/2`: an IPv4 address or an IPv6 /64.

  ## Usage

      case RateLimiter.check_registration(client_ip) do
        :ok -> # proceed with registration
        {:error, :rate_limited} -> # show error
      end
  """

  @registration_limit 20
  @registration_window_ms 60_000 * 60  # 1 hour

  @login_limit 10
  @login_window_ms 60_000 * 15  # 15 minutes

  # Password attempts at one account, in the same window: per client, and from all clients
  # together before each client is down to one.
  @guess_limit 5
  @guess_all_limit 20
  # The longest address a mail system takes; a longer one is nobody's.
  @max_email_bytes 254

  @password_reset_limit 3
  @password_reset_window_ms 60_000 * 60  # 1 hour
  @password_reset_ip_limit 10

  @email_change_limit 5
  # 15 minutes
  @email_change_window_ms 60_000 * 15

  @doc """
  Check if a valid sign-up form is allowed for the given IP.

  Allows #{@registration_limit} valid submissions per hour per IPv4 address or IPv6 /64.
  """
  @spec check_registration(String.t()) :: :ok | {:error, :rate_limited}
  def check_registration(ip) when is_binary(ip) do
    {limit, window_ms} = configured(:signup, {@registration_limit, @registration_window_ms})
    check_rate("registration:#{ip}", limit, window_ms)
  end

  @doc """
  Check the site-wide cap on sign-ups: 120 per hour from all addresses together
  (`config :bezgelor_portal, :rate_limits, signup_global: {limit, window_ms}`, env
  `SIGNUP_LIMIT_PER_HOUR`). Only valid forms within the address limit count. A submission
  with an email already in use counts in the same way as one with a new email.
  """
  @spec check_registration_global() :: :ok | {:error, :rate_limited}
  def check_registration_global do
    {limit, window_ms} = configured(:signup_global, {120, 60_000 * 60})
    check_rate("registration:all", limit, window_ms)
  end

  @oidc_authorize_limit 60
  @oidc_sign_in_limit 20
  @oidc_mail_limit 3
  @oidc_client_limit 20
  # 15 minutes
  @oidc_window_ms 60_000 * 15

  @doc "Check if another site's sign-in request is allowed for the given IP."
  @spec check_oidc_authorize(String.t()) :: :ok | {:error, :rate_limited}
  def check_oidc_authorize(ip) when is_binary(ip),
    do: check_rate("oidc_authorize:#{ip}", @oidc_authorize_limit, @oidc_window_ms)

  @doc "Check if the account may sign in to another site once more: counted for each code issued."
  @spec check_oidc_sign_in(integer()) :: :ok | {:error, :rate_limited}
  def check_oidc_sign_in(account_id) when is_integer(account_id),
    do: check_rate("oidc_sign_in:#{account_id}", @oidc_sign_in_limit, @oidc_window_ms)

  @doc "Check if the account may get one more mail to confirm its address for another site."
  @spec check_oidc_mail(integer()) :: :ok | {:error, :rate_limited}
  def check_oidc_mail(account_id) when is_integer(account_id),
    do: check_rate("oidc_mail:#{account_id}", @oidc_mail_limit, @oidc_window_ms)

  @doc """
  Count a wrong client password at the token endpoint for the given IP. Only failures are counted:
  all of the site's exchanges come from its one server, and a limit on those would shut out
  everyone signing in there.
  """
  @spec count_oidc_client_failure(String.t()) :: :ok | {:error, :rate_limited}
  def count_oidc_client_failure(ip) when is_binary(ip),
    do: check_rate("oidc_client:#{ip}", @oidc_client_limit, @oidc_window_ms)

  @doc """
  Check if a login attempt is allowed for the given IP.

  Allows #{@login_limit} login attempts per 15 minutes per IP address.
  """
  @spec check_login(String.t()) :: :ok | {:error, :rate_limited}
  def check_login(ip) when is_binary(ip) do
    check_rate("login:#{ip}", @login_limit, @login_window_ms)
  end

  @doc """
  Check if a password may be tried to sign in to `email` from `ip`.

  The client's own limit (`check_login/1`) comes first, so a refused client uses up nothing
  of the address's. A client gets #{@guess_limit} tries at an address per 15 minutes. Once all
  clients together have made #{@guess_all_limit}, each gets one: guessing slows down, and the
  owner, who comes from elsewhere with the right password, is never shut out. The same for
  an address that has no account.
  """
  @spec check_sign_in(String.t(), String.t()) :: :ok | {:error, :rate_limited}
  def check_sign_in(email, ip) when is_binary(email) and is_binary(ip) do
    source = source(ip)

    with :ok <- check_login(source),
         do: check_guess("sign_in", address(email), source)
  end

  @doc "After a right password: the client's count at this address starts again."
  @spec clear_sign_in(String.t(), String.t()) :: :ok
  def clear_sign_in(email, ip), do: clear_guess("sign_in", address(email), source(ip))

  @doc """
  Check if a signed-in page may check the account's password for `ip`: the same limits per
  account as `check_sign_in/2`, counted apart from signing in.
  """
  @spec check_account_password(integer(), String.t()) :: :ok | {:error, :rate_limited}
  def check_account_password(account_id, ip) when is_integer(account_id) and is_binary(ip),
    do: check_guess("account_password", account_id, source(ip))

  @doc "After a right password on a signed-in page."
  @spec clear_account_password(integer(), String.t()) :: :ok
  def clear_account_password(account_id, ip),
    do: clear_guess("account_password", account_id, source(ip))

  @doc """
  Check if a password reset request is allowed for the given email.

  Allows #{@password_reset_limit} password reset requests per hour per email.
  """
  @spec check_password_reset(String.t()) :: :ok | {:error, :rate_limited}
  def check_password_reset(email) when is_binary(email) do
    check_rate("password_reset:#{String.downcase(email)}", @password_reset_limit, @password_reset_window_ms)
  end

  @doc """
  Check if a password reset request is allowed for the given client IP.

  Allows #{@password_reset_ip_limit} password reset requests per hour per IP address.
  """
  @spec check_password_reset_ip(String.t()) :: :ok | {:error, :rate_limited}
  def check_password_reset_ip(ip) when is_binary(ip) do
    check_rate("password_reset_ip:#{ip}", @password_reset_ip_limit, @password_reset_window_ms)
  end

  @doc """
  Check if a password may be tried on the page that confirms a new email address.

  Allows #{@email_change_limit} attempts per 15 minutes per account.
  """
  @spec check_email_change_password(integer()) :: :ok | {:error, :rate_limited}
  def check_email_change_password(account_id) when is_integer(account_id) do
    check_rate("email_change:#{account_id}", @email_change_limit, @email_change_window_ms)
  end

  @doc """
  Check if a player may download their activity export again (`/activity/export/...`):
  `per_hour` downloads per hour per account (`EventStreamExportController.player_limits/0`).
  """
  @spec check_activity_export(integer(), pos_integer()) :: :ok | {:error, :rate_limited}
  def check_activity_export(account_id, per_hour) when is_integer(account_id) and is_integer(per_hour) do
    check_rate("activity_export:#{account_id}", per_hour, 60_000 * 60)
  end

  # A crash that a player runs into again and again is a few reports an hour.
  @crash_limit 10
  @crash_window_ms 60_000 * 60

  @doc """
  Check if `reports` older crash reports may go for one from the given IP in a full store
  (`BezgelorPortal.CrashReportRetention.keep/3`).

  Allows #{@crash_limit} per hour per IP address. What it refuses is not counted. One call at a time: the caller holds
  the store's lock.
  """
  @spec check_crash_room(String.t(), pos_integer()) :: :ok | {:error, :rate_limited}
  def check_crash_room(ip, reports) when is_binary(ip) and is_integer(reports) do
    bucket = "crash_room:#{ip}"

    with {:ok, {_count, left, _, _, _}} when left >= reports <-
           Hammer.inspect_bucket(bucket, @crash_window_ms, @crash_limit),
         {:allow, _count} <- Hammer.check_rate_inc(bucket, @crash_window_ms, @crash_limit, reports) do
      :ok
    else
      _ -> {:error, :rate_limited}
    end
  end

  @doc """
  Check if a crash report from the given IP may file a new bug report, for a crash that has no open one.

  Allows #{@crash_limit} per hour per IP address.
  """
  @spec check_new_crash(String.t()) :: :ok | {:error, :rate_limited}
  def check_new_crash(ip) when is_binary(ip), do: check_rate("crash_new:#{ip}", @crash_limit, @crash_window_ms)

  @doc """
  Check if an email verification resend is allowed for the given email.

  Uses same limits as password reset.
  """
  @spec check_verification_resend(String.t()) :: :ok | {:error, :rate_limited}
  def check_verification_resend(email) when is_binary(email) do
    check_rate("verification_resend:#{String.downcase(email)}", @password_reset_limit, @password_reset_window_ms)
  end

  defp check_guess(kind, who, source) do
    case Hammer.check_rate("#{kind}:#{who}:#{source}", @login_window_ms, @guess_limit) do
      {:allow, tries} ->
        case check_rate("#{kind}_all:#{who}", @guess_all_limit, @login_window_ms) do
          :ok -> :ok
          {:error, :rate_limited} when tries == 1 -> :ok
          refused -> refused
        end

      {:deny, _limit} ->
        {:error, :rate_limited}
    end
  end

  defp clear_guess(kind, who, source) do
    {:ok, _count} = Hammer.delete_buckets("#{kind}:#{who}:#{source}")
    :ok
  end

  defp address(email) when byte_size(email) > @max_email_bytes, do: ""
  defp address(email), do: email |> String.trim() |> String.downcase()

  # One IPv6 customer has a whole /64 of addresses to send from: count its network. An
  # IPv4 address written as IPv6 stays itself.
  defp source(ip) do
    case :inet.parse_address(String.to_charlist(ip)) do
      {:ok, {0, 0, 0, 0, 0, 0xFFFF, _, _}} -> ip
      {:ok, {a, b, c, d, _, _, _, _}} -> "#{:inet.ntoa({a, b, c, d, 0, 0, 0, 0})}/64"
      _ -> ip
    end
  end

  # A limit set in config, or its default.
  defp configured(name, default),
    do: Keyword.get(Application.get_env(:bezgelor_portal, :rate_limits, []), name, default)

  defp check_rate(key, limit, window_ms) do
    case Hammer.check_rate(key, window_ms, limit) do
      {:allow, _count} -> :ok
      {:deny, _limit} -> {:error, :rate_limited}
    end
  end
end
