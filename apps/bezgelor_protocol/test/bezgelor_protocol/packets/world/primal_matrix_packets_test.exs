defmodule BezgelorProtocol.Packets.World.PrimalMatrixPacketsTest do
  @moduledoc "The two Primal Matrix messages, by the layouts of the client's pack and unpack functions."
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{Opcode, PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.{ClientPrimalMatrixSave, ServerPrimalMatrixUpdate}

  defp read(payload), do: ClientPrimalMatrixSave.read(PacketReader.new(payload))

  test "ClientPrimalMatrixSave: a count, the node ids, then how many times each (0x0072)" do
    assert {:ok, 0x0072} == {:ok, Opcode.to_integer(:client_primal_matrix_save)}

    payload = <<2::little-32, 1::little-32, 13::little-32, 1, 3>>
    assert {:ok, %ClientPrimalMatrixSave{additions: [{1, 1}, {13, 3}]}, _} = read(payload)
    assert {:ok, %ClientPrimalMatrixSave{additions: []}, _} = read(<<0::32>>)
    assert {:error, _} = read(binary_part(payload, 0, byte_size(payload) - 1))
  end

  test "a count no board has is refused before anything is read" do
    assert {:error, {:too_many_nodes, 137}} = read(<<137::little-32>>)
    assert {:error, {:too_many_nodes, 0xFFFFFFFF}} = read(<<0xFFFFFFFF::little-32>>)
  end

  test "ServerPrimalMatrixUpdate: the whole board and its AMP power (0x06DF)" do
    packet = %ServerPrimalMatrixUpdate{nodes: %{13 => 3, 1 => 1}, amp_power: 2}
    {:ok, writer} = ServerPrimalMatrixUpdate.write(packet, PacketWriter.new())

    assert PacketWriter.to_binary(writer) ==
             <<2::little-32, 1::little-32, 13::little-32, 1, 3, 2::little-32>>
  end
end
