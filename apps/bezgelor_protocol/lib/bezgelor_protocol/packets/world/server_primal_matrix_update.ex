defmodule BezgelorProtocol.Packets.World.ServerPrimalMatrixUpdate do
  @moduledoc """
  ServerPrimalMatrixUpdate (0x06DF): every Primal Matrix node the character bought. The client clears its
  board first (0x1404d6af0), so this is always the whole list, and stops reading it at a node id it does
  not know. It fires PrimalMatrixUpdated, on which the window drops its pending changes.

  Layout from the client's unpack function (0x140090090):

  ```
  count      : uint32
  nodes      : uint32 * count   PrimalMatrixNode ids
  bought     : uint8 * count    how many times each was bought
  amp_power  : uint32           AMP power the board gives, which the client adds to the level's and to
                                ServerAmpPowerUpdate's (0x1403cdbf0)
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct nodes: %{}, amp_power: 0

  @type t :: %__MODULE__{nodes: %{pos_integer() => pos_integer()}, amp_power: non_neg_integer()}

  @impl true
  def opcode, do: :server_primal_matrix_update

  @impl true
  def write(%__MODULE__{nodes: nodes, amp_power: amp_power}, writer) do
    nodes = Enum.sort(nodes)
    writer = PacketWriter.write_uint32(writer, length(nodes))

    writer =
      Enum.reduce(nodes, writer, fn {id, _count}, w -> PacketWriter.write_uint32(w, id) end)

    writer =
      Enum.reduce(nodes, writer, fn {_id, count}, w -> PacketWriter.write_bits(w, count, 8) end)

    {:ok, PacketWriter.write_uint32(writer, amp_power)}
  end
end
