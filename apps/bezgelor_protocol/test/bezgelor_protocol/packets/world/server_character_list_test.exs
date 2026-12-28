defmodule BezgelorProtocol.Packets.World.ServerCharacterListTest do
  @moduledoc """
  Unit tests for ServerCharacterList. The wire format is bit-packed (NexusForever
  writes everything without byte alignment) and is checked against the real client
  in test/client_oracle/pregame_packets_test.exs; these tests cover the struct and
  `from_characters/3` mapping.
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.ServerCharacterList
  alias BezgelorProtocol.Packets.World.ServerCharacterList.CharacterEntry
  alias BezgelorProtocol.{Appearance, CharacterListReader, PacketWriter}

  defp db_character(overrides \\ []) do
    Map.merge(
      %{
        id: 100,
        name: "DBChar",
        sex: 0,
        race: 1,
        class: 1,
        active_path: 2,
        faction_id: 167,
        level: 30,
        world_id: 426,
        world_zone_id: 50,
        last_online: nil,
        appearance: nil
      },
      Map.new(overrides)
    )
  end

  test "opcode/0" do
    assert ServerCharacterList.opcode() == :server_character_list
  end

  describe "write/2" do
    test "starts with the 64-bit server time, then the 32-bit character count" do
      packet = %ServerCharacterList{server_time: 1_700_000_000_000, characters: []}
      assert {:ok, writer} = ServerCharacterList.write(packet, PacketWriter.new())

      assert <<1_700_000_000_000::little-64, 0::little-32, _rest::binary>> =
               PacketWriter.to_binary(writer)
    end

    test "a character adds bytes after the count" do
      entry = %CharacterEntry{id: 7, name: "A", sex: 0, race: 1, class: 1, faction: 167, level: 1}
      empty = %ServerCharacterList{server_time: 5}
      one = %ServerCharacterList{server_time: 5, characters: [entry]}

      {:ok, w0} = ServerCharacterList.write(empty, PacketWriter.new())
      {:ok, w1} = ServerCharacterList.write(one, PacketWriter.new())
      b0 = PacketWriter.to_binary(w0)
      b1 = PacketWriter.to_binary(w1)

      assert byte_size(b1) > byte_size(b0)
      assert <<5::little-64, 1::little-32, 7::little-64, _::binary>> = b1
    end
  end

  describe "from_characters/3" do
    test "builds an entry from a database character" do
      packet = ServerCharacterList.from_characters([db_character()])

      assert packet.max_characters == 12
      assert [entry] = packet.characters
      assert entry.id == 100
      assert entry.name == "DBChar"
      assert entry.race == 1
      assert entry.faction == 167
      assert entry.path == 2
      assert entry.level == 30
      assert entry.world_id == 426
      assert entry.world_zone_id == 50
    end

    test "honours the maximum number of characters" do
      assert ServerCharacterList.from_characters([], 24).max_characters == 24
    end

    test "days since last login are negative (NexusForever format)" do
      yesterday = DateTime.add(DateTime.utc_now(), -86_400, :second)

      [entry] =
        ServerCharacterList.from_characters([db_character(last_online: yesterday)]).characters

      assert_in_delta entry.last_logged_out_days, -1.0, 0.01
    end

    test "a stored gear mask of -1 means everything visible (all 32 bits set)" do
      [entry] = ServerCharacterList.from_characters([db_character(gear_mask: -1)]).characters
      assert entry.gear_mask == 0xFFFFFFFF
    end

    test "gear visuals are taken from the gear option by character id" do
      gear = %ServerCharacterList.ItemVisual{slot: 2, display_id: 1500}

      packet =
        ServerCharacterList.from_characters([db_character()], 12, %{gear: %{100 => [gear]}})

      assert [%{gear: [^gear]}] = packet.characters
    end
  end

  # The client wears the numbers after the gear mask as items (#1463). Label 1 of a look is an item too, a
  # chest, so a look sent there hid the equipped chest. Every character here has such a look.
  describe "the worn costume" do
    @look %{
      labels: [1, 2, 3, 4, 7, 25],
      values: [6, 2, 1, 6, 1, 4],
      bones: [0.0, 0.5],
      visuals: [%{slot: 26, display_id: 204}]
    }
    @chest %ServerCharacterList.ItemVisual{slot: 1, display_id: 8163}

    defp sent(costume) do
      packet =
        ServerCharacterList.from_characters(
          [db_character(appearance: @look)],
          12,
          %{
            gear: %{100 => [@chest]},
            costumes: %{100 => costume}
          }
        )

      {:ok, writer} = ServerCharacterList.write(packet, PacketWriter.new())
      [character] = writer |> PacketWriter.to_binary() |> CharacterListReader.characters()
      character
    end

    defp costume(pieces, mask \\ 0x7F),
      do: %{
        index: 0,
        visibility_mask: mask,
        items:
          Map.new(pieces, fn {slot, item, dye} -> {slot, %{item2_id: item, dye_data: dye}} end)
      }

    test "none worn: nothing is sent, and the gear, face and body stay" do
      character = sent(nil)
      assert {character.costume_items, character.costume_dyes} == {[], []}
      assert character.gear == [{1, 8163, 0}]
      assert character.appearance == [{26, 204, 0}]
      assert character.bones == 2
    end

    test "a full costume: its seven items, in the client's order" do
      character = sent(costume(for slot <- 6..0//-1, do: {slot, 1000 + slot, 0}))
      assert character.costume_items == [1000, 1001, 1002, 1003, 1004, 1005, 1006]
      assert character.costume_dyes == [0, 0, 0, 0, 0, 0, 0]
    end

    test "part of a costume: the empty slots are 0, stored or not" do
      character = sent(costume([{1, 1128, 0}, {3, 0, 0}, {6, 39_208, 0}]))
      assert character.costume_items == [0, 1128, 0, 0, 0, 0, 39_208]
      assert character.costume_dyes == [0, 0, 0, 0, 0, 0, 0]
    end

    test "hidden slots: the mask says so, and each item keeps its place" do
      character = sent(costume([{0, 1, 0}, {4, 1129, 0}], 0b1101110))
      assert character.gear_mask == 0b1101110
      assert character.costume_items == [1, 0, 0, 0, 1129, 0, 0]
      # All of it hidden, not all of it shown (what a 0 in the character's own row means).
      assert sent(costume([{0, 1, 0}], 0)).gear_mask == 0
      assert sent(nil).gear_mask == 0xFFFF_FFFF
    end

    test "dyes: the packed value of each slot, an empty slot's too" do
      dye = Appearance.pack_dye_data([6, 44, 0])

      # What the client takes apart (0x140445140): a flag in the top bit, then three ramps of 10 bits.
      assert dye == 0x8000_0000 + 44 * 1024 + 6

      character = sent(costume([{0, 1, dye}, {2, 0, 0xBFFF_FFFF}]))
      assert character.costume_items == [1, 0, 0, 0, 0, 0, 0]
      assert character.costume_dyes == [dye, 0, 0xBFFF_FFFF, 0, 0, 0, 0]
    end
  end
end
