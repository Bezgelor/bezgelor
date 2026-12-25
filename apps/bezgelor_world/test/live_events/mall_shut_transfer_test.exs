defmodule BezgelorWorld.LiveEvents.MallShutTransferTest do
  @moduledoc """
  The mall is shut (`/c holiday supermall off`) while a player is on the way in, over a real TCP session with the
  client's own messages: the click on Thayd's teleporter (ClientEntityInteract), the world change, and the
  ClientEnteredWorld that ends the loading screen.

  Whatever the moment, the player ends up in the city (or in the mall with an exit that works), on the same
  connection and in a zone that runs. One test for each moment of the way in:

    * the click has reached the server, the open check has not been made;
    * the check has passed, no instance has been asked for;
    * the instance is there, the transfer is being put together;
    * the client is loading (and one that gives up and logs in again);
    * the client has loaded and the zone stops while it takes the player in;
    * the client has loaded and waits for a mall that is still loading, and it stops;
    * a group: one is inside, the other loads or arrives in the two seconds before the zone stops;
    * a player who is inside and loads the mall again (the wake at the Holo-Crypt), or lies dead there;
    * the click after the shut.

  A moment inside the server's work is held from outside: a process that is suspended (`:sys.suspend/1`), or the
  telemetry event of the database query the connection makes at that point.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]

  alias BezgelorCore.EntityId
  alias BezgelorDb.{Accounts, Characters}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, LiveEvents, ProcessLookup, TestClient, WorldManager}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.Instances.Manager
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag timeout: 400_000

  @mall 3094
  @thayd 51
  @city {@thayd, 1}
  # WorldLocation2 49203 on the city's ground, where the Thayd teleporter stands.
  @pad {3717.8, -839.7, -1650.9}
  @teleporter 68_654
  @exit_portal 68_926
  # InteractionType.InstancePortal, what the client sends for a click on either.
  @portal_click 0x24
  # The client's "instance not found", the answer for a closed event's world.
  @event_closed 0x58

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :mall_shut_transfer_listener
      )

    on_exit(fn -> TcpListener.stop(:mall_shut_transfer_listener) end)
    {:ok, port: TcpListener.get_port(:mall_shut_transfer_listener)}
  end

  setup do
    # These tests assert that no instance is left; one of an earlier test may still be running empty.
    BezgelorWorld.TestHelpers.stop_all_instances()
    before = LiveEvents.overrides()
    :ok = LiveEvents.override("supermall", :on)

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :live_event_overrides, before)

      for {world, id} <- Enum.map(Instances.list(), & &1.key) ++ [@city] do
        Instances.force_reset({world, id})
        InstanceSupervisor.stop_instance(world, id)
      end
    end)

    # Thayd's world is the whole continent: let its zone load before anyone enters it.
    {:ok, pid} = InstanceSupervisor.start_instance(@thayd, 1, %{id: @thayd, name: "Alizar"})
    :sys.get_state(pid, 120_000)
    :ok
  end

  # -- the moments of the way in -----------------------------------------------------------------

  test "the click is on its way when the mall is shut: refused, the player stays in the city",
       ctx do
    p = ctx.port |> log_in("Clicker")
    city = zone_pid(@city)

    # The connection has the click and asks the city for the teleporter; the city answers after the shut.
    :ok = :sys.suspend(city)
    p = click(p, teleporter())
    wait_until(fn -> asked_by?(city, p.connection) end)
    shut()
    :ok = :sys.resume(city)

    {client, <<error, _::binary>>} = TestClient.expect(p.client, :server_generic_error, 10_000)
    assert error == @event_closed
    assert_still_in_city(%{p | client: client})
  end

  test "a click just after the shut leads nowhere: the player stays in the city", ctx do
    p = ctx.port |> log_in("Late")
    teleporter = teleporter()
    shut()
    p |> click(teleporter) |> assert_still_in_city()
  end

  test "shut between the open check and the request for an instance: the exit portal leads out",
       ctx do
    p = ctx.port |> log_in("Early")

    # The saved instance is read after the check that the mall is open and before an instance is asked for.
    hold = hold_query(p, "instance_lockouts")
    p = click(p, teleporter())
    held(hold)
    shut()
    release(hold)

    p = p |> expect_world(@mall) |> loaded()
    key = session(p).zone_key
    assert {@mall, _} = key

    # In the mall after all: its exit portal must be there and work.
    assert zone_pid(key), "in the mall's world without a zone: no exit portal, no way out"
    portal = unit(key, @exit_portal)
    assert portal, "the mall has no exit portal"
    p = walk(p, portal.entity.position)
    p |> click(portal.entity.guid) |> expect_world(@thayd) |> loaded() |> assert_home()
  end

  test "shut while the transfer is put together: the player is sent home on arrival", ctx do
    p = ctx.port |> log_in("Built")

    # The return location is written after the instance is there and the player has left the city.
    hold = hold_query(p, "character_instance_returns")
    p = click(p, teleporter())
    held(hold)
    assert [%{key: {@mall, _}, occupants: occupants}] = Instances.list()
    assert occupants == %{}
    shut()
    release(hold)

    p |> expect_world(@mall) |> loaded() |> sent_home()
  end

  test "shut while the client is loading: the player is sent home on arrival", ctx do
    p = ctx.port |> log_in("Loader") |> go_in()
    key = loading_key()
    shut()
    wait_until(fn -> zone_pid(key) == nil end, 5_000)
    p |> loaded() |> sent_home()
  end

  test "a client that gives up loading after the shut and logs in again is in the city", ctx do
    p = ctx.port |> log_in("Quitter") |> go_in()
    shut()
    ref = Process.monitor(p.connection)
    TestClient.close(p.client)
    assert_receive {:DOWN, ^ref, :process, _, _}, 10_000
    ctx.port |> log_in(p) |> assert_home()
  end

  test "the zone stops while it takes the player in: still connected, and sent home", ctx do
    p = ctx.port |> log_in("Arriver") |> go_in()
    key = loading_key()
    mall = zone_pid(key)

    p = asks_to_enter(p, mall)
    ref = Process.monitor(mall)
    shut()
    assert_receive {:DOWN, ^ref, :process, _, _}, 5_000
    p |> entered() |> sent_home()
  end

  test "the mall is shut while the player waits for it to load: still connected, and sent home", ctx do
    p = ctx.port |> log_in("Waiter") |> go_in()
    p = waits_for(p, zone_pid(loading_key()))
    shut()
    p |> entered() |> sent_home()
  end

  describe "a group, one inside and one loading" do
    setup ctx do
      a = log_in(ctx.port, "Inside")
      b = log_in(ctx.port, "Outside")
      {a, b} = group_up(a, b)
      a = a |> go_in() |> loaded()
      key = session(a).zone_key
      b = go_in(b)

      assert [%{key: ^key, occupants: occupants, reserved: reserved}] = Instances.list()
      assert Map.keys(occupants) == [a.character.id]
      assert Map.keys(reserved) == [b.character.id]
      {:ok, a: a, b: b, key: key}
    end

    test "the second arrives when the zone has gone: both are home", %{a: a, b: b, key: key} do
      shut()
      a = sent_home(a)
      wait_until(fn -> zone_pid(key) == nil end, 10_000)
      b |> loaded() |> sent_home()
      assert session(a).zone_key == @city
    end

    test "the second arrives in the two seconds before the zone stops: both are home", %{
      a: a,
      b: b,
      key: key
    } do
      mall = zone_pid(key)

      # The zone has the arrival in hand when the shut comes, and takes the player in after it.
      b = asks_to_enter(b, mall)
      shut()
      :ok = :sys.resume(mall)
      b = entered(b)

      wait_until(fn -> zone_pid(key) == nil end, 10_000)
      sent_home(b)
      sent_home(a)
    end
  end

  test "a player inside who loads the mall again when it is shut (the wake) is sent home", ctx do
    p = ctx.port |> log_in("Waker") |> go_in() |> loaded()
    key = session(p).zone_key

    # What the zone asks of the connection for a wake at the Holo-Crypt (`Zone.DeathHooks`).
    wake = %{
      world_id: @mall,
      position: {594.6, -896.3, 81.2},
      source: :holocrypt,
      world_change: true
    }

    send(p.connection, {:teleport_to, wake})
    p = expect_world(p, @mall)
    assert session(p)[:pending_teleport]
    shut()
    wait_until(fn -> zone_pid(key) == nil end, 10_000)
    p |> loaded() |> sent_home()
  end

  test "a player who lies dead inside when the mall is shut is sent home alive", ctx do
    p = ctx.port |> log_in("Corpse") |> go_in() |> loaded()
    key = session(p).zone_key
    guid = EntityId.player(p.character.id)
    {:ok, :killed} = Instance.death_admin(key, guid, :kill)
    assert {:ok, %{health: 0}} = Instance.get_entity(key, guid)
    shut()
    sent_home(p)
    guid = EntityId.player(p.character.id)
    assert {:ok, %{health: health}} = Instance.get_entity(@city, guid)
    assert health > 0
  end

  # -- the end every one of them must have ---------------------------------------------------------

  # The server sends the player out of the mall's world: the client gets a world change to the city, loads it,
  # and stands there. What the server is going to do about the arrival it has decided when the Manager and then
  # the connection have worked off what they had, so nothing is waited for.
  defp sent_home(p) do
    _ = Manager.call(:list)
    session = session(p)
    going = get_in(session, [:pending_teleport, :location, :world_id])

    unless going == @thayd do
      flunk(
        "the player is left in world #{session[:world_id]}, instance #{session[:instance_id]}, " <>
          "whose zone is #{if zone_pid(session[:zone_key]), do: "running", else: "gone"}: " <>
          "no units, no exit portal, and nothing sends them out"
      )
    end

    p |> expect_world(@thayd) |> loaded() |> assert_home()
  end

  defp assert_home(p) do
    assert session(p).zone_key == @city
    refute session(p)[:pending_teleport]
    {:ok, entity} = Instance.get_entity(@city, EntityId.player(p.character.id))
    {x, _y, z} = entity.position
    assert_in_delta x, elem(@pad, 0), 10.0
    assert_in_delta z, elem(@pad, 2), 10.0
    assert Process.alive?(p.connection)
    refute LiveEvents.world_open?(@mall)
    p
  end

  # Never left the city: no world change was sent.
  defp assert_still_in_city(p) do
    p = assert_home(p)
    {client, packets} = TestClient.collect(p.client, 200)
    refute List.keymember?(packets, :server_change_world, 0)
    assert Instances.list() == []
    %{p | client: client}
  end

  # -- the shut ------------------------------------------------------------------------------------

  # `/c holiday supermall off`, as the game master types it.
  defp shut do
    assert LiveEvents.Commands.run(["supermall", "off"], %{character_name: "GM"}) =~
             "supermall (Protostar SuperMall): off"

    assert Instances.list() == []
  end

  # -- holding a moment ----------------------------------------------------------------------------

  # The client has loaded, the zone has said that it is there, and the connection's request to take the player in
  # waits in the zone's mailbox: the zone is suspended while the connection is at the step before, the WorldManager's.
  defp asks_to_enter(p, zone) do
    has_loaded(zone)
    manager = Process.whereis(WorldManager)
    :ok = :sys.suspend(manager)

    client =
      try do
        client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
        wait_until(fn -> asked_by?(manager, p.connection) end, 5_000)
        :ok = :sys.suspend(zone)
        client
      after
        # Every login of the run needs it.
        :ok = :sys.resume(manager)
      end

    wait_until(fn -> asked_by?(zone, p.connection) end, 5_000)
    %{p | client: client}
  end

  # The client has loaded, and the connection waits for a zone that has not (`EnteredWorldHandler`): a suspended
  # zone stands for one that is still loading, both leave every message waiting.
  defp waits_for(p, zone) do
    has_loaded(zone)
    :ok = :sys.suspend(zone)
    client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
    wait_until(fn -> is_map_key(session(p), :entry_wait) end, 5_000)
    %{p | client: client}
  end

  # A zone answers nothing before it has loaded, and the first load of a run builds tables.
  defp has_loaded(zone), do: _ = :sys.get_state(zone, 60_000)

  # Has `connection` a call waiting in the mailbox of the suspended process `pid`?
  defp asked_by?(pid, connection) do
    {:messages, messages} = Process.info(pid, :messages)
    Enum.any?(messages, &match?({:"$gen_call", {^connection, _tag}, _request}, &1))
  end

  # Stop the player's connection at its next query of `source` (the event is raised in the process that asked).
  defp hold_query(p, source) do
    {test, connection} = {self(), p.connection}
    id = "mall-shut-#{System.unique_integer([:positive])}"
    on_exit(fn -> :telemetry.detach(id) end)

    :ok =
      :telemetry.attach(
        id,
        [:bezgelor_db, :repo, :query],
        fn _event, _measurements, meta, _config ->
          if self() == connection and meta[:source] == source do
            :telemetry.detach(id)
            send(test, {:held, id})

            receive do
              {:release, ^id} -> :ok
            after
              30_000 -> :ok
            end
          end
        end,
        nil
      )

    {id, connection}
  end

  defp held({id, _connection}), do: assert_receive({:held, ^id}, 10_000)
  defp release({id, connection}), do: send(connection, {:release, id})

  # -- the player ----------------------------------------------------------------------------------

  # Log in beside the teleporter: a new player by name, or one from before.
  defp log_in(port, name) when is_binary(name) do
    email = "mallshut#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))
    {x, y, z} = @pad

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: ensure_realm().id,
        name: name <> letters(System.unique_integer([:positive])),
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        level: 20,
        world_id: @thayd,
        world_zone_id: 4408,
        location_x: x + 1.0,
        location_y: y,
        location_z: z
      })

    log_in(port, %{account: account, email: email, session_key: session_key, character: character})
  end

  defp log_in(port, %{account: account} = p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.hello_realm(account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = TestClient.clear(client)
    p = p |> Map.merge(%{client: client, connection: nil}) |> loaded()
    %{connection_pid: connection} = WorldManager.list_sessions()[account.id]
    %{p | client: TestClient.clear(p.client), connection: connection}
  end

  # A number as letters: a group invitation names the player, and a name has no digits.
  defp letters(number), do: number |> Integer.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

  # The client has loaded the world it was sent: ClientEnteredWorld, and the loading screen goes.
  defp loaded(p) do
    client = TestClient.send_packet(p.client, :client_entered_world, <<0::little-16>>)
    entered(%{p | client: client})
  end

  defp entered(p) do
    {client, _} = TestClient.expect(p.client, :server_player_entered_world, 60_000)
    %{p | client: client}
  end

  defp click(p, unit) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(unit)
      |> PacketWriter.write_bits(@portal_click, 7)
      |> PacketWriter.to_binary()

    %{p | client: TestClient.send_packet(p.client, :client_entity_interact, payload)}
  end

  # Click the teleporter and get the world change: the client is loading the mall.
  defp go_in(p), do: p |> click(teleporter()) |> expect_world(@mall)

  # ServerChangeWorld (its world id is the first 15 bits).
  defp expect_world(p, world) do
    {client, <<low, high, _::binary>>} = TestClient.expect(p.client, :server_change_world, 30_000)
    assert Bitwise.band(low + high * 256, 0x7FFF) == world
    %{p | client: client}
  end

  defp walk(p, to) do
    client = TestClient.send_packet(p.client, :client_entity_command, Wire.move(0, to))
    p = %{p | client: client}
    wait_until(fn -> near?(session(p).entity.position, to) end)
    p
  end

  defp near?({ax, ay, az}, {bx, by, bz}), do: abs(ax - bx) + abs(ay - by) + abs(az - bz) < 0.5

  defp group_up(a, b) do
    invite =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(b.character.name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    a_client = TestClient.send_packet(a.client, :client_group_invite, invite)

    {b_client, <<group::little-64, _::bits>>} =
      TestClient.expect(b.client, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b_client = TestClient.send_packet(b_client, :client_group_invite_response, response)
    {b_client, _} = TestClient.expect(b_client, :server_group_join)
    {a_client, _} = TestClient.expect(a_client, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {%{a | client: a_client}, %{b | client: b_client}}
  end

  # -- what the server has -------------------------------------------------------------------------

  defp session(p), do: :sys.get_state(p.connection, 30_000).session_data

  defp zone_pid(key), do: ProcessLookup.whereis(BezgelorWorld.ZoneRegistry, key)

  # The mall instance somebody is loading into.
  defp loading_key do
    assert [%{key: {@mall, _} = key, occupants: occupants, reserved: reserved}] = Instances.list()
    assert occupants == %{} and map_size(reserved) == 1
    key
  end

  defp teleporter do
    wait_until(fn -> unit(@city, @teleporter) != nil end)
    unit(@city, @teleporter).entity.guid
  end

  defp unit(key, creature_id) do
    :sys.get_state(zone_pid(key), 30_000).zone_creatures.creatures
    |> Map.values()
    |> Enum.find(&(&1.entity.creature_id == creature_id))
  end
end
