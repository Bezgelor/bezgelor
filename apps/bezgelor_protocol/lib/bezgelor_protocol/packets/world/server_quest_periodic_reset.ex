defmodule BezgelorProtocol.Packets.World.ServerQuestPeriodicReset do
  @moduledoc """
  ServerQuestPeriodicReset (0x0362): a new quest day began while the player is online.

  ```
  daily_random_seed : uint64
  reset_flags       : 4 bits (1 daily, 2 weekly, 4 monthly, 8 yearly)
  ```

  The client (handler 0x140611e30) does nothing when the seed is the one it holds (ServerQuestInit's).
  Otherwise it keeps the new one, draws every rotating quest again (0x140489aa0) and forgets, in a group's
  count of finished quests, those whose repeat period is among the flags; then it fires the Lua event
  `QuestPeriodicReset(daily, weekly, monthly, yearly)`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type t :: %__MODULE__{daily_random_seed: non_neg_integer(), reset_flags: 0..15}

  defstruct daily_random_seed: 0, reset_flags: 0

  @impl true
  def opcode, do: :server_quest_periodic_reset

  @impl true
  def write(%__MODULE__{} = packet, writer) do
    writer =
      writer
      |> PacketWriter.write_uint64(packet.daily_random_seed)
      |> PacketWriter.write_bits(packet.reset_flags, 4)

    {:ok, writer}
  end
end
