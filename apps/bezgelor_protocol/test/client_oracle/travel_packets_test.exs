defmodule BezgelorProtocol.ClientOracle.TravelPacketsTest do
  @moduledoc "Teleport, world change and chat command packets, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ClientRapidTransport,
    ServerGameCameraRotation,
    ServerGenericError,
    ServerLoadingScreen,
    ServerMovementControlRemove,
    ServerWorldEnter
  }

  alias BezgelorProtocol.Packets.World.Chat.{ClientChat, ServerChat, ServerChatAccept}

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  describe "ServerChangeWorld (0x00AD)" do
    test "world 426 (Northern Wilds) at a position with yaw" do
      payload =
        ClientOracle.encode(ServerWorldEnter, %ServerWorldEnter{
          world_id: 426,
          position_x: 4150.806,
          position_y: -724.1226,
          position_z: -5382.846,
          yaw: 1.8194749,
          pitch: 0.0
        })

      # 15 + 5 * 32 bits
      assert byte_size(payload) == 22
      assert {:ok, %{consumed_bits: 175}} = ClientOracle.unpack(:server_change_world, payload)
      assert :ok = ClientOracle.accepts?(:server_change_world, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_change_world, cut(payload))
    end

    test "the largest world id (15 bits)" do
      payload =
        ClientOracle.encode(ServerWorldEnter, %ServerWorldEnter{world_id: 0x7FFF, yaw: -3.1})

      assert :ok = ClientOracle.accepts?(:server_change_world, payload)
    end

    test "from_spawn puts the yaw (rotation x) in Yaw, as NexusForever (Rotation.X)" do
      packet =
        ServerWorldEnter.from_spawn(%{
          world_id: 51,
          position: {1.0, 2.0, 3.0},
          rotation: {1.25, 0.0, 0.0}
        })

      assert packet.yaw == 1.25

      assert :ok =
               ClientOracle.accepts?(
                 :server_change_world,
                 ClientOracle.encode(ServerWorldEnter, packet)
               )
    end
  end

  test "in-world teleport: the entity command that puts the player's unit down, accepted whole, rejected when cut short" do
    payload =
      BezgelorProtocol.CreatureMovement.encode(
        0x2000_1234,
        BezgelorProtocol.Teleport.relocate_commands(
          {5774.64, -866.81, -2559.21},
          {2.46, 0.0, 0.0}
        )
      )

    assert {:ok, %{consumed_bits: bits}} = ClientOracle.unpack(:server_entity_command, payload)
    assert bits > 0
    assert {:error, _} = ClientOracle.accepts?(:server_entity_command, cut(payload))
  end

  test "in-world teleport: the player's unit leaves any platform first, so the position is the world's" do
    commands =
      BezgelorProtocol.Teleport.relocate_commands({-185.0, -1150.0, -3210.0}, {0.0, 0.0, 0.0})

    assert hd(commands) == %{type: :set_platform, unit_id: 0}

    assert List.last(commands) == %{
             type: :set_position,
             position: {-185.0, -1150.0, -3210.0},
             blend: false
           }

    payload = BezgelorProtocol.CreatureMovement.encode(0x2000_1234, commands)
    assert :ok = ClientOracle.accepts?(:server_entity_command, payload)
  end

  test "ServerGameCameraRotation (0x0091): yaw and pitch, 32 bits each" do
    payload = ClientOracle.encode(ServerGameCameraRotation, %ServerGameCameraRotation{yaw: -2.46, pitch: -0.2})

    assert payload == <<-2.46::float-little-32, -0.2::float-little-32>>
    assert {:ok, %{consumed_bits: 64}} = ClientOracle.unpack(:server_game_camera_rotation, payload)
    assert :ok = ClientOracle.accepts?(:server_game_camera_rotation, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_game_camera_rotation, cut(payload))
  end

  test "ServerLoadingScreen (0x083C) has no fields" do
    payload = ClientOracle.encode(ServerLoadingScreen, %ServerLoadingScreen{})
    assert payload == <<>>
    assert {:ok, %{consumed_bits: 0}} = ClientOracle.unpack(:server_loading_screen, payload)
  end

  test "ServerMovementControlRemove (0x0639) has no fields" do
    payload = ClientOracle.encode(ServerMovementControlRemove, %ServerMovementControlRemove{})
    assert payload == <<>>

    assert {:ok, %{consumed_bits: 0}} =
             ClientOracle.unpack(:server_movement_control_remove, payload)
  end

  test "ServerGenericError (0x0106) InstanceTransferPending" do
    payload =
      ClientOracle.encode(ServerGenericError, %ServerGenericError{
        error: ServerGenericError.instance_transfer_pending()
      })

    assert payload == <<0x7F>>
    assert :ok = ClientOracle.accepts?(:server_generic_error, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_generic_error, <<>>)
  end

  test "ServerGenericError (0x0106) ItemInventoryFull, the quest turn-in refusal" do
    payload =
      ClientOracle.encode(ServerGenericError, %ServerGenericError{
        error: ServerGenericError.item_inventory_full()
      })

    assert payload == <<0x1B>>
    assert :ok = ClientOracle.accepts?(:server_generic_error, payload)
  end

  describe "ServerChat (0x01C8)" do
    test "a System-channel command reply" do
      payload =
        ClientOracle.encode(
          ServerChat,
          ServerChat.system("Teleporting to world 51 (1.0, 2.0, 3.0).")
        )

      assert :ok = ClientOracle.accepts?(:server_chat, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_chat, cut(payload))
    end

    test "a long (extended length) message with a sender" do
      packet = %ServerChat{
        ServerChat.system(String.duplicate("x", 200))
        | from_name: "Tester",
          from_id: 1,
          from_realm_id: 1,
          unit_id: 0x2000_0001
      }

      payload = ClientOracle.encode(ServerChat, packet)
      assert :ok = ClientOracle.accepts?(:server_chat, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_chat, cut(payload))
    end
  end

  test "ServerChatAccept (0x01C2)" do
    payload =
      ClientOracle.encode(ServerChatAccept, %ServerChatAccept{
        chat_message_id: 7,
        sender_name: "Tester",
        unit_id: 0x2000_0001
      })

    assert :ok = ClientOracle.accepts?(:server_chat_accept, payload)
    assert {:error, _} = ClientOracle.accepts?(:server_chat_accept, cut(payload))
  end

  describe "client packets (NexusForever layout, our reader)" do
    test "ClientChat command line" do
      utf16 = :unicode.characters_to_binary("!tele location 100", :utf8, {:utf16, :little})

      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(4, 14)
        |> PacketWriter.write_bits(0, 64)
        |> PacketWriter.write_bits(0, 1)
        |> PacketWriter.write_bits(div(byte_size(utf16), 2), 7)
        |> PacketWriter.write_bytes(utf16)
        |> PacketWriter.write_bits(0, 5)
        |> PacketWriter.write_bits(42, 16)
        |> PacketWriter.to_binary()

      assert {:ok, chat, _} = ClientChat.read(PacketReader.new(payload))
      assert chat.channel_type == 4
      assert chat.message == "!tele location 100"
      assert chat.chat_message_id == 42
    end

    test "ClientRapidTransport is 14 + 32 bits" do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(80, 14)
        |> PacketWriter.write_bits(123_456, 32)
        |> PacketWriter.to_binary()

      assert byte_size(payload) == 6

      assert {:ok, %ClientRapidTransport{taxi_node: 80, time: 123_456}, _} =
               ClientRapidTransport.read(PacketReader.new(payload))
    end
  end
end
