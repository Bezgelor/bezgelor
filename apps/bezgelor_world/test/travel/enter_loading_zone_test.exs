defmodule BezgelorWorld.Travel.EnterLoadingZoneTest do
  @moduledoc """
  Players who arrive while the zone is still loading, over the wire. Just after a server start the
  listener is open before the zones have loaded, and a zone answers nothing until it has. The entry's
  own 10 s limit used to run during the load, and the player was disconnected.

  A suspended zone stands for a loading one: both leave every message waiting.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog
  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]

  alias BezgelorDb.Accounts
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{ProcessLookup, StartUp, TestClient, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 180_000

  @world 625
  # Longer than the 10 s an entry may take.
  @load_ms 13_000

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :loading_zone_listener
      )

    on_exit(fn -> TcpListener.stop(:loading_zone_listener) end)
    {:ok, port: TcpListener.get_port(:loading_zone_listener)}
  end

  setup do
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)
  end

  defp player do
    {account, character} = account_with_character(%{world_id: @world, world_zone_id: 0})
    key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(key))
    %{account: account, character: character, key: key}
  end

  # Logged in and on the loading screen: `{client, its connection process}`.
  defp select(port, player) do
    before = connections(player)
    id = PacketWriter.new() |> PacketWriter.write_uint64(player.character.id) |> PacketWriter.to_binary()

    {client, _} =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(player.account.id, player.key, player.account.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)

    {client, _} = client |> TestClient.send_packet(:client_character_select, id) |> TestClient.expect(:server_player_create)
    [connection] = connections(player) -- before
    {client, connection}
  end

  defp connections(player),
    do: for({pid, _} <- Registry.lookup(BezgelorWorld.AccountConnections, player.account.id), do: pid)

  defp loaded(client), do: TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
  defp entered(client), do: client |> TestClient.expect(:server_player_entered_world, 60_000) |> elem(0)

  # Everything sent so far is read: nothing came for 300 ms.
  defp quiet(client) do
    {read, inbox} = TestClient.collect(client, 300)
    if length(inbox) == length(client.inbox), do: read, else: quiet(read)
  end

  defp loading_zone do
    {:ok, zone} = InstanceSupervisor.get_or_start_instance(@world, 1)
    :sys.suspend(zone, 60_000)
    zone
  end

  defp session(connection), do: :sys.get_state(connection).session_data

  # A connection that waits still answers at once.
  defp waits?(connection) do
    is_map_key(session(connection), :entry_wait)
  catch
    :exit, _ -> flunk("the connection is blocked, or gone, while the zone loads")
  end

  test "two players enter a zone that takes longer to load than an entry may take", %{port: port} do
    zone = loading_zone()
    players = for _ <- 1..2, do: select(port, player())
    players = for {client, connection} <- players, do: {loaded(client), connection}
    for {_, connection} <- players, do: wait_until(fn -> waits?(connection) end, 5_000)

    # What the client sends meanwhile is handled after the entry: Walk, then Sprint.
    [{first, connection} | rest] = players
    first = TestClient.send_packet(first, :client_player_movement_speed_update, <<0::little-32>>)
    first = TestClient.send_packet(first, :client_player_movement_speed_update, <<2::little-32>>)
    wait_until(fn -> length(session(connection).entry_wait.held) == 2 end)
    refute session(connection)[:move_speed_mode]

    Process.sleep(@load_ms)
    :sys.resume(zone)

    clients = for {client, _} <- [{first, connection} | rest], do: entered(client)
    assert Instance.player_count({@world, 1}) == 2
    wait_until(fn -> session(connection)[:move_speed_mode] == 2 end)
    refute waits?(connection)
    Enum.each(clients, &TestClient.close/1)
  end

  test "two players enter a world that nobody has started, together", %{port: port} do
    players = for _ <- 1..2, do: select(port, player())
    InstanceSupervisor.stop_instance(@world, 1)
    clients = for {client, _} <- players, do: loaded(client)
    clients = Enum.map(clients, &entered/1)

    assert [{1, _zone}] = InstanceSupervisor.list_instances_for_zone(@world)
    assert Instance.player_count({@world, 1}) == 2
    Enum.each(clients, &TestClient.close/1)
  end

  test "a player who comes in while the server still builds its start-up tables waits, and enters", %{port: port} do
    # The server's own, should they still be under way.
    StartUp.await_tables(:infinity)
    InstanceSupervisor.stop_instance(@world, 1)
    test = self()

    slow = fn ->
      send(test, {:building, self()})
      receive do: (:built -> :ok)
    end

    {:ok, _} = StartUp.start([{:slow, slow}], fn -> :ok end)
    assert_receive {:building, step}, 5_000

    {client, connection} = select(port, player())
    client = loaded(client)
    wait_until(fn -> waits?(connection) end, 5_000)

    send(step, :built)
    client = entered(client)
    assert Instance.player_count({@world, 1}) == 1
    TestClient.close(client)
  end

  test "a player who disconnects while waiting is gone at once and can log in again", %{port: port} do
    player = player()
    {first, first_connection} = select(port, player)
    zone = loading_zone()
    first = quiet(%{first | oracle?: false})
    loaded(first)
    wait_until(fn -> waits?(first_connection) end, 5_000)

    # Its pings are answered meanwhile: bare frames, id 0 and 1 (BezgelorProtocol.ConnectionPingTest).
    :ok = :gen_tcp.send(first.socket, <<7, 0, 0, 0, 0x00, 0x00, 5>>)
    assert {:ok, <<7, 0, 0, 0, 0x01, 0x00, 5>>} == :gen_tcp.recv(first.socket, 7, 2_000)

    down = Process.monitor(first_connection)
    TestClient.close(first)
    # While the zone is still loading.
    assert_receive {:DOWN, ^down, :process, _, _}, 5_000

    {again, connection} = select(port, player)
    again = loaded(again)
    wait_until(fn -> waits?(connection) end, 5_000)
    :sys.resume(zone)

    again = entered(again)
    assert Instance.player_count({@world, 1}) == 1
    assert %{connection_pid: ^connection} = WorldManager.get_session_by_character(player.character.id)
    TestClient.close(again)
  end

  test "a logout that comes due while waiting leaves nobody in the zone", %{port: port} do
    {client, connection} = select(port, player())
    zone = loading_zone()
    client = loaded(client)
    wait_until(fn -> waits?(connection) end, 5_000)

    # Confirmed before a teleport, due after it (LogoutConfirmHandler).
    token = make_ref()
    :sys.replace_state(connection, &put_in(&1.session_data[:logout], %{token: token, due: 0}))
    send(connection, {:logout_due, token})
    {client, _} = TestClient.expect(client, :server_logout)
    refute waits?(connection)

    :sys.resume(zone)
    # The zone's report comes before its answer; the connection has handled it when it answers.
    assert Instance.player_count({@world, 1}) == 0
    session(connection)
    assert Instance.player_count({@world, 1}) == 0

    # Back at character select, its messages are handled again.
    client = %{client | inbox: []} |> TestClient.send_packet(:client_character_list, <<>>)
    {client, _} = TestClient.expect(client, :server_character_list)
    TestClient.close(client)
  end

  test "a zone that ends while it loads, or never loads, ends the connection", %{port: port} do
    for how <- [:ends, :never] do
      player = player()
      {client, connection} = select(port, player)
      zone = loading_zone()
      loaded(client)
      wait_until(fn -> waits?(connection) end, 5_000)
      down = Process.monitor(connection)

      log =
        capture_log(fn ->
          case how do
            :ends -> Process.exit(zone, :kill)
            # The wait's own timer, without the minute.
            :never -> send(connection, {:timeout, session(connection).entry_wait.timer, :entry_wait})
          end

          assert_receive {:DOWN, ^down, :process, _, _}, 5_000
        end)

      assert log =~ "did not load"
      if how == :never, do: :sys.resume(zone)
      # The supervisor starts a killed zone again: the next player, or the clean-up, finds it running.
      wait_until(fn -> ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, {@world, 1}) != nil end, 5_000)
    end
  end
end
