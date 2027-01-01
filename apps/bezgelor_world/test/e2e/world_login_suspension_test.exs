defmodule BezgelorWorld.E2E.WorldLoginSuspensionTest do
  @moduledoc """
  The world server's sign-in (ClientHelloRealm) refuses a banned or suspended account even with a
  session key that is still valid: the suspension is read at the world too, not only at the login
  and realm servers. The suspensions here are written straight to the table, as one created on
  another node or before the key was issued would be, so the key is still stored.
  """
  use ExUnit.Case, async: false

  alias BezgelorDb.{Accounts, Repo}
  alias BezgelorDb.Schema.AccountSuspension
  alias BezgelorProtocol.{ConnectionLimits, TcpListener}
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 120_000

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})

    n = System.unique_integer([:positive])
    email = "worldban#{n}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Accounts.encode_session_key(key))
    listener = :"e2e_world_ban_listener_#{n}"

    {:ok, _} =
      Supervisor.start_link(
        [
          TcpListener.child_spec(
            port: 0,
            handler: BezgelorProtocol.Connection,
            handler_opts: [connection_type: :world],
            name: listener
          )
        ],
        strategy: :one_for_one
      )

    {:ok, account: account, email: email, key: key, port: TcpListener.get_port(listener)}
  end

  defp suspend(account, start_time, end_time) do
    %AccountSuspension{}
    |> AccountSuspension.changeset(%{
      account_id: account.id,
      reason: "test",
      start_time: start_time,
      end_time: end_time
    })
    |> Repo.insert!()
  end

  defp days_from_now(days),
    do: DateTime.utc_now() |> DateTime.add(days * 86_400) |> DateTime.truncate(:second)

  defp hello(ctx, key \\ nil) do
    ctx.port
    |> TestClient.connect()
    |> TestClient.hello_realm(ctx.account.id, key || ctx.key, ctx.email)
  end

  # A refused sign-in ends the connection, for a suspended account as for a wrong key. The client
  # sends ClientHelloRealm inside ClientEncrypted, as `TestClient` does. The time is well below the
  # one a connection has to sign in, which would close it too.
  defp refused?(client) do
    assert ConnectionLimits.get(:game, :auth_deadline_ms) > 10_000
    TestClient.closed_by_server?(client, 5_000)
  end

  test "a banned account is refused", ctx do
    suspend(ctx.account, days_from_now(0), nil)

    assert refused?(hello(ctx))
  end

  test "a suspended account is refused", ctx do
    suspend(ctx.account, days_from_now(0), days_from_now(1))

    assert refused?(hello(ctx))
  end

  test "a wrong session key is refused", ctx do
    assert refused?(hello(ctx, :crypto.strong_rand_bytes(16)))
  end

  test "an account whose suspension has ended gets its character list", ctx do
    suspend(ctx.account, days_from_now(-2), days_from_now(-1))

    {client, _list} =
      ctx
      |> hello()
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    TestClient.close(client)
  end
end
