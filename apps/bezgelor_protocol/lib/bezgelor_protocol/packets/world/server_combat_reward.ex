defmodule BezgelorProtocol.Packets.World.ServerCombatReward do
  @moduledoc """
  ServerCombatReward (0x0919): a currency's new total (NexusForever
  `CurrencyManager.CurrencyAmountUpdate`), also used for combat momentum.

  Layout (NexusForever `ServerCombatReward`, bit-packed):

  ```
  stat             : 5 bits - CurrencyType - 1 (0 = Credits), or a CombatMomentum (23-28)
  new_value        : uint64 - the currency's new total, or the momentum's count
  combat_reward_id : uint32 - CombatReward row of a momentum: its text and voice (client 0x3c7ac0)
  target_unit_id   : uint32
  ```
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type t :: %__MODULE__{
          stat: non_neg_integer(),
          new_value: non_neg_integer(),
          combat_reward_id: non_neg_integer(),
          target_unit_id: non_neg_integer()
        }

  defstruct stat: 0, new_value: 0, combat_reward_id: 0, target_unit_id: 0

  @doc "The `stat` for a NexusForever CurrencyType (1 Credits -> 0)."
  @spec currency_stat(pos_integer()) :: non_neg_integer()
  def currency_stat(currency_type) when currency_type >= 1, do: currency_type - 1

  @doc "The packet for a currency (CurrencyType id) now at `amount`."
  @spec currency(pos_integer(), non_neg_integer()) :: t()
  def currency(currency_type, amount),
    do: %__MODULE__{stat: currency_stat(currency_type), new_value: amount}

  @impl true
  def opcode, do: :server_combat_reward

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.stat, 5)
     |> PacketWriter.write_uint64(p.new_value)
     |> PacketWriter.write_uint32(p.combat_reward_id)
     |> PacketWriter.write_uint32(p.target_unit_id)}
  end
end
