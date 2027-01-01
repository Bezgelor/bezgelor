defmodule BezgelorWorld.SuspensionKickTest do
  @moduledoc """
  A ban disconnects the player (bez-7yg8). The kick sits in
  `BezgelorDb.Accounts.create_suspension/3`, the one place a suspension is created,
  so these tests create suspensions through it and watch the player's connection
  (the test process stands in for it) for the disconnect.
  """
  use BezgelorDb.DataCase

  @moduletag :no_client_data
  @moduletag :database

  alias BezgelorDb.{Accounts, ChatModeration, Repo}
  alias BezgelorWorld.{SuspensionKick, WorldManager}

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  defp online(account, character) do
    :ok = WorldManager.register_session(account.id, character.id, character.name, self())
    on_exit(fn -> WorldManager.unregister_session(account.id) end)
  end

  test "banning an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.create_suspension(account, "Cheating", nil)

    assert_receive {:disconnect, "Your account has been banned"}
  end

  test "a timed suspension disconnects it too", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.create_suspension(account, "Spam", 3)

    assert_receive {:disconnect, "Your account has been suspended"}
  end

  test "banning an account that is not online does nothing", %{account: account} do
    {:ok, suspension} = Accounts.create_suspension(account, "Cheating", nil)

    assert suspension.id
    refute_receive {:disconnect, _}
  end

  test "banning one account leaves another online account connected", %{account: account, character: character} do
    online(account, character)
    {other, _} = account_with_character()

    {:ok, _} = Accounts.create_suspension(other, "Cheating", nil)

    refute_receive {:disconnect, _}
  end

  test "a failed suspension kicks nobody", %{account: account, character: character} do
    online(account, character)

    assert {:error, _} = Accounts.create_suspension(%{account | id: -1}, "Cheating", nil)

    refute_receive {:disconnect, _}
  end

  test "closing an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.soft_delete_account(account)

    assert_receive {:disconnect, "Your account has been closed"}
  end

  test "resetting the password of an online account disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.reset_password(Accounts.get_by_id(account.id), "newpassword2")

    assert_receive {:disconnect, "Your password has been reset"}
  end

  test "changing the address of an online account disconnects it", %{account: account, character: character} do
    online(account, character)
    {:ok, account} = Accounts.update_password(Accounts.get_by_id(account.id), "knownpassword")
    {:ok, account} = Accounts.verify_email(account)

    {:ok, _} = Accounts.change_email(account, "moved#{account.id}@example.invalid", "knownpassword")

    assert_receive {:disconnect, "Your email address has been changed"}
  end

  test "changing the password on the website disconnects it", %{account: account, character: character} do
    online(account, character)

    {:ok, _} = Accounts.update_password(Accounts.get_by_id(account.id), "changedpassword")

    assert_receive {:disconnect, "Your password has been changed"}
  end

  test "an administrator's kick ends the account's game login values", %{account: account, character: character} do
    online(account, character)
    {:ok, account} = Accounts.update_session_key(account, Accounts.encode_session_key(:crypto.strong_rand_bytes(16)))
    {:ok, _} = Accounts.update_game_token(account, "TOKEN#{account.id}")

    :ok = BezgelorWorld.Portal.kick_player(account.id, "Kicked by administrator")

    assert_receive {:disconnect, "Kicked by administrator"}
    assert %{session_key: nil, game_token: nil} = Accounts.get_by_id(account.id)
  end

  test "a mute does not kick", %{account: account, character: character} do
    online(account, character)

    {:ok, _} =
      ChatModeration.mute(%{character_id: character.id, account_id: account.id, reason: "Spam", minutes: 10})

    refute_receive {:disconnect, _}
  end

  # A ban writes to the database before the player is disconnected, and an error there must not
  # reach telemetry, which detaches a handler that raises: no later ban would disconnect anyone.
  describe "while the database is away" do
    @describetag :capture_log

    setup do
      on_exit(fn -> SuspensionKick.attach() end)
    end

    # A second Repo at a port nobody listens on: a query there fails as it does when PostgreSQL is
    # away (DBConnection.ConnectionError), here after some 100 ms of waiting for a connection.
    defp away_repo do
      {:ok, socket} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(socket)
      :ok = :gen_tcp.close(socket)

      name = :"ban_away_#{System.unique_integer([:positive])}"
      where = [name: name, hostname: "127.0.0.1", port: port, pool: DBConnection.ConnectionPool]
      start_supervised!({Repo, where ++ [pool_size: 1, queue_target: 10, queue_interval: 50]})
      name
    end

    # The database is away for this process once the login values are ended, before the kick.
    defp ban_as_database_goes(account) do
      away = away_repo()
      test = self()
      id = "ban-writes-#{System.unique_integer([:positive])}"

      handler = fn _event, _measurements, meta, _config ->
        if self() == test and meta.query =~ ~r/^UPDATE "accounts"/,
          do: Repo.put_dynamic_repo(away)
      end

      :ok = :telemetry.attach(id, [:bezgelor_db, :repo, :query], handler, nil)
      result = Accounts.create_suspension(account, "Cheating", nil)
      assert Repo.get_dynamic_repo() == away
      result
    after
      for %{id: "ban-writes-" <> _ = id} <-
            :telemetry.list_handlers([:bezgelor_db, :repo, :query]),
          do: :telemetry.detach(id)

      Repo.put_dynamic_repo(Repo)
    end

    test "a ban disconnects its player", %{account: account, character: character} do
      online(account, character)

      assert {:ok, _} = ban_as_database_goes(account)

      assert_receive {:disconnect, "Your account has been banned"}
    end

    test "a later suspension and a later password reset still disconnect theirs", ctx do
      online(ctx.account, ctx.character)
      {:ok, _} = ban_as_database_goes(ctx.account)

      {suspended, character} = account_with_character()
      online(suspended, character)
      {:ok, _} = Accounts.create_suspension(suspended, "Spam", 3)
      assert_receive {:disconnect, "Your account has been suspended"}

      {reset, character} = account_with_character()
      online(reset, character)
      {:ok, _} = Accounts.reset_password(Accounts.get_by_id(reset.id), "newpassword2")
      assert_receive {:disconnect, "Your password has been reset"}
    end
  end

  # (An event without a reason to give the player: any error in the handler's own code.)
  @tag :capture_log
  test "an error in the handler stays in it", %{account: account} do
    unnamed = [:bezgelor, :account, :unnamed]
    :ok = :telemetry.attach("unnamed-kick", unnamed, &SuspensionKick.handle_event/4, nil)
    on_exit(fn -> :telemetry.detach("unnamed-kick") end)

    :telemetry.execute(unnamed, %{count: 1}, %{account_id: account.id})

    assert [%{id: "unnamed-kick"}] = :telemetry.list_handlers(unnamed)
  end
end
