defmodule BezgelorProtocol.Handler.EntityCommandFallingTest do
  @moduledoc "The movement handler keeps what the client says of its velocity and state (`BezgelorProtocol.Falling`)."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{Falling, PacketWriter}
  alias BezgelorProtocol.Handler.EntityCommandHandler

  defp packet(commands) do
    PacketWriter.new()
    |> PacketWriter.write_uint32(5)
    |> PacketWriter.write_uint32(length(commands))
    |> then(&Enum.reduce(commands, &1, fn write, w -> write.(w) end))
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  defp velocity(w, v),
    do:
      w
      |> PacketWriter.write_bits(8, 5)
      |> PacketWriter.write_packed_vector3(v)
      |> PacketWriter.write_bits(0, 1)

  defp state(w, flags),
    do: w |> PacketWriter.write_bits(24, 5) |> PacketWriter.write_uint32(flags)

  test "a packet in the air leaves the speed of the fall, the next one on the ground takes it away" do
    connection = %{session_data: %{}}

    {:ok, connection} =
      EntityCommandHandler.handle(
        packet([&velocity(&1, {0.0, -20.0, 0.0}), &state(&1, 0x04)]),
        connection
      )

    assert Falling.speed(connection.session_data) == 20.0

    {:ok, connection} = EntityCommandHandler.handle(packet([&state(&1, 0x101)]), connection)
    assert Falling.speed(connection.session_data) == nil
  end
end
