defmodule BezgelorDb.TwoFactor do
  @moduledoc """
  Two-factor authentication (TOTP, "2-Step Verification") for an account: one
  context for the portal's web login and the auth server's game login (issue
  #21; design `docs/research/2026-10-11-game-2fa.md`).

  - **Enrolment** (`enable/4`, `disable/1`, `regenerate_backup_codes/1`): the
    secret is encrypted with `BezgelorDb.Vault`; backup codes are stored hashed
    (`BezgelorCrypto.Totp`). Turning it on ends the account's website sessions.
  - **Verification** (`verify/3`): a 6-digit TOTP code (one 30 s step of drift
    either way) or a backup code.
    - *Replay protection:* a TOTP code is accepted only for a time step later
      than the last accepted one, with an atomic conditional UPDATE, so the
      same code can't be used twice even by two logins racing (game and web).
    - *Attempt limit:* #{5} wrong codes lock the second factor for 15 minutes,
      across the game client and the portal (the count lives on the account).
      While locked, codes aren't even checked.
  - **Trusted IPs** (`trusted_ip?/3`, `trust_ip/3`): an address that passed
    the second factor can skip it for 7 days (the client's "Remember current
    IP" checkbox; retail offered the same, "Remember current IP for 7 days").
  - **Admin reset** (`admin_reset/1`): turns 2FA off and forgets the trusted
    IPs; the portal audit-logs it.

  Nothing here logs or emits a code, a secret or a backup code.

  Events (`emit/2`) go to the game event stream (`Bezgelor.Events`) when that
  app is present, and otherwise straight to `:telemetry` under
  `[:bezgelor, :login, <event>]`: `login.2fa_required`,
  `login.2fa_succeeded`, `login.2fa_failed`, `login.2fa_locked`,
  `login.2fa_trusted_ip`, `login.2fa_enabled`, `login.2fa_disabled`,
  `login.2fa_reset`.
  """

  import Ecto.Query
  require Logger

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Repo, Vault}
  alias BezgelorDb.Schema.{Account, AccountTrustedIp}

  @max_failures 5
  @lockout_seconds 15 * 60
  @trusted_ip_days 7
  @max_trusted_ips 20

  @type verify_result ::
          {:ok, :totp | :backup}
          | {:error, :invalid_code | :locked | :not_enabled}

  @doc "Wrong codes allowed before the lockout."
  def max_failures, do: @max_failures
  @doc "Lockout length in seconds."
  def lockout_seconds, do: @lockout_seconds
  @doc "How long a trusted IP skips the code, in days."
  def trusted_ip_days, do: @trusted_ip_days

  # ---- State -------------------------------------------------------------------

  @doc "Whether the account has 2FA on."
  @spec enabled?(Account.t() | nil) :: boolean()
  def enabled?(%Account{totp_enabled_at: %DateTime{}, totp_secret_encrypted: secret}) when is_binary(secret),
    do: true

  def enabled?(_), do: false

  @doc "Remaining unused backup codes."
  @spec remaining_backup_codes(Account.t()) :: non_neg_integer()
  def remaining_backup_codes(%Account{backup_codes_hashed: codes}) when is_list(codes), do: length(codes)
  def remaining_backup_codes(_), do: 0

  @doc "The lockout end when the second factor is locked at `now`, else nil."
  @spec locked_until(Account.t(), DateTime.t()) :: DateTime.t() | nil
  def locked_until(account, now \\ DateTime.utc_now())

  def locked_until(%Account{totp_locked_until: %DateTime{} = until}, now) do
    if DateTime.compare(until, now) == :gt, do: until, else: nil
  end

  def locked_until(_, _), do: nil

  # ---- Enrolment ---------------------------------------------------------------

  @doc """
  Turn 2FA on with `secret` (raw bytes) and the hashed backup codes. The caller
  has already checked a code from the secret (`Totp.match_step/4`); `step` is
  that code's step, stored so the enrolment code can't be replayed.

  The same update ends the account's website sessions (`web_sessions_revoked_at`):
  they signed in with the password alone. The page that turned 2FA on signs its
  own browser in again.

  2FA that is on already stays as it is (`{:error, :already_enabled}`): a second
  factor is replaced by turning it off first, which needs the password and a code.
  """
  @spec enable(Account.t(), binary(), [String.t()], integer() | nil) ::
          {:ok, Account.t()} | {:error, :already_enabled}
  def enable(%Account{id: id}, secret, hashed_backup_codes, step \\ nil) do
    now = now()

    query =
      from a in Account,
        where: a.id == ^id and (is_nil(a.totp_enabled_at) or is_nil(a.totp_secret_encrypted)),
        select: a

    case Repo.update_all(query,
           set: [
             totp_secret_encrypted: Vault.encrypt!(secret),
             totp_enabled_at: now,
             backup_codes_hashed: hashed_backup_codes,
             totp_last_step: step,
             totp_failed_attempts: 0,
             totp_locked_until: nil,
             web_sessions_revoked_at: DateTime.utc_now(),
             updated_at: now
           ]
         ) do
      {1, [updated]} ->
        Logger.info("[TwoFactor] enabled", account_id: id)
        emit(:login_2fa_enabled, %{account_id: id})
        {:ok, updated}

      {0, _} ->
        {:error, :already_enabled}
    end
  end

  @doc "Turn 2FA off (the owner, after a password and code check)."
  @spec disable(Account.t()) :: {:ok, Account.t()} | {:error, Ecto.Changeset.t()}
  def disable(%Account{} = account) do
    with {:ok, updated} <- clear(account) do
      Logger.info("[TwoFactor] disabled by the owner", account_id: account.id)
      emit(:login_2fa_disabled, %{account_id: account.id})
      {:ok, updated}
    end
  end

  @doc """
  Admin reset: turn 2FA off and forget the account's trusted IPs (the player
  lost the authenticator and the backup codes). The portal writes the audit
  entry.
  """
  @spec admin_reset(Account.t(), integer() | nil) :: {:ok, Account.t()} | {:error, Ecto.Changeset.t()}
  def admin_reset(%Account{} = account, admin_id \\ nil) do
    Repo.transaction(fn ->
      Repo.delete_all(from t in AccountTrustedIp, where: t.account_id == ^account.id)

      case clear(account) do
        {:ok, updated} -> updated
        {:error, cs} -> Repo.rollback(cs)
      end
    end)
    |> tap(fn
      {:ok, _} ->
        Logger.warning("[TwoFactor] reset by an admin", account_id: account.id, admin_id: admin_id)
        emit(:login_2fa_reset, %{account_id: account.id, admin_id: admin_id})

      _ ->
        :ok
    end)
  end

  defp clear(account) do
    account
    |> Ecto.Changeset.change(%{
      totp_secret_encrypted: nil,
      totp_enabled_at: nil,
      backup_codes_hashed: nil,
      totp_last_step: nil,
      totp_failed_attempts: 0,
      totp_locked_until: nil
    })
    |> Repo.update()
  end

  @doc "New backup codes replace the old ones. Returns the plaintext codes (show once)."
  @spec regenerate_backup_codes(Account.t()) :: {:ok, [String.t()]} | {:error, term()}
  def regenerate_backup_codes(%Account{} = account) do
    {codes, hashes} = Totp.generate_backup_codes()

    case account |> Ecto.Changeset.change(backup_codes_hashed: hashes) |> Repo.update() do
      {:ok, _} ->
        Logger.info("[TwoFactor] backup codes regenerated", account_id: account.id)
        {:ok, codes}

      error ->
        error
    end
  end

  @doc "The decrypted secret."
  @spec secret(Account.t()) :: {:ok, binary()} | {:error, :not_enabled}
  def secret(%Account{totp_secret_encrypted: enc}) when is_binary(enc), do: {:ok, Vault.decrypt!(enc)}
  def secret(_), do: {:error, :not_enabled}

  # ---- Verification ------------------------------------------------------------

  @doc """
  Check a second-factor code for the account.

  Options:
  - `:backup` (default true): also accept a backup code (the portal). The
    game client's keypad only enters six digits, so the auth server passes
    false.
  - `:now` (unix seconds, default the system time): for tests.
  - `:channel` (`:game` or `:portal`) and `:ip`: for logs and events.

  Emits `login.2fa_succeeded` (with `method`), `login.2fa_failed` or
  `login.2fa_locked`.
  """
  @spec verify(Account.t(), term(), keyword()) :: verify_result()
  def verify(%Account{} = account, code, opts \\ []) do
    now_unix = Keyword.get_lazy(opts, :now, fn -> System.os_time(:second) end)
    now = DateTime.from_unix!(now_unix)
    # Fresh row: the lockout and last step may have moved since the caller loaded it.
    account = Repo.get(Account, account.id) || account
    meta = %{account_id: account.id, channel: Keyword.get(opts, :channel), ip: ip_string(opts[:ip])}

    with true <- enabled?(account),
         {:ok, attempt} <- take_attempt(account, now) do
      {:ok, secret} = secret(account)

      case accept(account, secret, code, now_unix, Keyword.get(opts, :backup, true)) do
        {:ok, method} ->
          Logger.info("[TwoFactor] code accepted (#{method})", account_id: account.id, channel: meta.channel)
          emit(:login_2fa_succeeded, Map.put(meta, :method, method))
          {:ok, method}

        :error ->
          failed(account, attempt, meta)
      end
    else
      false ->
        {:error, :not_enabled}

      :locked ->
        Logger.warning("[TwoFactor] code refused: locked", account_id: account.id, channel: meta.channel)
        emit(:login_2fa_failed, Map.put(meta, :reason, :locked))
        {:error, :locked}
    end
  end

  # Counts the attempt before its code is looked at, in one conditional UPDATE, so that of any
  # number of guesses made at once only @max_failures are judged. The last of them sets the lock
  # (and starts the count again for when it ends); an accepted code clears both.
  defp take_attempt(account, now) do
    until = now |> DateTime.add(@lockout_seconds, :second) |> DateTime.truncate(:second)

    query =
      from a in Account,
        where: a.id == ^account.id and (is_nil(a.totp_locked_until) or a.totp_locked_until <= ^now),
        update: [
          set: [
            totp_failed_attempts:
              fragment("CASE WHEN ? + 1 >= ? THEN 0 ELSE ? + 1 END", a.totp_failed_attempts, ^@max_failures, a.totp_failed_attempts),
            totp_locked_until:
              fragment("CASE WHEN ? + 1 >= ? THEN ? END", a.totp_failed_attempts, ^@max_failures, type(^until, :utc_datetime))
          ]
        ],
        select: a.totp_failed_attempts

    case Repo.update_all(query, []) do
      {1, [0]} -> {:ok, @max_failures}
      {1, [attempt]} -> {:ok, attempt}
      {0, _} -> :locked
    end
  end

  defp accept(account, secret, code, now_unix, backup?) do
    case Totp.match_step(secret, code, now_unix, account.totp_last_step) do
      nil -> if backup?, do: accept_backup(account, code), else: :error
      step -> accept_step(account, step)
    end
  end

  # Atomic: only one login can consume a step, and never an earlier one.
  defp accept_step(account, step) do
    {count, _} =
      from(a in Account,
        where: a.id == ^account.id and (is_nil(a.totp_last_step) or a.totp_last_step < ^step)
      )
      |> Repo.update_all(set: [totp_last_step: step, totp_failed_attempts: 0, totp_locked_until: nil])

    if count == 1, do: {:ok, :totp}, else: :error
  end

  defp accept_backup(account, code) do
    old = account.backup_codes_hashed || []

    with true <- is_binary(code),
         {:ok, remaining} <- Totp.verify_backup_code(code, old),
         {1, _} <-
           from(a in Account, where: a.id == ^account.id and a.backup_codes_hashed == ^old)
           |> Repo.update_all(set: [backup_codes_hashed: remaining, totp_failed_attempts: 0, totp_locked_until: nil]) do
      {:ok, :backup}
    else
      _ -> :error
    end
  end

  defp failed(account, @max_failures, meta) do
    Logger.warning("[TwoFactor] #{@max_failures} wrong codes: locked for #{@lockout_seconds} s",
      account_id: account.id,
      channel: meta.channel,
      ip: meta.ip
    )

    emit(:login_2fa_locked, Map.merge(meta, %{attempts: @max_failures, lockout_s: @lockout_seconds}))
    {:error, :locked}
  end

  defp failed(account, attempt, meta) do
    Logger.warning("[TwoFactor] wrong code (#{attempt}/#{@max_failures})",
      account_id: account.id,
      channel: meta.channel,
      ip: meta.ip
    )

    emit(:login_2fa_failed, Map.merge(meta, %{reason: :invalid_code, attempts: attempt}))
    {:error, :invalid_code}
  end

  # ---- Trusted IPs -------------------------------------------------------------

  @doc """
  Whether `ip` may skip the code for this account at `now`. Touches
  `last_used_at` on a hit.
  """
  @spec trusted_ip?(integer(), term(), DateTime.t()) :: boolean()
  def trusted_ip?(account_id, ip, now \\ DateTime.utc_now()) do
    case ip_string(ip) do
      nil ->
        false

      ip ->
        {count, _} =
          from(t in AccountTrustedIp,
            where: t.account_id == ^account_id and t.ip == ^ip and t.expires_at > ^now
          )
          |> Repo.update_all(set: [last_used_at: DateTime.truncate(now, :second)])

        count > 0
    end
  end

  @doc """
  Trust `ip` for #{@trusted_ip_days} days from `now` (renewing it if already
  trusted). Keeps at most #{@max_trusted_ips} addresses per account, dropping
  the oldest.
  """
  @spec trust_ip(integer(), term(), DateTime.t()) :: {:ok, AccountTrustedIp.t()} | {:error, term()}
  def trust_ip(account_id, ip, now \\ DateTime.utc_now()) do
    case ip_string(ip) do
      nil ->
        {:error, :invalid_ip}

      ip ->
        now = DateTime.truncate(now, :second)
        expires = DateTime.add(now, @trusted_ip_days * 86_400, :second)

        result =
          %AccountTrustedIp{account_id: account_id, ip: ip, expires_at: expires, last_used_at: now}
          |> Repo.insert(
            on_conflict: [set: [expires_at: expires, last_used_at: now, updated_at: now]],
            conflict_target: [:account_id, :ip]
          )

        prune_trusted_ips(account_id, now)
        Logger.info("[TwoFactor] trusted IP #{ip} for #{@trusted_ip_days} days", account_id: account_id)
        result
    end
  end

  @doc "The account's unexpired trusted IPs, newest first."
  @spec list_trusted_ips(integer(), DateTime.t()) :: [AccountTrustedIp.t()]
  def list_trusted_ips(account_id, now \\ DateTime.utc_now()) do
    from(t in AccountTrustedIp,
      where: t.account_id == ^account_id and t.expires_at > ^now,
      order_by: [desc: t.updated_at, desc: t.id]
    )
    |> Repo.all()
  end

  @doc "Forget one trusted IP (by id) of the account."
  @spec forget_trusted_ip(integer(), integer()) :: :ok
  def forget_trusted_ip(account_id, id) do
    Repo.delete_all(from t in AccountTrustedIp, where: t.account_id == ^account_id and t.id == ^id)
    Logger.info("[TwoFactor] trusted IP forgotten", account_id: account_id)
    :ok
  end

  @doc "Forget a trusted address (by IP string) of the account."
  @spec forget_trusted_ip_address(integer(), term()) :: :ok
  def forget_trusted_ip_address(account_id, ip) do
    ip = ip_string(ip)
    Repo.delete_all(from t in AccountTrustedIp, where: t.account_id == ^account_id and t.ip == ^ip)
    :ok
  end

  defp prune_trusted_ips(account_id, now) do
    Repo.delete_all(from t in AccountTrustedIp, where: t.account_id == ^account_id and t.expires_at <= ^now)

    keep =
      from(t in AccountTrustedIp,
        where: t.account_id == ^account_id,
        order_by: [desc: t.updated_at, desc: t.id],
        limit: @max_trusted_ips,
        select: t.id
      )

    Repo.delete_all(from t in AccountTrustedIp, where: t.account_id == ^account_id and t.id not in subquery(keep))
  end

  # ---- Helpers -----------------------------------------------------------------

  @doc "An IP tuple or string as a string (nil when neither)."
  @spec ip_string(term()) :: String.t() | nil
  def ip_string(ip) when is_tuple(ip) do
    case :inet.ntoa(ip) do
      {:error, _} -> nil
      chars -> List.to_string(chars)
    end
  end

  def ip_string(ip) when is_binary(ip) and ip != "", do: ip
  def ip_string(_), do: nil

  @doc """
  Emit a `login.2fa_*` event: through the game event stream when it is
  loaded (it fires the telemetry itself), else `:telemetry` directly
  (`[:bezgelor, :login, :"2fa_..."]`).
  """
  @telemetry_names %{
    login_2fa_required: [:bezgelor, :login, :"2fa_required"],
    login_2fa_succeeded: [:bezgelor, :login, :"2fa_succeeded"],
    login_2fa_failed: [:bezgelor, :login, :"2fa_failed"],
    login_2fa_locked: [:bezgelor, :login, :"2fa_locked"],
    login_2fa_trusted_ip: [:bezgelor, :login, :"2fa_trusted_ip"],
    login_2fa_enabled: [:bezgelor, :login, :"2fa_enabled"],
    login_2fa_disabled: [:bezgelor, :login, :"2fa_disabled"],
    login_2fa_reset: [:bezgelor, :login, :"2fa_reset"]
  }

  @spec emit(atom(), map()) :: :ok
  def emit(name, attrs) do
    attrs = attrs |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()

    if Code.ensure_loaded?(Bezgelor.Events) and function_exported?(Bezgelor.Events, :emit, 2) do
      apply(Bezgelor.Events, :emit, [name, attrs])
    else
      case Map.fetch(@telemetry_names, name) do
        {:ok, event} -> :telemetry.execute(event, %{count: 1}, attrs)
        :error -> :ok
      end
    end

    :ok
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
