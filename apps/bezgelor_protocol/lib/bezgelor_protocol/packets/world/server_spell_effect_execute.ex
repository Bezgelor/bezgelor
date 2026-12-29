defmodule BezgelorProtocol.Packets.World.ServerSpellEffectExecute do
  @moduledoc """
  ServerSpellEffectExecute (0x07F5): carry out an effect of a cast now, one its ServerSpellGo listed with a DelayTime.
  The client keeps such an effect and does nothing with it by itself (WildStar64 1.7.8.16042, 0x1405d6880: only a
  DelayTime of 0 is carried out as the Go comes); this message finds the cast, the target's entry and the effect, and
  runs it (0x1403ee277).

  `server_unique_id` uint32 (the cast), `unit_id` uint32 (the target), `effect_unique_id` uint32 (as in the Go; read by
  0x140080bf0). NexusForever knows the opcode only.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct server_unique_id: 0, unit_id: 0, effect_unique_id: 0

  @impl true
  def opcode, do: :server_spell_effect_execute

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.server_unique_id)
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_uint32(p.effect_unique_id)}
  end
end
