defmodule BezgelorProtocol.Packets.World.ServerForceKickTest do
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.Packets.World.ServerForceKick

  test "the reason is five bits" do
    {:ok, w} =
      ServerForceKick.write(%ServerForceKick{reason: 19}, BezgelorProtocol.PacketWriter.new())

    assert BezgelorProtocol.PacketWriter.to_binary(w) == <<19>>
  end

  test "an administrator's kick, a suspension and a flood each get the client's text for them" do
    assert ServerForceKick.for_disconnect("Kicked by administrator") == 6
    assert ServerForceKick.for_disconnect("Server-wide kick by administrator") == 6
    assert ServerForceKick.for_disconnect("Your account has been banned") == 19
    assert ServerForceKick.for_disconnect("Your account has been suspended") == 19
    assert ServerForceKick.for_disconnect(:packet_flood) == 19
    assert ServerForceKick.for_disconnect(:zone_not_loaded) == 15
  end
end
