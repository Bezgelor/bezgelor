defmodule BezgelorProtocol.ClientOracle.MountPacketsTest do
  @moduledoc "Mount and vehicle packets (NexusForever layouts), checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, PacketReader}

  alias BezgelorProtocol.Packets.World.{
    ClientVehicleDisembark,
    Server089B,
    ServerCombatLog,
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityFaction,
    ServerInteractionChange,
    ServerMovementControl,
    ServerPathScientistUnitScanParameters,
    ServerUnlockMount,
    ServerVehiclePassengerAdd,
    ServerVehiclePassengerRemove
  }

  @player 0x2000_0001
  @mount 0x6000_0005

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)
    assert {:error, _} = ClientOracle.accepts?(opcode, cut(payload))
    payload
  end

  # Equivar (Spell4 2823 summons Creature2 8725, UnitVehicle 1).
  defp mount(opts \\ []) do
    ServerEntityCreate.mount(%{
      guid: @mount,
      creature_id: 8725,
      vehicle_id: 1,
      owner_id: @player,
      display_info: 22400,
      position: {4150.8, -724.1, -5382.8},
      rotation: {1.2, 0.0, 0.0},
      passengers: Keyword.get(opts, :passengers, []),
      faction: Keyword.get(opts, :faction, 0),
      create_flags: Keyword.get(opts, :create_flags, 0x01)
    })
  end

  test "a mount (ServerEntityCreate, entity type 7)" do
    payload = check(:server_entity_create, ServerEntityCreate, mount())
    # Guid, then entity type 7, CreatureId 8725 (18 bits), UnitVehicleId 1 (14 bits).
    assert <<@mount::little-32, _::binary>> = payload
    assert {:ok, %{consumed_bits: _}} = ClientOracle.unpack(:server_entity_create, payload)
  end

  test "a mount with its pilot, as a later viewer sees it" do
    passengers = [%{seat_type: 0, seat_position: 0, unit_id: @player}]
    check(:server_entity_create, ServerEntityCreate, mount(passengers: passengers, faction: 167, create_flags: 0x02))
  end

  test "ServerVehiclePassengerAdd" do
    check(:server_vehicle_passenger_add, ServerVehiclePassengerAdd, %ServerVehiclePassengerAdd{
      self: @mount,
      seat_type: 0,
      seat_position: 0,
      unit_id: @player
    })
  end

  test "ServerVehiclePassengerRemove" do
    check(:server_vehicle_passenger_remove, ServerVehiclePassengerRemove, %ServerVehiclePassengerRemove{
      self: @mount,
      passenger: @player
    })
  end

  test "Server089B" do
    check(:server089b, Server089B, %Server089B{self: @player, vehicle: @mount, seat_type: 0, seat_position: 0})
  end

  test "ServerPathScientistUnitScanParameters" do
    check(
      :server_path_scientist_unit_scan_parameters,
      ServerPathScientistUnitScanParameters,
      %ServerPathScientistUnitScanParameters{unit_id: @mount, scan_reward_flags: 0, scannable: true}
    )
  end

  test "ServerInteractionChange" do
    check(:server_interaction_change, ServerInteractionChange, %ServerInteractionChange{unit_id: 0})
  end

  test "ServerEntityFaction" do
    check(:server_entity_faction, ServerEntityFaction, %ServerEntityFaction{unit_id: @mount, faction: 167})
  end

  test "ServerUnlockMount" do
    check(:server_unlock_mount, ServerUnlockMount, %ServerUnlockMount{spell4_id: 2823})
  end

  test "ServerMovementControl for the mount" do
    check(:server_movement_control, ServerMovementControl, %ServerMovementControl{
      ticket: 1,
      immediate: true,
      unit_id: @mount
    })
  end

  test "the rider's SetPlatform entity command" do
    check(:server_entity_command, ServerEntityCommand, %ServerEntityCommand{
      guid: @player,
      time: 123_456,
      time_reset: false,
      server_controlled: true,
      commands: [
        %{type: :set_platform, unit_id: @mount},
        %{type: :set_position, position: {0.0, 0.0, 0.0}, blend: false},
        %{type: :set_rotation, rotation: {0.0, 0.0, 0.0}, blend: false}
      ]
    })
  end

  test "the rider back on the ground (SetPlatform 0)" do
    check(:server_entity_command, ServerEntityCommand, %ServerEntityCommand{
      guid: @player,
      time: 123_456,
      time_reset: false,
      server_controlled: false,
      commands: [
        %{type: :set_platform, unit_id: 0},
        %{type: :set_position, position: {4160.0, -724.0, -5390.0}, blend: false},
        %{type: :set_rotation, rotation: {1.2, 0.0, 0.0}, blend: false}
      ]
    })
  end

  test "the rider who leaves the mount in a fall: its commands end with the speed downwards" do
    check(:server_entity_command, ServerEntityCommand, %ServerEntityCommand{
      guid: @player,
      time: 123_456,
      server_controlled: true,
      commands:
        BezgelorProtocol.TaxiFlight.off_vehicle_commands({2214.0, -850.0, -6976.0}, {1.2, 0.0, 0.0}) ++
          [%{type: :set_velocity_keys, keys: [{123_456, {0.0, -27.5, 0.0}}], blend: false}]
    })
  end

  test "CombatLogMount" do
    for dismounted <- [false, true] do
      check(:server_combat_log, ServerCombatLog, %ServerCombatLog{
        entry:
          {:mount,
           %{
             dismounted: dismounted,
             cast_data: %{caster_id: @player, target_id: @player, spell4_id: 2823, combat_result: 2}
           }}
      })
    end
  end

  test "unlocking a mount: its ability item (Ability slot 256), ServerSpellUpdate, its book entries, ServerUnlockMount" do
    packets = BezgelorProtocol.AbilityPackets.mount_unlock_packets(%{id: 7}, 2823, 0)

    assert Enum.map(packets, &elem(&1, 0)) ==
             [:server_item_add, :server_spell_update, :server_ability_book, :server_unlock_mount]

    for {opcode, payload} <- packets do
      assert :ok = ClientOracle.accepts?(opcode, payload)
      assert {:error, _} = ClientOracle.accepts?(opcode, cut(payload))
    end

    # Not a spell: nothing.
    assert BezgelorProtocol.AbilityPackets.mount_unlock_packets(%{id: 7}, 999_999_999, 0) == []
  end

  test "ClientVehicleDisembark has no fields" do
    assert {:ok, %ClientVehicleDisembark{}, _} = ClientVehicleDisembark.read(PacketReader.new(<<>>))
  end
end
