defmodule BezgelorWorld.RestartNoticeTest do
  @moduledoc """
  A planned restart (#1638): everybody online is told at once and again as the time runs down, at character select
  too; a player who logs in meanwhile is told; and it can be called off. The connection here is the test process.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{Notices, RestartNotice, WorldManager}

  @medium 1

  setup do
    account_id = System.unique_integer([:positive])
    {:ok, account_id: account_id}
  end

  defp in_world(account_id) do
    :ok = WorldManager.register_session(account_id, account_id, "Online#{account_id}", self())
    on_exit(fn -> WorldManager.unregister_session(account_id) end)
  end

  # A countdown of its own, with minutes of `minute_ms`.
  defp countdown(minute_ms) do
    name = :"restart_notice_#{System.unique_integer([:positive])}"
    start_supervised!({RestartNotice, name: name, minute_ms: minute_ms})
    name
  end

  # The next broadcast to this process, `{tier, text}`.
  defp told(wait \\ 5_000) do
    assert_receive {:"$gen_cast", {:send_packet, :server_realm_broadcast, payload}}, wait
    reader = PacketReader.new(payload)
    {:ok, tier, reader} = PacketReader.read_bits(reader, 2)
    {:ok, text, _} = PacketReader.read_wide_string(reader)
    {tier, text}
  end

  defp refute_told(wait),
    do: refute_receive({:"$gen_cast", {:send_packet, :server_realm_broadcast, _}}, wait)

  test "everybody is told now, at the moments below the time given, and at the restart", ctx do
    in_world(ctx.account_id)
    server = countdown(10)

    assert {:ok, count} = RestartNotice.announce(server, 12)
    assert count >= 1

    assert for(_ <- 1..6, do: told()) == [
             {@medium, "The server restarts in 12 minutes."},
             {@medium, "The server restarts in 10 minutes."},
             {@medium, "The server restarts in 5 minutes."},
             {@medium, "The server restarts in 2 minutes."},
             {@medium, "The server restarts in 1 minute. Please find a safe place and log out."},
             {@medium, "The server restarts now."}
           ]

    # Some minutes later the announcement is over.
    wait_until(fn -> RestartNotice.minutes_left(server) == nil end)
    assert RestartNotice.cancel(server) == {:error, :not_announced}
    refute_told(50)
  end

  test "called off: everybody is told, and nothing follows", ctx do
    in_world(ctx.account_id)
    server = countdown(100)

    {:ok, _} = RestartNotice.announce(server, 3)
    assert {@medium, "The server restarts in 3 minutes."} = told()

    assert {:ok, _} = RestartNotice.cancel(server)
    assert {@medium, "The server restart is called off."} = told()
    assert RestartNotice.minutes_left(server) == nil
    refute_told(400)
  end

  test "it can still be called off after the players have read that the server restarts now",
       ctx do
    in_world(ctx.account_id)
    server = countdown(1_000)

    {:ok, _} = RestartNotice.announce(server, 1)
    assert {_, "The server restarts in 1 minute." <> _} = told()
    assert {_, "The server restarts now."} = told()
    assert RestartNotice.minutes_left(server) == 0

    assert {:ok, _} = RestartNotice.cancel(server)
    assert {@medium, "The server restart is called off."} = told()
    assert RestartNotice.minutes_left(server) == nil
  end

  test "a new time replaces the first", ctx do
    in_world(ctx.account_id)
    server = countdown(100)

    {:ok, _} = RestartNotice.announce(server, 3)
    {:ok, _} = RestartNotice.announce(server, 200)
    assert {_, "The server restarts in 3 minutes."} = told()
    assert {_, "The server restarts in 200 minutes."} = told()
    assert RestartNotice.minutes_left(server) in 199..200
    # The first one's 2 minutes, 1 minute and restart would have come by now.
    refute_told(400)
  end

  test "a connection at character select is told, and one that is in the world too only once",
       ctx do
    {:ok, _} = Registry.register(BezgelorWorld.AccountConnections, ctx.account_id, nil)
    server = countdown(60_000)

    {:ok, _} = RestartNotice.announce(server, 5)
    assert {_, "The server restarts in 5 minutes."} = told()

    in_world(ctx.account_id)
    {:ok, _} = RestartNotice.announce(server, 5)
    assert {_, "The server restarts in 5 minutes."} = told()
    refute_told(50)
  end

  test "a player who logs in while the time runs is told what is left" do
    BezgelorDb.Repo.delete_all(BezgelorDb.Schema.Notice)
    Notices.deliver(1, 2, self())
    refute_told(50)

    on_exit(fn -> RestartNotice.cancel() end)
    {:ok, _} = RestartNotice.announce(15)
    Notices.deliver(1, 2, self())
    assert {@medium, "The server restarts in 15 minutes."} = told()
  end

  test "only whole minutes from 1 to the longest time" do
    for minutes <- [0, -5, RestartNotice.max_minutes() + 1, 1.5, nil],
        do: assert(RestartNotice.announce(minutes) == {:error, :minutes})

    assert RestartNotice.minutes_left() == nil
  end
end
