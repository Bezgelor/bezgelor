defmodule BezgelorProtocol.Packets.World.ServerChallengeUpdate do
  @moduledoc """
  ServerChallengeUpdate (0x00C7): the state of challenges (client handler
  0x14048ded0 upserts each by id).

  Layout (client): `count u32`, then per challenge (598 bits): `Id 14, Type 4,
  TargetGroupId u32, QualifyCount u32, QualityTotal u32, CurrentCount u32,
  GoalCount u32, ObjectiveCompletion u32, CurrentTier u32, LastRewardTier u32,
  CompletionCount u32, Unlocked 1, Activated 1, OnCooldown 1, LeftArea 1,
  TimeActivatedDt u32, TimeTotalActive u32, TimeCooldownDt u32,
  TimeTotalCooldown u32, TimeAreaFailDt u32, TimeTotalAreaFail u32,
  TierGoalCount 3 x u32`.

  The client adds its own clock to the three `*Dt` fields, so they are the
  milliseconds **remaining**; the totals are full lengths in ms. `GoalCount`
  is the goal of the tier being worked on, `CurrentTier` the tiers achieved
  (0-3). `TierGoalCount` overrides the table's tier counts the first time the
  client sees the challenge. One challenge per `Type` can be active: an entry
  with `Activated` fills the type's slot (ChallengeUpdated), one without
  clears it.

  A challenge entry is a map with the snake_case names of the fields above.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct challenges: []

  @impl true
  def opcode, do: :server_challenge_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     Enum.reduce(p.challenges, PacketWriter.write_bits(writer, length(p.challenges), 32), &entry(&2, &1))}
  end

  defp entry(w, c) do
    [t0, t1, t2] = Enum.take(Map.get(c, :tier_goals, []) ++ [0, 0, 0], 3)

    w
    |> PacketWriter.write_bits(c.id, 14)
    |> PacketWriter.write_bits(Map.get(c, :type, 0), 4)
    |> u32(Map.get(c, :target_group_id, 0))
    |> u32(Map.get(c, :qualify_count, 0))
    |> u32(Map.get(c, :quality_total, 0))
    |> u32(Map.get(c, :current_count, 0))
    |> u32(Map.get(c, :goal_count, 0))
    |> u32(Map.get(c, :objective_completion, 0))
    |> u32(Map.get(c, :current_tier, 0))
    |> u32(Map.get(c, :last_reward_tier, 0))
    |> u32(Map.get(c, :completion_count, 0))
    |> bit(Map.get(c, :unlocked, true))
    |> bit(Map.get(c, :activated, false))
    |> bit(Map.get(c, :on_cooldown, false))
    |> bit(Map.get(c, :left_area, false))
    |> u32(Map.get(c, :time_activated_dt, 0))
    |> u32(Map.get(c, :time_total_active, 0))
    |> u32(Map.get(c, :time_cooldown_dt, 0))
    |> u32(Map.get(c, :time_total_cooldown, 0))
    |> u32(Map.get(c, :time_area_fail_dt, 0))
    |> u32(Map.get(c, :time_total_area_fail, 0))
    |> u32(t0)
    |> u32(t1)
    |> u32(t2)
  end

  defp u32(w, v), do: PacketWriter.write_bits(w, max(trunc(v), 0), 32)
  defp bit(w, v), do: PacketWriter.write_bits(w, if(v, do: 1, else: 0), 1)
end

defmodule BezgelorProtocol.Packets.World.ServerChallengeResult do
  @moduledoc """
  ServerChallengeResult (0x00C6): something happened to a challenge (client
  handler 0x14048e2b0). Layout: `Id 14, Result 5, Data u32` (NF writes Result
  with the wrong width).

  Results (NF `ChallengeResult`, checked against the client's jump table):
  0 Unlock, 1 Activate, 3 Abandon (removes arrows), 4 TimerExpired (with tiers
  achieved: "Time Expired: ... Achieved", else "Failed"), 5 LeftArea (fail),
  6 GenericFail (Data = localized text id), 7 AreaRestriction, 8 Completed
  (Data = the tier reached, 0-based: the client takes Data + 1 and, when that
  is the last tier or the challenge is time-tiered, fires ChallengeTierAchieved
  with it, the rank voice line), 9 TierAchieved (Data = tier index, 0-based), 10 TypeAlreadyActive (Data = the active challenge of that type),
  11 CooldownActive, 12 LeftAreaWarning, 13 ResetAll, 16 Remove, 17
  JoinedRaid (fail).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @results %{
    unlock: 0,
    activate: 1,
    abandon: 3,
    timer_expired: 4,
    left_area: 5,
    generic_fail: 6,
    area_restriction: 7,
    completed: 8,
    tier_achieved: 9,
    type_already_active: 10,
    cooldown_active: 11,
    left_area_warning: 12,
    reset_all: 13,
    remove: 16,
    joined_raid: 17
  }

  defstruct challenge_id: 0, result: :activate, data: 0

  @doc "The Result value of a result atom (or an integer as is)."
  def result(r) when is_integer(r), do: r
  def result(r), do: Map.fetch!(@results, r)

  @impl true
  def opcode, do: :server_challenge_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.challenge_id, 14)
     |> PacketWriter.write_bits(result(p.result), 5)
     |> PacketWriter.write_bits(p.data, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerChallengeShared do
  @moduledoc """
  ServerChallengeShared (0x00A9): another player shared a challenge; the
  client prompts (ChallengeShared, timeout GameFormula 1046 = 30 s) whatever its
  preference is, so the server sends none to a player who accepts or rejects
  them unasked (ClientOptions type 1). Layout: `Id 14, SharerUnitId u32`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct challenge_id: 0, sharer_unit_id: 0

  @impl true
  def opcode, do: :server_challenge_shared

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.challenge_id, 14)
     |> PacketWriter.write_bits(p.sharer_unit_id, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerChallengeShareTimeout do
  @moduledoc "ServerChallengeShareTimeout (0x00AA): the share prompt expired. Layout: `Id 14`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct challenge_id: 0

  @impl true
  def opcode, do: :server_challenge_share_timeout

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_bits(writer, p.challenge_id, 14)}
end

defmodule BezgelorProtocol.Packets.World.ClientChallengeChoice do
  @moduledoc """
  ClientChallengeChoice (0x00C5), from the client's pack function 0x14008a210:
  `ChallengeId 14, Choice 5, Data u32` (the client always sends 0).

  Choices (NF `ChallengeChoice`): 1 Activate (`ChallengesLib.Activate`, the
  Start/Retry buttons), 2 Abandon, 14 AcceptShared, 15 RejectShared.
  """

  alias BezgelorProtocol.PacketReader

  @choices %{1 => :activate, 2 => :abandon, 14 => :accept_shared, 15 => :reject_shared}

  @doc "Read the message: `{:ok, %{challenge_id, choice, data}}` (choice an atom, or the raw value)."
  @spec read(binary()) :: {:ok, map()} | {:error, term()}
  def read(payload) do
    r = PacketReader.new(payload)

    with {:ok, id, r} <- PacketReader.read_bits(r, 14),
         {:ok, choice, r} <- PacketReader.read_bits(r, 5),
         {:ok, data, _r} <- PacketReader.read_bits(r, 32) do
      {:ok, %{challenge_id: id, choice: Map.get(@choices, choice, choice), data: data}}
    end
  end
end
