defmodule BezgelorProtocol.FixedCameraTest do
  @moduledoc """
  A client that fell out of the world leaves its camera behind and says so; the server lets it follow the player
  again when they arrive somewhere (`BezgelorProtocol.FixedCamera`).
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.{
    Connection,
    FixedCamera,
    Opcode,
    PacketReader,
    PacketRegistry,
    PacketWriter
  }

  alias BezgelorProtocol.Handler.GameCameraConstrainedHandler
  alias BezgelorProtocol.Packets.World.ClientGameCameraConstrained

  @moduletag :no_client_data

  @at {1490.5, -1049.25, 1404.0}

  defp report(bit, {x, y, z} \\ @at) do
    PacketWriter.new()
    |> PacketWriter.write_bits(bit, 1)
    |> PacketWriter.write_float32(x)
    |> PacketWriter.write_float32(y)
    |> PacketWriter.write_float32(z)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp handled(payload, session \\ %{character_name: "Faller", world_id: 1229}) do
    {:ok, state} =
      GameCameraConstrainedHandler.handle(payload, %Connection{
        connection_type: :world,
        session_data: session
      })

    state.session_data
  end

  test "one bit and the camera's position, 13 bytes as the client sends them" do
    payload = report(1)
    assert byte_size(payload) == 13

    assert {:ok, %ClientGameCameraConstrained{constrained: true, position: @at}, _} =
             ClientGameCameraConstrained.read(PacketReader.new(payload))

    assert {:ok, %{constrained: false}, _} =
             ClientGameCameraConstrained.read(PacketReader.new(report(0)))

    assert {:error, _} = ClientGameCameraConstrained.read(PacketReader.new(<<1, 2, 3>>))
  end

  test "the message has its handler" do
    assert PacketRegistry.lookup(Opcode.canonical(:client_game_camera_constrained)) ==
             GameCameraConstrainedHandler
  end

  test "a camera left behind follows the player again at the next arrival, once" do
    session = handled(report(1))
    assert FixedCamera.fixed?(session)

    assert {[{:server_resurrection_show, payload}], session} = FixedCamera.arrived(session)
    assert alive?(payload)
    refute FixedCamera.fixed?(session)
    assert {[], ^session} = FixedCamera.arrived(session)
  end

  test "a player put on the ground above, and a report that cannot be read, change nothing" do
    session = %{character_name: "Faller", world_id: 1229}
    assert handled(report(0), session) == session
    assert handled(<<1, 2>>, session) == session
    assert {[], ^session} = FixedCamera.arrived(session)
  end

  test "a login always frees it: the client may have come from a character that fell" do
    assert {[{:server_resurrection_show, payload}], %{}} = FixedCamera.arrived(%{}, true)
    assert alive?(payload)
  end

  # ServerResurrectionShow: ghost, cost and countdown (32 bits each), then `dead`.
  defp alive?(payload) do
    {:ok, 0, reader} = PacketReader.read_uint32(PacketReader.new(payload))
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, 0, reader} = PacketReader.read_uint32(reader)
    {:ok, dead, _} = PacketReader.read_bits(reader, 1)
    dead == 0
  end
end
