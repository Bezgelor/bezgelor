defmodule BezgelorProtocol.Packets.World.ServerUnitStatBonus do
  @moduledoc """
  Server message 0x093D (not named by NexusForever; named here for what the client does with it): what
  is added to a unit's own value of a stat.

  `unit_id` uint32, `stat` 5 bits, `base` float, `value` float (WildStar64 unpack 0x140097690). The
  handler (HandleGameMessage case 0x093D, 0x1403ed56a) looks the unit up and stores the two floats in
  a table of pairs by stat (`unit + 0xBE8 + 8 * stat`, stats 0 to 26).

  For stat 21 (InterruptArmour) the second float (`unit + 0xC94`) is part of the unit's maximum: the
  client's `Unit:GetInterruptArmorMax` (0x140653fc0, 0x14045e720) is property 44
  InterruptArmor_Threshold plus this value. A player has no property 44, so without this message the
  maximum is 0; the client then clamps every stat 21 update to 0 (0x1403d9fdb) and its unit frames
  show no interrupt armor (TargetFrame.lua `UpdateInterruptArmor`). No reader of the first float was
  found; it is sent as the same amount.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, stat: 0, value: 0.0

  @impl true
  def opcode, do: :server_unit_stat_bonus

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_bits(p.stat, 5)
     |> PacketWriter.write_float32_bits(p.value / 1)
     |> PacketWriter.write_float32_bits(p.value / 1)}
  end
end
