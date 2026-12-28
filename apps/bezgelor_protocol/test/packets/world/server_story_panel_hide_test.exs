defmodule BezgelorProtocol.Packets.World.ServerStoryPanelHideTest do
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorProtocol.Opcode
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.ServerStoryPanelHide

  test "the message is its opcode, 0x0759, with no payload" do
    {:ok, writer} = ServerStoryPanelHide.write(%ServerStoryPanelHide{}, PacketWriter.new())
    assert PacketWriter.to_binary(writer) == <<>>
    assert Opcode.to_integer(ServerStoryPanelHide.opcode()) == 0x0759
  end
end
