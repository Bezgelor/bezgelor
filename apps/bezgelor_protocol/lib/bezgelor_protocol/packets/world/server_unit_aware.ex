defmodule BezgelorProtocol.Packets.World.ServerUnitAware do
  @moduledoc """
  ServerUnitAware (0x0879): the client plays the creature's "aware" sound and runs its
  OnAware action set (handler 0x1403dc300, which reads only the first word). Retail captures
  show it sent when a creature is first hit, before ServerUnitTagOwner, with the hitter as
  the second word (quanticascience); the client does not use that word.

  The client also ends the visual effects the creature appeared with, those of a unit that is nothing else included, so
  the zone sends it only for a creature that fights (`BezgelorWorld.Zone.Loot`).

  `unit_id` uint32, `other_id` uint32.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, other_id: 0

  @impl true
  def opcode, do: :server_unit_aware

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_uint32(p.other_id)}
  end
end
