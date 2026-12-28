defmodule BezgelorProtocol.Packets.World.ClientPrimalMatrixSave do
  @moduledoc """
  ClientPrimalMatrixSave (0x0072): the Primal Matrix window's Save, the nodes bought since the last
  ServerPrimalMatrixUpdate. The name is ours; the layout is the client's pack function (0x14008be20,
  sizes 0x14008bdf0), its content 0x1406e6910.

  ```
  count  : uint32
  nodes  : uint32 * count   PrimalMatrixNode ids
  added  : uint8 * count    how many times each was bought
  ```
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  # The board has 136 nodes.
  @max_nodes 136

  defstruct additions: []

  @impl true
  def opcode, do: :client_primal_matrix_save

  @impl true
  def read(reader) do
    with {:ok, count, reader} when count <= @max_nodes <- PacketReader.read_uint32(reader),
         {:ok, nodes, reader} <- repeat(reader, count, 32, []),
         {:ok, added, reader} <- repeat(reader, count, 8, []) do
      {:ok, %__MODULE__{additions: Enum.zip(nodes, added)}, reader}
    else
      {:ok, count, _reader} -> {:error, {:too_many_nodes, count}}
      error -> error
    end
  end

  defp repeat(reader, 0, _bits, acc), do: {:ok, Enum.reverse(acc), reader}

  defp repeat(reader, n, bits, acc) do
    with {:ok, value, reader} <- PacketReader.read_bits(reader, bits),
         do: repeat(reader, n - 1, bits, [value | acc])
  end
end
