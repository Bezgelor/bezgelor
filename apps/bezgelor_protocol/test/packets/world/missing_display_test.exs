defmodule BezgelorProtocol.Packets.World.MissingDisplayTest do
  @moduledoc """
  A unit is never sent with a display that the client does not have, wherever the display came from. The client
  looks it up in Creature2DisplayInfo (0x14047c210), and for a missing row it stops its game to write an error
  report: players stood still southeast of Thermock Hold, where a unit with display 21560 was placed.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityVisualUpdate}

  @missing 21_560
  @present 25_001

  defp bytes(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp created(display),
    do:
      bytes(%ServerEntityCreate{
        guid: 1,
        entity_type: 0,
        creature_id: 2368,
        display_info: display
      })

  defp updated(display) do
    packet =
      bytes(%ServerEntityVisualUpdate{unit_id: 1, creature_id: 2368, display_info: display})

    {:ok, read, _reader} = ServerEntityVisualUpdate.read(PacketReader.new(packet))
    read.display_info
  end

  test "a new unit is sent without the missing display" do
    assert created(@missing) == created(0),
           "ServerEntityCreate carries display #{@missing}, which the client does not have"

    refute created(@present) == created(0)
  end

  test "a changed look is sent without the missing display" do
    assert updated(@missing) == 0,
           "ServerEntityVisualUpdate carries display #{@missing}, which the client does not have"

    assert updated(@present) == @present
  end
end
