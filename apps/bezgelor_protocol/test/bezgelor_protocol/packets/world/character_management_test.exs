defmodule BezgelorProtocol.Packets.World.CharacterManagementTest do
  @moduledoc """
  Character select / create / delete / rename packets. Layouts follow the client's pack
  functions (ghidra decomp 0x025b ClientCharacterCreate, 0x07dd ClientCharacterSelect,
  0x0352 ClientCharacterDelete, 0x0786 ClientCharacterRename). The server's replies are
  checked against the client's parser in test/client_oracle/pregame_packets_test.exs.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.{
    ClientCharacterCreate,
    ClientCharacterDelete,
    ClientCharacterRename,
    ClientCharacterSelect,
    ServerCharacterCreate,
    ServerCharacterRenameResult
  }

  alias BezgelorProtocol.{PacketReader, PacketWriter}

  describe "ClientCharacterSelect" do
    test "opcode/0" do
      assert ClientCharacterSelect.opcode() == :client_character_select
    end

    test "read/1 parses the character id" do
      reader = PacketReader.new(<<123_456_789::little-64>>)
      assert {:ok, %{character_id: 123_456_789}, _reader} = ClientCharacterSelect.read(reader)
    end

    test "read/1 handles the largest character id" do
      reader = PacketReader.new(<<18_446_744_073_709_551_615::little-64>>)

      assert {:ok, %{character_id: 18_446_744_073_709_551_615}, _} =
               ClientCharacterSelect.read(reader)
    end

    test "read/1 fails on truncated data" do
      assert {:error, :eof} = ClientCharacterSelect.read(PacketReader.new(<<1, 2, 3, 4>>))
    end
  end

  describe "ClientCharacterDelete" do
    test "opcode/0" do
      assert ClientCharacterDelete.opcode() == :client_character_delete
    end

    test "read/1 parses the character id" do
      reader = PacketReader.new(<<987_654::little-64>>)
      assert {:ok, %{character_id: 987_654}, _} = ClientCharacterDelete.read(reader)
    end

    test "read/1 fails on truncated data" do
      assert {:error, :eof} = ClientCharacterDelete.read(PacketReader.new(<<1, 2>>))
    end
  end

  describe "ClientCharacterRename" do
    # The client's pack function (0x14007e540): the character id (64 bits), then the name.
    defp rename_payload(character_id, name) do
      PacketWriter.new()
      |> PacketWriter.write_bits(character_id, 64)
      |> PacketWriter.write_wide_string(name)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()
    end

    test "opcode/0" do
      assert ClientCharacterRename.opcode() == :client_character_rename
    end

    test "read/1 parses the character id and the name" do
      reader = PacketReader.new(rename_payload(987_654_321_012, "Kit Brinny"))

      assert {:ok, %ClientCharacterRename{character_id: 987_654_321_012, name: "Kit Brinny"}, _} =
               ClientCharacterRename.read(reader)
    end

    test "read/1 fails on truncated data" do
      payload = rename_payload(7, "Kit Brinny")
      cut = binary_part(payload, 0, byte_size(payload) - 3)
      assert {:error, _} = ClientCharacterRename.read(PacketReader.new(cut))
      assert {:error, _} = ClientCharacterRename.read(PacketReader.new(<<1, 2, 3>>))
    end
  end

  describe "ServerCharacterRenameResult" do
    test "opcode/0" do
      assert ServerCharacterRenameResult.opcode() == :server_character_rename_result
    end

    test "write/2 writes the result in 6 bits, then the character id and the name" do
      packet = %ServerCharacterRenameResult{result: :ok, character_id: 12_345, name: "Kit"}
      {:ok, writer} = ServerCharacterRenameResult.write(packet, PacketWriter.new())

      reader = PacketReader.new(PacketWriter.to_binary(writer))
      # RenameOk = 0x12: it does not fit the 3 bits NexusForever's model gives the result.
      assert {:ok, 0x12, reader} = PacketReader.read_bits(reader, 6)
      assert {:ok, 12_345, reader} = PacketReader.read_bits(reader, 64)
      assert {:ok, "Kit", _} = PacketReader.read_wide_string(reader)
    end

    test "result_to_code/1 maps every result to its CharacterModifyResult" do
      assert ServerCharacterRenameResult.result_to_code(:ok) == 0x12
      assert ServerCharacterRenameResult.result_to_code(:failed) == 0x0D
      assert ServerCharacterRenameResult.result_to_code(:internal) == 0x0E
      assert ServerCharacterRenameResult.result_to_code(:invalid_name) == 0x0F
      assert ServerCharacterRenameResult.result_to_code(:name_taken) == 0x10
      assert ServerCharacterRenameResult.result_to_code(:no_currency) == 0x13
      assert ServerCharacterRenameResult.result_to_code(:character_online) == 0x2B
    end
  end

  describe "ClientCharacterCreate" do
    # Bit-packed with no alignment: creation id (32), name, path (3 bits), customisation
    # count (32), labels, values, bone count (32), bones.
    defp create_payload(creation_id, name, path, labels, values, bones) do
      writer =
        PacketWriter.new()
        |> PacketWriter.write_uint32_bits(creation_id)
        |> PacketWriter.write_wide_string(name)
        |> PacketWriter.write_bits(path, 3)
        |> PacketWriter.write_uint32_bits(length(labels))

      writer = Enum.reduce(labels, writer, &PacketWriter.write_uint32_bits(&2, &1))
      writer = Enum.reduce(values, writer, &PacketWriter.write_uint32_bits(&2, &1))
      writer = PacketWriter.write_uint32_bits(writer, length(bones))
      writer = Enum.reduce(bones, writer, &PacketWriter.write_float32_bits(&2, &1))

      writer |> PacketWriter.flush_bits() |> PacketWriter.to_binary()
    end

    test "opcode/0" do
      assert ClientCharacterCreate.opcode() == :client_character_create
    end

    test "read/1 parses a creation request without customisation" do
      payload = create_payload(7, "TestHero", 2, [], [], [])

      assert {:ok, packet, _} = ClientCharacterCreate.read(PacketReader.new(payload))
      assert packet.character_creation_id == 7
      assert packet.name == "TestHero"
      assert packet.path == 2
      assert packet.labels == []
      assert packet.values == []
      assert packet.bones == []
    end

    test "read/1 parses customisation labels, values and bones" do
      payload = create_payload(21, "Styled", 3, [1, 2, 3], [10, 20, 30], [0.5, 1.0, -0.5])

      assert {:ok, packet, _} = ClientCharacterCreate.read(PacketReader.new(payload))
      assert packet.character_creation_id == 21
      assert packet.path == 3
      assert packet.labels == [1, 2, 3]
      assert packet.values == [10, 20, 30]
      assert packet.bones == [0.5, 1.0, -0.5]
    end

    test "read/1 fails on truncated data" do
      payload = create_payload(7, "TestHero", 2, [1], [2], [1.0])
      cut = binary_part(payload, 0, byte_size(payload) - 3)
      assert {:error, _} = ClientCharacterCreate.read(PacketReader.new(cut))
    end

    test "customization_to_map/1 pairs labels with values and keeps the bones" do
      packet = %ClientCharacterCreate{labels: [1, 2], values: [10, 20], bones: [1.0, 2.0]}
      map = ClientCharacterCreate.customization_to_map(packet)

      assert map.customizations == %{1 => 10, 2 => 20}
      assert map.labels == [1, 2]
      assert map.values == [10, 20]
      assert map.bones == [1.0, 2.0]
    end
  end

  describe "ServerCharacterCreate" do
    test "opcode/0" do
      assert ServerCharacterCreate.opcode() == :server_character_create
    end

    test "write/2 writes character id, world id and the 3-bit CharacterModifyResult" do
      {:ok, writer} = ServerCharacterCreate.write(ServerCharacterCreate.success(12_345, 426), PacketWriter.new())

      # CreateOk = 0x03
      assert <<12_345::little-64, 426::little-32, 0x03>> = PacketWriter.to_binary(writer)
    end

    test "failure/1 carries no character" do
      {:ok, writer} = ServerCharacterCreate.write(ServerCharacterCreate.failure(:name_taken), PacketWriter.new())

      # CreateFailed_UniqueName = 0x06
      assert <<0::little-64, 0::little-32, 0x06>> = PacketWriter.to_binary(writer)
    end

    test "result_to_code/1 maps every result to its CharacterModifyResult" do
      assert ServerCharacterCreate.result_to_code(:success) == 0x03
      assert ServerCharacterCreate.result_to_code(:name_taken) == 0x06
      assert ServerCharacterCreate.result_to_code(:max_characters) == 0x09
      assert ServerCharacterCreate.result_to_code(:invalid_name) == 0x0A
      assert ServerCharacterCreate.result_to_code(:invalid_faction) == 0x0B
      assert ServerCharacterCreate.result_to_code(:server_error) == 0x0C
    end
  end
end
