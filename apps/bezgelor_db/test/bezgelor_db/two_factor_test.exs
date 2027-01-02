defmodule BezgelorDb.TwoFactorTest do
  use BezgelorDb.DataCase, async: false

  alias BezgelorCrypto.Totp
  alias BezgelorDb.{Accounts, Repo, TwoFactor}
  alias BezgelorDb.Schema.Account

  @now 1_760_000_000

  setup do
    {:ok, account} = Accounts.create_account("tf#{System.unique_integer([:positive])}@test.local", "password")
    secret = Totp.new_secret()
    {codes, hashes} = Totp.generate_backup_codes()
    {:ok, account} = TwoFactor.enable(account, secret, hashes)
    %{account: account, secret: secret, codes: codes}
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  test "enable stores the secret encrypted and turns 2FA on", %{account: a, secret: secret} do
    a = reload(a)
    assert TwoFactor.enabled?(a)
    refute a.totp_secret_encrypted == secret
    assert TwoFactor.secret(a) == {:ok, secret}
    assert TwoFactor.remaining_backup_codes(a) == Totp.backup_code_count()
  end

  test "enable ends the website sessions made before it", %{account: a} do
    assert %DateTime{} = reload(a).web_sessions_revoked_at
  end

  test "enable leaves 2FA that is on as it is; turned off, it can be set up anew", %{account: a, secret: s} do
    before = reload(a)
    other = Totp.new_secret()

    assert TwoFactor.enable(a, other, ["x"]) == {:error, :already_enabled}
    assert reload(a) == before

    {:ok, _} = TwoFactor.disable(before)
    refute TwoFactor.secret(reload(a)) == {:ok, s}
    assert {:ok, _} = TwoFactor.enable(a, other, ["x"])
    assert TwoFactor.secret(reload(a)) == {:ok, other}
  end

  test "2FA without a stored secret counts as off, so it can be set up", %{account: a} do
    a = reload(a) |> Ecto.Changeset.change(totp_secret_encrypted: nil) |> Repo.update!()
    refute TwoFactor.enabled?(a)
    assert {:ok, _} = TwoFactor.enable(a, Totp.new_secret(), [])
    assert TwoFactor.enabled?(reload(a))
  end

  test "a TOTP code is accepted once (replay protection)", %{account: a, secret: s} do
    code = Totp.code(s, @now)
    assert TwoFactor.verify(a, code, now: @now) == {:ok, :totp}
    assert reload(a).totp_last_step == Totp.step(@now)
    assert TwoFactor.verify(a, code, now: @now) == {:error, :invalid_code}
    # The next step's code still works
    assert TwoFactor.verify(a, Totp.code(s, @now + 30), now: @now + 30) == {:ok, :totp}
  end

  test "an older drift-window code is refused after a newer one", %{account: a, secret: s} do
    assert {:ok, :totp} = TwoFactor.verify(a, Totp.code(s, @now), now: @now)
    assert {:error, :invalid_code} = TwoFactor.verify(a, Totp.code(s, @now - 30), now: @now)
  end

  test "backup codes work once, and not when the caller disallows them", %{account: a, codes: [c1, c2 | _]} do
    assert TwoFactor.verify(a, c2, now: @now, backup: false) == {:error, :invalid_code}
    assert TwoFactor.verify(a, c1, now: @now) == {:ok, :backup}
    assert TwoFactor.verify(a, c1, now: @now) == {:error, :invalid_code}
    assert TwoFactor.remaining_backup_codes(reload(a)) == Totp.backup_code_count() - 1
  end

  test "five wrong codes lock the second factor; a right code is then refused", %{account: a, secret: s} do
    for n <- 1..(TwoFactor.max_failures() - 1) do
      assert TwoFactor.verify(a, "000000", now: @now + n) == {:error, :invalid_code}
    end

    assert TwoFactor.verify(a, "000000", now: @now + 10) == {:error, :locked}
    a2 = reload(a)
    assert TwoFactor.locked_until(a2, DateTime.from_unix!(@now + 10))

    # Locked: even the right code is refused without being checked
    assert TwoFactor.verify(a, Totp.code(s, @now + 20), now: @now + 20) == {:error, :locked}

    # After the lockout the right code works and the counter resets
    later = @now + TwoFactor.lockout_seconds() + 60
    assert TwoFactor.verify(a, Totp.code(s, later), now: later) == {:ok, :totp}
    assert reload(a).totp_failed_attempts == 0
  end

  test "guesses made at once are held to the same five", %{account: a, secret: s} do
    right = Totp.code(s, @now)
    wrong = for n <- 0..60, code = String.pad_leading("#{n}", 6, "0"), code != right, do: code

    answers =
      wrong
      |> Enum.take(40)
      |> Task.async_stream(&TwoFactor.verify(a, &1, now: @now), max_concurrency: 40)
      |> Enum.map(fn {:ok, answer} -> answer end)

    # Four wrong ones; the fifth locks, and the others are refused unread.
    assert Enum.frequencies(answers) == %{
             {:error, :invalid_code} => TwoFactor.max_failures() - 1,
             {:error, :locked} => 40 - TwoFactor.max_failures() + 1
           }

    assert TwoFactor.verify(a, right, now: @now) == {:error, :locked}
  end

  test "a success resets the failure count", %{account: a, secret: s} do
    assert {:error, :invalid_code} = TwoFactor.verify(a, "000000", now: @now)
    assert {:error, :invalid_code} = TwoFactor.verify(a, "000000", now: @now)
    assert reload(a).totp_failed_attempts == 2
    assert {:ok, :totp} = TwoFactor.verify(a, Totp.code(s, @now), now: @now)
    assert reload(a).totp_failed_attempts == 0
  end

  test "verify on an account without 2FA" do
    {:ok, plain} = Accounts.create_account("tf_off#{System.unique_integer([:positive])}@test.local", "password")
    assert TwoFactor.verify(plain, "123456") == {:error, :not_enabled}
    refute TwoFactor.enabled?(plain)
  end

  test "emits login.2fa events without secrets", %{account: a, secret: s} do
    ref = make_ref()
    me = self()

    :telemetry.attach_many(
      "tf-test-#{inspect(ref)}",
      [[:bezgelor, :login, :"2fa_succeeded"], [:bezgelor, :login, :"2fa_failed"]],
      fn event, _m, meta, _ -> send(me, {:event, event, meta}) end,
      nil
    )

    code = Totp.code(s, @now)
    TwoFactor.verify(a, code, now: @now, channel: :game, ip: {127, 0, 0, 1})
    TwoFactor.verify(a, "000000", now: @now, channel: :game)

    assert_receive {:event, [:bezgelor, :login, :"2fa_succeeded"], meta}
    assert meta.method == :totp and meta.channel == :game and meta.ip == "127.0.0.1"
    refute Enum.any?(Map.values(meta), &(&1 == code))
    assert_receive {:event, [:bezgelor, :login, :"2fa_failed"], %{reason: :invalid_code}}
    :telemetry.detach("tf-test-#{inspect(ref)}")
  end

  describe "trusted IPs" do
    test "trust, check, expire, forget", %{account: a} do
      now = DateTime.from_unix!(@now)
      refute TwoFactor.trusted_ip?(a.id, {10, 0, 0, 1}, now)
      assert {:ok, _} = TwoFactor.trust_ip(a.id, {10, 0, 0, 1}, now)
      assert TwoFactor.trusted_ip?(a.id, "10.0.0.1", DateTime.add(now, 86_400))
      refute TwoFactor.trusted_ip?(a.id, "10.0.0.2", now)
      refute TwoFactor.trusted_ip?(a.id, "10.0.0.1", DateTime.add(now, TwoFactor.trusted_ip_days() * 86_400 + 1))

      # Renewing doesn't duplicate
      assert {:ok, _} = TwoFactor.trust_ip(a.id, "10.0.0.1", now)
      assert [%{ip: "10.0.0.1"} = t] = TwoFactor.list_trusted_ips(a.id, now)
      :ok = TwoFactor.forget_trusted_ip(a.id, t.id)
      refute TwoFactor.trusted_ip?(a.id, "10.0.0.1", now)
    end

    test "admin reset turns 2FA off and forgets trusted IPs", %{account: a} do
      {:ok, _} = TwoFactor.trust_ip(a.id, "10.0.0.9")
      assert {:ok, updated} = TwoFactor.admin_reset(a, nil)
      refute TwoFactor.enabled?(updated)
      assert TwoFactor.list_trusted_ips(a.id) == []
      assert reload(a).backup_codes_hashed == nil
    end
  end
end
