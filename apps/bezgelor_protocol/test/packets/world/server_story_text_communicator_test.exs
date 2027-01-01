defmodule BezgelorProtocol.Packets.World.ServerStoryTextCommunicatorTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.{ServerStoryPanelCustomShow, ServerStoryTextCommunicator}

  defp bits(packet) do
    {:ok, writer} = ServerStoryTextCommunicator.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  # GitHub #3907: Spigo's "Thanks, $(player.name)." came out as "Thanks, .", for the line named nobody.
  test "the player a line speaks to goes between the text and the speaker (NexusForever's StoryMessage)" do
    player = %{guid: 0x1234, name: "Ab", level: 25, race: 1, class: 2, faction: 167, path: 3}
    actor = ServerStoryPanelCustomShow.player_actor(player, "player")

    packet = %ServerStoryTextCommunicator{
      text_id: 243_371,
      creature_id: 27_647,
      duration_ms: 10_000,
      actors: [actor]
    }

    expected =
      PacketWriter.new()
      |> PacketWriter.write_bits(243_371, 32)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 8)
      |> PacketWriter.write_bits(3, 3)
      |> PacketWriter.write_bits(0x1234, 32)
      |> PacketWriter.write_wide_string("Ab")
      |> PacketWriter.write_bits(25, 32)
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_bits(167, 14)
      |> PacketWriter.write_bits(3, 3)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_string("player")
      |> PacketWriter.write_bits(27_647, 18)
      |> PacketWriter.write_bits(10_000, 32)
      |> PacketWriter.write_bits(0, 7)

    assert bits(packet) == PacketWriter.to_binary(expected)
  end

  test "a line to nobody in particular carries no actor: 129 bits" do
    assert <<243_371::little-32, 0::32, 0::8, _::binary-size(8)>> =
             bits(%ServerStoryTextCommunicator{text_id: 243_371, creature_id: 27_647})
  end
end
