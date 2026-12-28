defmodule BezgelorProtocol.Packets.World.ServerQuestStateChange do
  @moduledoc """
  ServerQuestStateChange (0x035C): a quest's state changed.

  Layout (NexusForever `ServerQuestStateChange`, bit-packed):

  ```
  quest_id           : 15 bits
  state              : uint32 - QuestState
  quest_objective_id : uint32 - the row drawn for the quest's objective of type 31 (a work
                       order), which the client then shows in its place (0x1405fbdc0); else 0.
                       NexusForever always sends 0
  ```

  QuestState (NexusForever): 0 Unknown, 1 Accepted, 2 Achieved, 3 Completed,
  4 Botched, 5 Mentioned, 6 Abandoned, 7 Ignored.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type t :: %__MODULE__{
          quest_id: non_neg_integer(),
          state: non_neg_integer(),
          quest_objective_id: non_neg_integer()
        }

  defstruct quest_id: 0, state: 0, quest_objective_id: 0

  @impl true
  def opcode, do: :server_quest_state_change

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.quest_id, 15)
     |> PacketWriter.write_uint32(p.state)
     |> PacketWriter.write_uint32(p.quest_objective_id)}
  end
end
