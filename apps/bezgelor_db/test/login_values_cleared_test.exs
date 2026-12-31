defmodule BezgelorDb.LoginValuesClearedTest do
  @moduledoc """
  A ban (an active suspension) and a password change on the website end the game login values
  already issued: the session key the world server accepts and the game token the realm server
  accepts. Otherwise a banned player, or whoever held the old password, could still enter the world
  with a key issued before (it stays valid for 30 minutes).
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.Account

  defp signed_in do
    {:ok, account} =
      Accounts.create_account(
        "values#{System.unique_integer([:positive])}@test.local",
        "password123"
      )

    {:ok, account} =
      Accounts.update_session_key(
        account,
        Accounts.encode_session_key(:crypto.strong_rand_bytes(16))
      )

    {:ok, account} = Accounts.update_game_token(account, "TOKEN#{account.id}")
    account
  end

  defp reload(account), do: Repo.get!(Account, account.id)

  test "a ban clears the session key and the game token" do
    account = signed_in()

    {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

    after_ban = reload(account)
    assert after_ban.session_key == nil
    assert after_ban.session_key_created_at == nil
    assert after_ban.game_token == nil
    assert after_ban.game_token_issued_at == nil
  end

  test "a timed suspension clears them too" do
    account = signed_in()

    {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

    assert %{session_key: nil, game_token: nil} = reload(account)
  end

  # Whoever asked for the ban is told that it failed: stored all the same, it would be a ban that
  # nobody announced, and its player would play on.
  test "a ban that cannot end the login values is not stored" do
    account = signed_in()
    test = self()
    id = "ban-stored-#{System.unique_integer([:positive])}"

    # The database fails between the two writes, in the process that bans.
    fail = fn _event, _measurements, meta, _config ->
      if self() == test and meta.source == "account_suspensions",
        do: Repo.put_dynamic_repo(:no_such_repo)
    end

    :ok = :telemetry.attach(id, [:bezgelor_db, :repo, :query], fail, nil)

    try do
      assert_raise RuntimeError, ~r/could not lookup Ecto repo/, fn ->
        Accounts.create_suspension(account, "Cheating", nil)
      end
    after
      :telemetry.detach(id)
      Repo.put_dynamic_repo(Repo)
    end

    assert Accounts.get_active_suspension(account) == nil
    assert %{session_key: key, game_token: token} = reload(account)
    assert key && token

    {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)
    assert Accounts.get_active_suspension(account)
    assert %{session_key: nil, game_token: nil} = reload(account)
  end

  test "a password change clears them" do
    account = signed_in()

    {:ok, _} = Accounts.update_password(account, "newpassword2")

    assert %{
             session_key: nil,
             session_key_created_at: nil,
             game_token: nil,
             game_token_issued_at: nil
           } =
             reload(account)
  end

  test "a refused password change keeps them" do
    account = signed_in()

    {:error, _} = Accounts.update_password(account, "short")

    assert %{session_key: key, game_token: token} = reload(account)
    assert key && token
  end
end
