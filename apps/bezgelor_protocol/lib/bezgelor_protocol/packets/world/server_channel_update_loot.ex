defmodule BezgelorProtocol.Packets.World.ServerChannelUpdateLoot do
  @moduledoc """
  ServerChannelUpdateLoot (0x00DD): money looted, or paid by a quest, for the
  loot chat channel. Sent before the new total's ServerCombatReward.
  NexusForever sends it from `CurrencyManager.CurrencyAddAmount` with `isLoot`.

  `currency_id` 4 bits (CurrencyType, 1 = Credits), `amount` uint64,
  `signature_bonus` uint64.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct currency_id: 1, amount: 0, signature_bonus: 0

  @impl true
  def opcode, do: :server_channel_update_loot

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.currency_id, 4)
     |> PacketWriter.write_uint64(p.amount)
     |> PacketWriter.write_uint64(p.signature_bonus)}
  end
end
