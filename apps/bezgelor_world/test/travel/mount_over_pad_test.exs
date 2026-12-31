defmodule BezgelorWorld.Travel.MountOverPadTest do
  @moduledoc """
  The move of a rider over a teleporter pad, through the real connection state (the test process is the player's
  connection) and a real zone: the mount is moved in place with the player on it, and another player sees the ride
  arrive. Any other teleport of a rider keeps the full world change.
  """
  use BezgelorDb.DataCase

  import ExUnit.CaptureLog

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketWriter, Teleport}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, WorldEntryHandler}
  alias BezgelorProtocol.Packets.World.ServerMovementControl
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # QuestTestIsland: a small real world with no creature spawns.
  @world 625
  @start {10.0, 20.0, 30.0}
  @landing {300.0, 20.0, 330.0}
  # [PMOUNT] Summon Spell - Ground Mount - Equivar
  @equivar 2823

  setup do
    {:ok, account} =
      Accounts.create_account(
        "rider#{System.unique_integer([:positive])}@test.com",
        "password123"
      )

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "RiderRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = @start

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Rider#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: 0,
        location_x: x,
        location_y: y,
        location_z: z
      })

    on_exit(fn ->
      InstanceSupervisor.stop_instance(@world, 1)
    end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:ok, state: log_in(state, character)}
  end

  defp log_in(state, character) do
    {:reply_multi_world_encrypted, _packets, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, entry, state} = WorldEntryHandler.handle(<<>>, state)
    assert {:server_player_entered_world, _} = List.last(entry)
    state
  end

  # ServerMovementControl for `unit`, as the server writes it.
  defp control_of(unit) do
    {:ok, writer} =
      ServerMovementControl.write(
        %ServerMovementControl{ticket: 1, immediate: true, unit_id: unit},
        PacketWriter.new()
      )

    PacketWriter.to_binary(writer)
  end

  defp zone_state, do: :sys.get_state(GenServer.whereis(Instance.via_tuple(@world, 1)))

  # Casts the mount and hands the zone's message to the connection's state, as the connection does.
  defp mount_up(state) do
    guid = state.session_data.entity_guid
    Instance.cast_spell({@world, 1}, guid, %{spell4_id: @equivar})
    assert_receive {:control_unit, mount, :mount} = message, 8_000
    {:noreply, state} = Connection.handle_info(message, state)
    assert state.session_data.mount_guid == mount
    {state, mount}
  end

  # Another player at `position`; what is sent to them comes as `{:seen, tag, opcode, data}`.
  defp watcher(tag, position) do
    test = self()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:seen, tag, opcode, data})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    id = 9_000_000 + System.unique_integer([:positive])

    player = %Entity{
      guid: EntityId.player(id),
      type: :player,
      name: "Watcher",
      level: 3,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: id, name: "Watcher", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter({@world, 1}, player, character, conn)
  end

  # The units (their guids) of the `opcode` packets `tag` got, until all of `units` came.
  defp units_seen(tag, opcode, units) do
    if units != [] do
      assert_receive {:seen, ^tag, ^opcode, <<unit::little-32, _::binary>>}, 5_000
      units_seen(tag, opcode, List.delete(units, unit))
    end
  end

  test "over a pad the mount is moved in place, with the rider on it", %{state: state} do
    guid = state.session_data.entity_guid
    process = GenServer.whereis(Instance.via_tuple(@world, 1))

    capture_log(fn ->
      {state, mount} = mount_up(state)
      watcher(:near, @start)
      watcher(:far, @landing)
      units_seen(:near, :server_entity_create, [guid, mount])
      refute_received {:seen, :far, :server_entity_create, <<^guid::little-32, _::binary>>}

      {:ok, packets, state} =
        Teleport.teleport_to(state, %{
          world_id: @world,
          position: @landing,
          rotation: {1.0, 0.0, 0.0},
          source: :teleporter,
          keep_mount: true
        })

      # The client's own mount gets the position and the control back; no world change.
      refute List.keymember?(packets, :server_world_enter, 0)

      assert {_, <<^mount::little-32, _::binary>>} =
               List.keyfind(packets, :server_entity_command, 0)

      assert {_, control} = List.keyfind(packets, :server_movement_control, 0)
      assert control == control_of(mount)
      assert List.keymember?(packets, :server_loading_screen, 0)

      assert state.session_data.mount_guid == mount
      assert state.session_data.control_guid == mount

      # In the zone rider and mount are at the landing, still one ride.
      BezgelorWorld.TestHelpers.wait_until(fn ->
        match?(%{guid: ^mount, position: @landing}, zone_state().player_info[guid].mount)
      end)

      assert zone_state().entities[guid].position == @landing

      # A player nearby sees the mount itself moved (a landing within view keeps the pair).
      assert_receive {:seen, :near, :server_entity_command, <<^mount::little-32, _::binary>>},
                     5_000

      # Rider and mount are both gone for the player they left, and both come for the one at the landing,
      # one sitting on the other.
      units_seen(:near, :server_entity_destroy, [guid, mount])
      units_seen(:far, :server_entity_create, [guid, mount])

      # (the mount's create names its passenger, and the rider's own command puts them on it: `Mounts.introduce/1`)
      assert_receive {:seen, :far, :server_entity_command, <<^guid::little-32, _::binary>>}, 5_000
      refute_received {:seen, :far, :server_entity_destroy, <<^mount::little-32, _::binary>>}
    end)

    assert GenServer.whereis(Instance.via_tuple(@world, 1)) == process
  end

  test "any other teleport of a rider keeps the full world change", %{state: state} do
    capture_log(fn ->
      {state, _mount} = mount_up(state)
      {:ok, packets, state} = Teleport.teleport_to(state, %{world_id: @world, position: @landing})
      assert List.keymember?(packets, :server_world_enter, 0)
      refute Map.has_key?(state.session_data, :mount_guid)
    end)
  end

  test "a rider who gets off before the pad carries them goes on foot", %{state: state} do
    guid = state.session_data.entity_guid

    capture_log(fn ->
      {state, _mount} = mount_up(state)
      Instance.dismount({@world, 1}, guid)
      assert_receive {:control_unit, nil} = message, 5_000
      {:noreply, state} = Connection.handle_info(message, state)

      {:ok, packets, _state} =
        Teleport.teleport_to(state, %{world_id: @world, position: @landing, keep_mount: true})

      assert {_, <<^guid::little-32, _::binary>>} =
               List.keyfind(packets, :server_entity_command, 0)

      assert {_, control} = List.keyfind(packets, :server_movement_control, 0)
      assert control == control_of(guid)
    end)
  end
end
