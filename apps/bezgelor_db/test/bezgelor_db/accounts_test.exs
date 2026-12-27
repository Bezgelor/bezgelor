defmodule BezgelorDb.AccountsTest do
  use BezgelorDb.DataCase
  import Ecto.Query, only: [from: 2]
  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.Account

  describe "get_by_email/1" do
    test "returns nil when account does not exist" do
      assert Accounts.get_by_email("nonexistent@test.com") == nil
    end

    test "finds account by email (case insensitive)" do
      email = "test#{System.unique_integer([:positive])}@example.com"
      {:ok, account} = create_test_account(email)

      # Should find with exact case
      found = Accounts.get_by_email(email)
      assert found.id == account.id

      # Should find with uppercase
      found_upper = Accounts.get_by_email(String.upcase(email))
      assert found_upper.id == account.id
    end
  end

  describe "get_by_token/2" do
    test "returns nil when token doesn't match" do
      email = "token_test#{System.unique_integer([:positive])}@example.com"
      {:ok, _account} = create_test_account(email)

      assert Accounts.get_by_token(email, "wrong_token") == nil
    end

    test "finds account by email and token" do
      email = "token_test2#{System.unique_integer([:positive])}@example.com"
      token = "test_game_token_#{System.unique_integer()}"
      {:ok, account} = create_test_account(email)
      {:ok, account} = Accounts.update_game_token(account, token)

      found = Accounts.get_by_token(email, token)
      assert found.id == account.id
      assert found.game_token == token
    end
  end

  describe "update_game_token/2" do
    test "updates account game token" do
      email = "game_token_test#{System.unique_integer([:positive])}@example.com"
      {:ok, account} = create_test_account(email)

      token = "new_game_token_#{System.unique_integer()}"
      {:ok, updated} = Accounts.update_game_token(account, token)

      assert updated.game_token == token
    end
  end

  describe "consume_game_token/3 (issue #105)" do
    setup do
      email = "consume#{System.unique_integer([:positive])}@example.com"
      {:ok, account} = create_test_account(email)
      token = "TOKEN#{System.unique_integer([:positive])}"
      {:ok, account} = Accounts.update_game_token(account, token)
      %{email: email, token: token, account: account}
    end

    test "update_game_token stamps the issue time", %{account: account} do
      assert %DateTime{} = account.game_token_issued_at
      assert DateTime.diff(DateTime.utc_now(), account.game_token_issued_at) < 5
    end

    test "accepts a fresh token once and clears it", %{email: email, token: token, account: account} do
      assert {:ok, redeemed} = Accounts.consume_game_token(email, token)
      assert redeemed.id == account.id

      reloaded = Repo.get!(Account, account.id)
      assert reloaded.game_token == nil
      assert reloaded.game_token_issued_at == nil

      assert {:error, :invalid_token} = Accounts.consume_game_token(email, token)
    end

    test "the email is case-insensitive", %{email: email, token: token} do
      assert {:ok, _} = Accounts.consume_game_token(String.upcase(email), token)
    end

    test "a token past its lifetime is refused and spent", %{email: email, token: token, account: account} do
      later = DateTime.add(DateTime.utc_now(), 121, :second)
      assert {:error, :token_expired} = Accounts.consume_game_token(email, token, now: later)
      assert Repo.get!(Account, account.id).game_token == nil
      # not retried successfully afterwards, even with the clock back
      assert {:error, :invalid_token} = Accounts.consume_game_token(email, token)
    end

    test "the lifetime is configurable per call and just inside it is accepted", %{email: email, token: token} do
      almost = DateTime.add(DateTime.utc_now(), 119, :second)
      assert {:ok, _} = Accounts.consume_game_token(email, token, now: almost)
    end

    test "a wrong token is refused and leaves the real one alone", %{email: email, token: token, account: account} do
      assert {:error, :invalid_token} = Accounts.consume_game_token(email, "WRONG")
      assert Repo.get!(Account, account.id).game_token == token
      assert {:ok, _} = Accounts.consume_game_token(email, token)
    end

    test "a token without an issue time (issued before the migration) is refused", %{email: email, token: token, account: account} do
      account |> Ecto.Changeset.change(game_token_issued_at: nil) |> Repo.update!()
      assert {:error, :token_expired} = Accounts.consume_game_token(email, token)
    end

    test "two concurrent redemptions: exactly one wins", %{email: email, token: token} do
      parent = self()

      results =
        for _ <- 1..8 do
          Task.async(fn ->
            Process.put(:"$callers", [parent])
            Accounts.consume_game_token(email, token)
          end)
        end
        |> Task.await_many()

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    end

    test "a new token replaces the old one", %{email: email, token: token, account: account} do
      {:ok, _} = Accounts.update_game_token(account, "NEWER")
      assert {:error, :invalid_token} = Accounts.consume_game_token(email, token)
      assert {:ok, _} = Accounts.consume_game_token(email, "NEWER")
    end
  end

  describe "update_session_key/2" do
    test "updates account session key" do
      email = "session_test#{System.unique_integer([:positive])}@example.com"
      {:ok, account} = create_test_account(email)

      key = "session_key_#{System.unique_integer()}"
      {:ok, updated} = Accounts.update_session_key(account, key)

      assert updated.session_key == key
    end
  end

  describe "matching_password/2" do
    defp account_with_password(password) do
      email = "match#{System.unique_integer([:positive])}@example.com"
      {salt, verifier} = BezgelorCrypto.Password.generate_salt_and_verifier(email, password)

      %Account{}
      |> Account.changeset(%{email: email, salt: salt, verifier: verifier})
      |> Repo.insert!()
    end

    test "the full entry matches" do
      account = account_with_password("abc12345")
      assert Accounts.matching_password(account, "abc12345") == {:ok, "abc12345"}
    end

    test "only the first 16 characters match a long entry" do
      account = account_with_password("Aa1bcdefghijklmn")
      entry = "Aa1bcdefghijklmnopqrst"
      assert Accounts.matching_password(account, entry) == {:ok, "Aa1bcdefghijklmn"}
    end

    test "neither the full entry nor its first 16 match" do
      account = account_with_password("Aa1bcdefghijklmn")
      assert Accounts.matching_password(account, "Aa1bcdefghijklmXopqrst") == :error
    end

    test "a stored old password longer than 16 still matches by its full entry" do
      old = "Aa1bcdefghijklmnopqrst"
      account = account_with_password(old)
      assert Accounts.matching_password(account, old) == {:ok, old}
      assert Accounts.matching_password(account, old <> "more") == :error
    end

    test "an entry of exactly 16 characters matches or is refused" do
      account = account_with_password("Aa1bcdefghijklmn")
      assert Accounts.matching_password(account, "Aa1bcdefghijklmn") == {:ok, "Aa1bcdefghijklmn"}
      assert Accounts.matching_password(account, "Aa1bcdefghijklmX") == :error
    end

    test "an entry of 15 characters matches or is refused" do
      account = account_with_password("Aa1bcdefghijklm")
      assert Accounts.matching_password(account, "Aa1bcdefghijklm") == {:ok, "Aa1bcdefghijklm"}
      assert Accounts.matching_password(account, "Aa1bcdefghijklX") == :error
    end

    test "the part the client's box holds is counted in UTF-16 units" do
      kept = "Aa1bcde" <> String.duplicate("\u{1F600}", 4)
      # 15 units, and the next emoji would need two more
      account = account_with_password(kept)
      entry = kept <> "\u{1F600}f"
      assert Accounts.matching_password(account, entry) == {:ok, kept}
    end
  end

  describe "client_password/1" do
    test "keeps up to 16 UTF-16 units and cuts no character in half" do
      assert Accounts.client_password("") == ""
      assert Accounts.client_password("Aa1bcdefghijklmn") == "Aa1bcdefghijklmn"
      assert Accounts.client_password("Aa1bcdefghijklmno") == "Aa1bcdefghijklmn"
      assert Accounts.client_password(String.duplicate("\u{E4}", 17)) == String.duplicate("\u{E4}", 16)
      assert Accounts.client_password(String.duplicate("\u{1F600}", 8)) == String.duplicate("\u{1F600}", 8)
      assert Accounts.client_password(String.duplicate("\u{1F600}", 9)) == String.duplicate("\u{1F600}", 8)
      assert Accounts.client_password("a" <> String.duplicate("\u{1F600}", 8)) == "a" <> String.duplicate("\u{1F600}", 7)
      # An umlaut written as a letter and a mark is two units
      assert Accounts.client_password(String.duplicate("a\u{308}", 9)) == String.duplicate("a\u{308}", 8)
    end
  end

  describe "create_account/2" do
    test "creates account with salt and verifier" do
      email = "new#{System.unique_integer([:positive])}@example.com"
      password = "test_password123"

      {:ok, account} = Accounts.create_account(email, password)

      assert account.email == String.downcase(email)
      assert account.salt != nil
      assert account.verifier != nil
      assert String.length(account.salt) == 32  # 16 bytes hex encoded
    end

    test "fails with duplicate email" do
      email = "dup#{System.unique_integer([:positive])}@example.com"

      {:ok, _} = Accounts.create_account(email, "pass1")
      {:error, changeset} = Accounts.create_account(email, "pass2")

      assert changeset.errors[:email] != nil
    end

    # Administrative, test and bot accounts must be able to sign in, and signing in needs a
    # verified email.
    test "makes an account whose email is verified" do
      {:ok, account} = Accounts.create_account("v#{System.unique_integer([:positive])}@example.com", "password")
      assert Accounts.email_verified?(account)
      assert Accounts.check_email_verified(account) == :ok
      assert %DateTime{microsecond: {0, 0}} = account.email_verified_at
      assert Accounts.email_verified?(Accounts.get_by_id(account.id))
    end

    test "the DataCase fixture makes a verified account" do
      assert Accounts.email_verified?(create_account("fixture"))
    end
  end

  describe "password length (the game client's login box takes 16)" do
    test "register_account/2 refuses a password over 16 or under 8, with the error on :password" do
      email = "len#{System.unique_integer([:positive])}@example.com"

      assert {:error, %Ecto.Changeset{errors: [password: {msg, _}]}} =
               Accounts.register_account(email, String.duplicate("a", 17))

      assert msg =~ "at most 16 characters"

      assert {:error, %Ecto.Changeset{errors: [password: {short, _}]}} = Accounts.register_account(email, "short")
      assert short =~ "at least 8 characters"
      assert Accounts.get_by_email(email) == nil

      assert {:ok, _} = Accounts.register_account(email, String.duplicate("a", 16))
    end

    test "update_password/2 refuses a password over 16 and keeps the old one" do
      account = create_account("lenupd")
      assert {:error, %Ecto.Changeset{errors: [password: {msg, _}]}} = Accounts.update_password(account, String.duplicate("b", 20))
      assert msg =~ "at most 16 characters"
      assert {:ok, updated} = Accounts.update_password(account, String.duplicate("b", 16))
      assert updated.verifier != account.verifier
    end
  end

  describe "email verification" do
    test "register_account/2 (website sign-up) leaves the email unverified until verify_email/1" do
      {:ok, account} = Accounts.register_account("r#{System.unique_integer([:positive])}@example.com", "password")
      refute Accounts.email_verified?(account)
      assert Accounts.check_email_verified(account) == {:error, :email_not_verified}

      {:ok, verified} = Accounts.verify_email(account)
      assert Accounts.check_email_verified(verified) == :ok
    end

    # The new address was confirmed by the link sent to it; clearing the date would lock the
    # player out.
    test "a confirmed email change keeps the account verified" do
      {:ok, account} = Accounts.create_account("old#{System.unique_integer([:positive])}@example.com", "password")
      new_email = "New#{System.unique_integer([:positive])}@example.com"
      {:ok, changed} = Accounts.change_email(account, new_email, "password")
      assert changed.email == String.downcase(new_email)
      assert Accounts.email_verified?(Accounts.get_by_id(account.id))
    end
  end

  # The migration that grandfathers accounts made before verification was required
  # (priv/repo/migrations/20261129090000_grandfather_email_verification.exs).
  describe "grandfather migration" do
    @migration Path.expand("../../priv/repo/migrations/20261129090000_grandfather_email_verification.exs", __DIR__)

    defp migration do
      mod = BezgelorDb.Repo.Migrations.GrandfatherEmailVerification
      unless Code.ensure_loaded?(mod), do: Code.require_file(@migration)
      mod
    end

    test "sets a NULL date to now (UTC, whole seconds) and leaves a set date alone" do
      {:ok, pending} = Accounts.register_account("g#{System.unique_integer([:positive])}@example.com", "password")
      {:ok, done} = Accounts.register_account("d#{System.unique_integer([:positive])}@example.com", "password")
      earlier = ~U[2026-01-02 03:04:05Z]
      {:ok, done} = done |> Ecto.Changeset.change(email_verified_at: earlier) |> Repo.update()
      assert pending.email_verified_at == nil

      # (The database's now() is the start of the transaction, here the test's own, which began before this line.)
      %{rows: [[began]]} = Repo.query!("SELECT date_trunc('second', now() AT TIME ZONE 'utc')")
      count = migration().grandfather(Repo)

      assert count >= 1
      stamped = Accounts.get_by_id(pending.id).email_verified_at
      assert %DateTime{microsecond: {0, 0}} = stamped
      assert DateTime.to_naive(stamped) == NaiveDateTime.truncate(began, :second)
      assert abs(DateTime.diff(stamped, DateTime.utc_now())) < 60
      assert Accounts.get_by_id(done.id).email_verified_at == earlier

      # Running it again changes nothing.
      assert migration().grandfather(Repo) == 0
      assert Accounts.get_by_id(pending.id).email_verified_at == stamped
    end
  end

  describe "email_confirmed?/1" do
    # The grandfather migration as it ran on some server: done at @ran, begun 3 seconds before.
    @ran ~U[2026-11-30 12:00:05Z]
    @stamped ~U[2026-11-30 12:00:02Z]

    setup do
      {1, _} =
        Repo.update_all(from(m in "schema_migrations", where: m.version == 20_261_129_090_000),
          set: [inserted_at: DateTime.to_naive(@ran)]
        )

      :ok
    end

    defp dated(made, verified) do
      {:ok, account} =
        Accounts.create_account("c#{System.unique_integer([:positive])}@example.com", "password1")

      Repo.get!(Account, account.id)
      |> Ecto.Changeset.change(inserted_at: made, email_verified_at: verified)
      |> Repo.update!()
    end

    test "no for an account that only the migration marked; it can still sign in" do
      account = dated(~U[2026-11-01 08:00:00Z], @stamped)
      refute Accounts.email_confirmed?(account)
      assert Accounts.check_email_verified(account) == :ok
    end

    test "yes for a date of its own, before or after the migration" do
      assert Accounts.email_confirmed?(dated(~U[2026-11-01 08:00:00Z], ~U[2026-11-01 08:05:00Z]))
      assert Accounts.email_confirmed?(dated(~U[2026-11-01 08:00:00Z], ~U[2026-12-02 09:00:00Z]))
    end

    test "yes for an account made after the migration, however soon" do
      assert Accounts.email_confirmed?(dated(~U[2026-11-30 12:00:06Z], ~U[2026-11-30 12:00:20Z]))
    end

    test "no without any date" do
      refute Accounts.email_confirmed?(dated(~U[2026-12-01 08:00:00Z], nil))
    end

    test "the verification link, a password reset by mail and a change of address confirm it" do
      for proof <- [
            &Accounts.verify_email(&1),
            &Accounts.reset_password(&1, "password2"),
            &Accounts.change_email(&1, "n#{&1.id}@example.com", "password1")
          ] do
        account = dated(~U[2026-11-01 08:00:00Z], @stamped)
        refute Accounts.email_confirmed?(account)
        assert {:ok, _} = proof.(account)
        assert Accounts.email_confirmed?(Repo.get!(Account, account.id))
      end
    end

    test "a new password on the settings page does not, and a reset leaves a date of its own alone" do
      account = dated(~U[2026-11-01 08:00:00Z], @stamped)
      assert {:ok, _} = Accounts.update_password(account, "password2")
      refute Accounts.email_confirmed?(Repo.get!(Account, account.id))

      own = dated(~U[2026-11-01 08:00:00Z], ~U[2026-11-01 08:05:00Z])
      assert {:ok, _} = Accounts.reset_password(own, "password2")
      assert Repo.get!(Account, own.id).email_verified_at == ~U[2026-11-01 08:05:00Z]
    end
  end

  # Helper to create test accounts
  defp create_test_account(email) do
    salt = Base.encode16(:crypto.strong_rand_bytes(16))
    verifier = Base.encode16(:crypto.strong_rand_bytes(128))

    %Account{}
    |> Account.changeset(%{
      email: email,
      salt: salt,
      verifier: verifier
    })
    |> Repo.insert()
  end
end
