defmodule BezgelorProtocol.Packets.World.ServerStoryPanelCustomShowTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerStoryPanelCustomShow

  defp bits(packet) do
    {:ok, writer} = ServerStoryPanelCustomShow.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  test "the text, no random line, no actors, then the sound, type, duration and style (NexusForever's layout)" do
    packet = ServerStoryPanelCustomShow.new(:urgent, 635_000, duration_ms: 4_000)
    assert ServerStoryPanelCustomShow.opcode() == :server_story_panel_custom_show
    assert %ServerStoryPanelCustomShow{panel_type: 6, style: 0} = packet

    # 32 + 32 + 8 + 32 + 32 + 32 + 32 bits = 25 bytes
    <<text::little-32, random::little-32, actors::8, sound::little-32, type::little-32,
      duration::little-32, style::little-32>> = bits(packet)

    assert {text, random, actors, sound, type, duration, style} == {635_000, 0, 0, 0, 6, 4_000, 0}
  end

  test "a player actor for a named token (NexusForever's PlayerActor, StoryTextSourceType 3)" do
    player = %{guid: 0x1234, name: "Ab", level: 25, race: 1, class: 2, faction: 166, path: 3}
    packet = ServerStoryPanelCustomShow.new(:urgent, 318_681, actors: [ServerStoryPanelCustomShow.player_actor(player, "T")])
    {:ok, w} = ServerStoryPanelCustomShow.write(packet, PacketWriter.new())

    expected =
      PacketWriter.new()
      |> PacketWriter.write_bits(318_681, 32)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 8)
      |> PacketWriter.write_bits(3, 3)
      |> PacketWriter.write_bits(0x1234, 32)
      |> PacketWriter.write_wide_string("Ab")
      |> PacketWriter.write_bits(25, 32)
      |> PacketWriter.write_bits(0, 2)
      |> PacketWriter.write_bits(1, 5)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_bits(166, 14)
      |> PacketWriter.write_bits(3, 3)
      |> PacketWriter.write_bits(0, 14)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_string("T")
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(6, 32)
      |> PacketWriter.write_bits(5_000, 32)
      |> PacketWriter.write_bits(0, 32)

    assert PacketWriter.to_binary(w) == PacketWriter.to_binary(expected)
  end

  test "a number for a token: an actor of no creature, whose TokenReplacementValue it is" do
    count = [ServerStoryPanelCustomShow.number("count", 3)]
    packet = ServerStoryPanelCustomShow.new(:center, 339_670, actors: count)
    {:ok, w} = ServerStoryPanelCustomShow.write(packet, PacketWriter.new())

    expected =
      PacketWriter.new()
      |> PacketWriter.write_bits(339_670, 32)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 8)
      # (the union's case 0: a Creature2 id, 18 bits)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.write_bits(0, 18)
      |> PacketWriter.write_bits(3, 32)
      |> PacketWriter.write_string("count")
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(3, 32)
      |> PacketWriter.write_bits(5_000, 32)
      |> PacketWriter.write_bits(0, 32)

    assert PacketWriter.to_binary(w) == PacketWriter.to_binary(expected)
  end

  test "a unit's actor for a named token (NexusForever's CreatureUnitActor, StoryTextSourceType 4)" do
    actor = ServerStoryPanelCustomShow.unit_actor(%{guid: 0x1234, creature_id: 32_746}, "rvl_me")
    packet = ServerStoryPanelCustomShow.new(:default, 302_850, actors: [actor])

    expected =
      PacketWriter.new()
      |> PacketWriter.write_bits(302_850, 32)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 8)
      |> PacketWriter.write_bits(4, 3)
      |> PacketWriter.write_bits(0x1234, 32)
      |> PacketWriter.write_bits(32_746, 18)
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_string("rvl_me")
      |> PacketWriter.write_bits(0, 32)
      |> PacketWriter.write_bits(1, 32)
      |> PacketWriter.write_bits(5_000, 32)
      |> PacketWriter.write_bits(0, 32)

    assert bits(packet) == PacketWriter.to_binary(expected)
  end

  test "a struct with the panel type by name writes its number" do
    packet = %ServerStoryPanelCustomShow{text_id: 634_999, panel_type: :urgent}
    <<_::binary-size(13), type::little-32, duration::little-32, _::binary>> = bits(packet)
    assert {type, duration} == {6, 5_000}
  end

  test "the types by name, or a number as it is" do
    assert ServerStoryPanelCustomShow.new(:center, 1).panel_type == 3
    assert ServerStoryPanelCustomShow.new(:informational, 1).panel_type == 8
    assert ServerStoryPanelCustomShow.panel_type(4) == 4

    assert_raise ArgumentError, ~r/unknown story panel type :loud/, fn ->
      ServerStoryPanelCustomShow.new(:loud, 1)
    end
  end
end
