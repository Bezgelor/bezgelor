defmodule BezgelorProtocol.Packets.World.ServerUnitRefresh do
  @moduledoc """
  Server message 0x0892 (not named by NexusForever; named here for what the client does with it): the client works out
  again what the unit offers the player and is marked as, its quest and public event marks among them.

  `unit_id` uint32. The handler (HandleGameMessage case 0x0892, 0x1403ede4c) looks the unit up and sets its "to be worked
  out" mark (unit + 0x18a8), which a ServerUnitFlags sets too, and nothing else. A unit's membership in a public event's
  objective (ServerPublicEventUnitAdd, ServerPublicEventUnitUpdate) does not set it, so a change of that alone shows only
  after the next message that does.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0

  @impl true
  def opcode, do: :server_unit_refresh

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_uint32(writer, p.unit_id)}
end
