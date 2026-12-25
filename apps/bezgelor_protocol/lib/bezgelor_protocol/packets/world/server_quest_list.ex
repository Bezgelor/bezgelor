defmodule BezgelorProtocol.Packets.World.ServerQuestList do
  @moduledoc """
  ServerQuestInit (0x035F): the full quest log, sent on world entry.

  Layout verified against the client's own unpack function (WildStar64.exe
  0x14008f2d0) and NexusForever `ServerQuestInit.Write`; all fields bit-packed:

  ```
  completed_count : uint32
  completed       : [QuestId(15), CompletedToday(1)] * completed_count
  inactive_count  : uint32
  inactive        : [QuestId(15), State(4)] * inactive_count
  active_count    : uint32
  active          : [QuestActive] * active_count
  daily_seed      : uint64

  QuestActive:
    QuestId(15), State(4), QuestObjectiveId uint32, Flags uint32,
    objective_count uint32, Progress uint32 * objective_count,
    QuestTimeElapsed uint32, TimeElapsed uint32 * objective_count
  ```

  `State` is NexusForever's QuestState: 1 Accepted, 2 Achieved, 3 Completed,
  4 Botched, 5 Mentioned, 6 Abandoned, 7 Ignored. `Flags` is QuestStateFlags
  (0x02 Tracked). `QuestObjectiveId` is the row drawn for the quest's objective of
  type 31 (a work order), which the client then shows in its place (0x1405fbdc0); 0 for
  every other quest, as NexusForever sends for all.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @type active_quest :: %{
          required(:quest_id) => non_neg_integer(),
          required(:state) => atom() | non_neg_integer(),
          optional(:quest_objective_id) => non_neg_integer(),
          optional(:flags) => non_neg_integer(),
          optional(:timer) => non_neg_integer(),
          optional(:objectives) => [non_neg_integer() | %{current: non_neg_integer()}]
        }

  @type completed_quest ::
          non_neg_integer() | %{quest_id: non_neg_integer(), completed_today: boolean()}

  @type t :: %__MODULE__{
          completed: [completed_quest()],
          inactive: [%{quest_id: non_neg_integer(), state: non_neg_integer()}],
          active: [active_quest()],
          daily_random_seed: non_neg_integer()
        }

  defstruct completed: [], inactive: [], active: [], daily_random_seed: 0

  @impl true
  def opcode, do: :server_quest_list

  @impl true
  def write(%__MODULE__{} = packet, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(length(packet.completed))
      |> then(fn w -> Enum.reduce(packet.completed, w, &write_completed/2) end)
      |> PacketWriter.write_uint32(length(packet.inactive))
      |> then(fn w ->
        Enum.reduce(packet.inactive, w, fn quest, w ->
          w
          |> PacketWriter.write_bits(quest.quest_id, 15)
          |> PacketWriter.write_bits(quest_state(quest.state), 4)
        end)
      end)
      |> PacketWriter.write_uint32(length(packet.active))
      |> then(fn w -> Enum.reduce(packet.active, w, &write_active/2) end)
      |> PacketWriter.write_uint64(packet.daily_random_seed)

    {:ok, writer}
  end

  defp write_completed(%{quest_id: quest_id} = quest, writer) do
    writer
    |> PacketWriter.write_bits(quest_id, 15)
    |> PacketWriter.write_bits(if(Map.get(quest, :completed_today, false), do: 1, else: 0), 1)
  end

  defp write_completed(quest_id, writer) when is_integer(quest_id),
    do: write_completed(%{quest_id: quest_id}, writer)

  defp write_active(quest, writer) do
    objectives = Map.get(quest, :objectives, [])

    writer =
      writer
      |> PacketWriter.write_bits(quest.quest_id, 15)
      |> PacketWriter.write_bits(quest_state(quest.state), 4)
      |> PacketWriter.write_uint32(Map.get(quest, :quest_objective_id, 0))
      |> PacketWriter.write_uint32(Map.get(quest, :flags, 0))
      |> PacketWriter.write_uint32(length(objectives))

    writer =
      Enum.reduce(objectives, writer, fn obj, w ->
        PacketWriter.write_uint32(w, progress(obj))
      end)

    writer = PacketWriter.write_uint32(writer, Map.get(quest, :timer, 0))
    # Objective timers: NexusForever always sends 0.
    Enum.reduce(objectives, writer, fn _obj, w -> PacketWriter.write_uint32(w, 0) end)
  end

  defp progress(value) when is_integer(value), do: value
  defp progress(obj), do: Map.get(obj, :current, 0)

  # NexusForever QuestState; legacy atoms are still accepted.
  defp quest_state(state) when is_integer(state), do: state
  defp quest_state(:accepted), do: 1
  defp quest_state(:complete), do: 2
  defp quest_state(:achieved), do: 2
  defp quest_state(:failed), do: 4
  defp quest_state(_), do: 1
end
