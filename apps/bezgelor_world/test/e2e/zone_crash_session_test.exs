defmodule BezgelorWorld.E2E.ZoneCrashSessionTest do
  @moduledoc """
  A zone instance that crashes is started again by its supervisor, empty: the players who were in
  it are not in the new one. Their connections end, so they log in again (`Connection.watch_zone/2`).
  Over the wire, with `BezgelorWorld.TestClient`.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketWriter, TcpListener}
  alias BezgelorWorld.{TestClient, TestHelpers, WorldManager}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 180_000

  # Tester's spot in Northern Wilds (world 426).
  @world 426
  @position {4150.8, -724.1, -5382.8}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_zone_crash_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_zone_crash_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_zone_crash_listener)}
  end

  setup do
    email = "crash#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Crash#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        level: 3,
        faction_id: 167,
        world_id: @world,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    on_exit(&TestHelpers.stop_all_instances/0)
    {:ok, account: account, email: email, session_key: session_key, character: character}
  end

  defp enter_world(ctx) do
    client =
      ctx.port
      |> TestClient.connect()
      |> TestClient.hello_realm(ctx.account.id, ctx.session_key, ctx.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new()
      |> PacketWriter.write_uint64(ctx.character.id)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 90_000)
    client
  end

  defp zone_pid do
    case Registry.lookup(BezgelorWorld.ZoneRegistry, {@world, 1}) do
      [{pid, _}] -> pid
      [] -> nil
    end
  end

  # The player's connection, once the session is the character's.
  defp connection(ctx) do
    assert %{connection_pid: pid} = WorldManager.get_session_by_character(ctx.character.id)
    pid
  end

  # Close the client and wait for its connection's own logout, which writes to the database.
  defp close(client, connection) do
    down = Process.monitor(connection)
    TestClient.close(client)
    assert_receive {:DOWN, ^down, :process, ^connection, _}, 30_000
  end

  # What the client reads once everything already sent to it is read.
  defp read_to_end(socket) do
    case :gen_tcp.recv(socket, 0, 10_000) do
      {:ok, _} -> read_to_end(socket)
      other -> other
    end
  end

  test "a player whose zone crashes is disconnected, and logs in again into the zone started in its place",
       ctx do
    client = enter_world(ctx)
    connection = connection(ctx)
    zone = zone_pid()
    assert Instance.player_count({@world, 1}) == 1

    down = Process.monitor(connection)
    Process.exit(zone, :kill)

    assert_receive {:DOWN, ^down, :process, ^connection, _}, 30_000
    assert read_to_end(client.socket) == {:error, :closed}

    # The connection's last word to the WorldManager is a cast: once this call is answered, it was read.
    _ = :sys.get_state(WorldManager)

    assert WorldManager.get_session_by_character(ctx.character.id) == nil,
           "the character is still listed as online after its connection ended"

    # The supervisor's new instance, which nobody is in.
    TestHelpers.wait_until(fn -> is_pid(zone_pid()) and zone_pid() != zone end, 60_000)

    # The place is the connection's own copy: the new zone knows nothing of the player.
    stored = Characters.get_character(ctx.account.id, ctx.character.id)
    {x, y, z} = @position
    assert stored.world_id == @world
    assert_in_delta stored.location_x, x, 1.0
    assert_in_delta stored.location_y, y, 1.0
    assert_in_delta stored.location_z, z, 1.0

    client = enter_world(ctx)
    assert connection(ctx) != connection
    assert Instance.player_count({@world, 1}) == 1
    close(client, connection(ctx))
  end

  test "a zone that is stopped, not crashed, leaves its players' connections open", ctx do
    client = enter_world(ctx)
    connection = connection(ctx)

    assert :ok = InstanceSupervisor.stop_instance(@world, 1)

    # The connection has read the zone's end by the time it answers.
    session =
      try do
        :sys.get_state(connection).session_data
      catch
        :exit, _ -> flunk("the connection ended with a zone that was stopped")
      end

    refute Map.has_key?(session, :zone_watch)
    assert Process.alive?(connection)
    assert WorldManager.get_session_by_character(ctx.character.id)
    close(client, connection)
  end

  test "leaving the world stops watching the zone" do
    # Stands for a zone instance.
    zone = spawn(fn -> receive(do: (:stop -> :ok)) end)
    on_exit(fn -> send(zone, :stop) end)

    state =
      Connection.watch_zone(
        %Connection{
          connection_type: :world,
          state: :authenticated,
          session_data: %{zone_key: {@world, 1}}
        },
        zone
      )

    assert {:monitors, [process: ^zone]} = Process.info(self(), :monitors)

    state = Connection.leave_world(state, :logout)
    assert {:monitors, []} = Process.info(self(), :monitors)
    refute Map.has_key?(state.session_data, :zone_watch)
  end
end
