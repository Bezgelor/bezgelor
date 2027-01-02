defmodule BezgelorProtocol.Packets.World.ServerElderPoints do
  @moduledoc """
  ServerElderPoints (0x01A4): a level 50 character gained Elder Points.

  Layout, read from the client's handler (WildStar64.exe 0x1403c9070), bit-packed:

  ```
  gained           : uint32 - everything gained, including the rested and Signature parts
  points           : uint32 - the new progress towards the next Elder Gem
  weekly           : uint32 - the new total earned this week
  rest_amount      : uint32
  signature_amount : uint32
  ```

  Unlike ServerExperienceGained, the client does not add `gained` up: it replaces its two balances by
  `points` and `weekly`. It doesn't pay the gems either: their new total follows in ServerCombatReward.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type t :: %__MODULE__{
          gained: non_neg_integer(),
          points: non_neg_integer(),
          weekly: non_neg_integer(),
          rest_amount: non_neg_integer(),
          signature_amount: non_neg_integer()
        }

  defstruct gained: 0, points: 0, weekly: 0, rest_amount: 0, signature_amount: 0

  @impl true
  def opcode, do: :server_elder_points

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.gained)
     |> PacketWriter.write_uint32(p.points)
     |> PacketWriter.write_uint32(p.weekly)
     |> PacketWriter.write_uint32(p.rest_amount)
     |> PacketWriter.write_uint32(p.signature_amount)}
  end
end
