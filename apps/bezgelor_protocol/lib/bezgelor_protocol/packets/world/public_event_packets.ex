defmodule BezgelorProtocol.Packets.World.PublicEventData do
  @moduledoc """
  Shared structures of the public event messages (layouts from the client's
  unpack functions, `docs/community/protocol/structs.md`; names after
  NexusForever where its models line up):

  * **objective status** (Struct_14007b2d0): `Status u32` (PublicEventStatus 0
    Inactive, 1 Active, 2 Succeeded, 3 Failed), `Count u32` (the client's
    `GetCount`; a checklist bitmask for types 4 and 18, the owning team for
    contested areas and capture points, the unit's current health for a kill
    objective drawn as a health bar), `DynamicMax u32` (replaces the table's
    `count` when not 0; the unit's max health for a health bar), `Ratio
    float` (0..1, the percent objectives' progress), `State u32` (unknown;
    the client resets it to 3), `DataType 3 bits` and a union chosen by it: 0
    Empty (8 bits, 0), 1 CapturePointDefend / 2 CapturePoint (team, u32), 3
    VirtualItemDepot (`count u32` then `ItemId 14 bits, Count u32` per
    entry). NexusForever names these ObjectiveData / Count (float): off by
    one field (client objective ApplyStatus, vtable slot 0x1b0).
  * **objective** (Struct_14007b490 and the body of ServerPublicEventObjectiveUpdate):
    `ObjectiveId 15 bits`, status, `Busy 1`, `ElapsedTimeMs u32`,
    `NotificationMode u32`, `count u32` + WorldLocation2 ids (u32 each),
    `count u32` + map regions (`WorldSocketId 14, WorldLocation2Id 17`).
  * **stats** (Struct_14007b930): `Mask u32` (bit per PublicEventStat, NF
    `PublicEventStats.StatToBitDictionary`), `count 5 bits` + values (u32,
    in mask bit order).
  * **team stats** (Struct_14007b9e0): `TeamId 14`, stats.
  * **participant stats** (Struct_14007ba50): `TeamId 14`, `UnitId u32`,
    identity (`RealmId 14, CharacterId u64`), `Class u32`, `Path u32`, stats.
  """

  import Bitwise

  alias BezgelorProtocol.PacketWriter

  # NF PublicEventStats.StatToBitDictionary
  @stat_bits %{
    damage: 0,
    hits: 1,
    haters: 2,
    kills: 3,
    deaths: 4,
    healed: 5,
    contributions: 6,
    damage_received: 7,
    healing_received: 8,
    assists: 9,
    saves: 10,
    overhealed: 11,
    overhealing_received: 12,
    medal_points: 13,
    max_multi_kill: 14,
    longest_impulse: 15,
    longest_life: 16,
    kill_streak: 17,
    custom_0: 18,
    custom_1: 19,
    custom_2: 20,
    custom_3: 21,
    custom_4: 22,
    custom_5: 23
  }

  # NF PublicEventStat enum values (ServerPublicEventPersonalStatUpdate.StatType)
  @stat_types %{
    damage: 0,
    hits: 1,
    haters: 2,
    kills: 3,
    deaths: 4,
    healed: 5,
    contributions: 6,
    damage_received: 7,
    healing_received: 8,
    assists: 9,
    saves: 10,
    overhealed: 11,
    overhealing_received: 12,
    medal_points: 13,
    max_multi_kill: 100,
    longest_impulse: 101,
    longest_life: 102,
    kill_streak: 103,
    custom_0: 200,
    custom_1: 201,
    custom_2: 202,
    custom_3: 203,
    custom_4: 204,
    custom_5: 205
  }

  @statuses %{inactive: 0, active: 1, succeeded: 2, failed: 3}

  @doc "The PublicEventStatus value of a status atom (or an integer as is)."
  def status(s) when is_integer(s), do: s
  def status(s), do: Map.fetch!(@statuses, s)

  @doc "Stat atoms in mask-bit order."
  def stat_names, do: @stat_bits |> Enum.sort_by(&elem(&1, 1)) |> Enum.map(&elem(&1, 0))

  @doc "The PublicEventStat value of a stat atom (ServerPublicEventPersonalStatUpdate)."
  def stat_type(s) when is_integer(s), do: s
  def stat_type(s), do: Map.fetch!(@stat_types, s)

  @doc """
  An objective status: `%{status, count, dynamic_max, ratio, state, data_type,
  team, virtual_items}` (missing keys default to 0 / Empty).
  """
  def write_status(writer, s) do
    data_type = Map.get(s, :data_type, 0)

    writer =
      writer
      |> PacketWriter.write_bits(status(Map.get(s, :status, 0)), 32)
      |> PacketWriter.write_bits(Map.get(s, :count, 0), 32)
      |> PacketWriter.write_bits(Map.get(s, :dynamic_max, 0), 32)
      |> PacketWriter.write_float32_bits(Map.get(s, :ratio, 0) / 1)
      |> PacketWriter.write_bits(Map.get(s, :state, 0), 32)
      |> PacketWriter.write_bits(data_type, 3)

    case data_type do
      0 ->
        PacketWriter.write_bits(writer, 0, 8)

      t when t in [1, 2] ->
        PacketWriter.write_bits(writer, Map.get(s, :team, 0), 32)

      3 ->
        items = Map.get(s, :virtual_items, [])

        Enum.reduce(items, PacketWriter.write_bits(writer, length(items), 32), fn {item_id, count}, w ->
          w |> PacketWriter.write_bits(item_id, 14) |> PacketWriter.write_bits(count, 32)
        end)
    end
  end

  @doc """
  An objective: `%{id, status (map, see write_status/2), busy, elapsed_ms,
  notification_mode, locations, map_regions}`.
  """
  def write_objective(writer, o) do
    writer
    |> PacketWriter.write_bits(o.id, 15)
    |> write_status(Map.get(o, :status, %{}))
    |> PacketWriter.write_bits(if(Map.get(o, :busy, false), do: 1, else: 0), 1)
    |> PacketWriter.write_bits(Map.get(o, :elapsed_ms, 0), 32)
    |> PacketWriter.write_bits(Map.get(o, :notification_mode, 0), 32)
    |> write_locations(Map.get(o, :locations, []))
    |> write_map_regions(Map.get(o, :map_regions, []))
  end

  @doc "A count (u32) and WorldLocation2 ids (u32 each)."
  def write_locations(writer, locations) do
    Enum.reduce(locations, PacketWriter.write_bits(writer, length(locations), 32), fn id, w ->
      PacketWriter.write_bits(w, id, 32)
    end)
  end

  @doc "A count (u32) and map regions `{world_socket_id, world_location2_id}`."
  def write_map_regions(writer, regions) do
    Enum.reduce(regions, PacketWriter.write_bits(writer, length(regions), 32), &write_map_region(&2, &1))
  end

  @doc "A map region (31 bits): `{world_socket_id 14, world_location2_id 17}`."
  def write_map_region(writer, {socket, location}) do
    writer |> PacketWriter.write_bits(socket, 14) |> PacketWriter.write_bits(location, 17)
  end

  @doc "Stats: a map of stat atom => value (the mask lists the stats present, values in bit order)."
  def write_stats(writer, stats) do
    present =
      stats
      |> Enum.filter(fn {k, _v} -> Map.has_key?(@stat_bits, k) end)
      |> Enum.sort_by(fn {k, _v} -> @stat_bits[k] end)
      |> Enum.take(31)

    mask = Enum.reduce(present, 0, fn {k, _}, acc -> acc ||| 1 <<< @stat_bits[k] end)

    Enum.reduce(
      present,
      writer |> PacketWriter.write_bits(mask, 32) |> PacketWriter.write_bits(length(present), 5),
      fn {_k, v}, w -> PacketWriter.write_bits(w, max(trunc(v), 0), 32) end
    )
  end

  @doc "Team stats: `%{team, stats}`."
  def write_team_stats(writer, %{team: team, stats: stats}),
    do: writer |> PacketWriter.write_bits(team, 14) |> write_stats(stats)

  @doc "Participant stats: `%{team, unit_id, realm_id, character_id, class, path, stats}`."
  def write_participant(writer, p) do
    writer
    |> PacketWriter.write_bits(p.team, 14)
    |> PacketWriter.write_bits(p.unit_id, 32)
    |> PacketWriter.write_bits(Map.get(p, :realm_id) || BezgelorCore.Realm.id(), 14)
    |> PacketWriter.write_uint64(p.character_id)
    |> PacketWriter.write_bits(Map.get(p, :class, 0), 32)
    |> PacketWriter.write_bits(Map.get(p, :path, 0), 32)
    |> write_stats(Map.get(p, :stats, %{}))
  end

  @doc "A count (u32) and the entries written by `fun`."
  def write_list(writer, list, fun),
    do: Enum.reduce(list, PacketWriter.write_bits(writer, length(list), 32), &fun.(&2, &1))

  @doc "Three u32 reward thresholds (12 bytes)."
  def write_thresholds(writer, thresholds) do
    [a, b, c] = Enum.take(thresholds ++ [0, 0, 0], 3)

    writer
    |> PacketWriter.write_bits(a, 32)
    |> PacketWriter.write_bits(b, 32)
    |> PacketWriter.write_bits(c, 32)
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventStart do
  @moduledoc """
  ServerPublicEventStart (0x0112): the player joined a public event; the
  client creates the event (PublicEventStart) with the objectives listed.

  Layout (client): `PublicEventId 14, PublicEventTeamId 14, ElapsedTimeMs u32,
  Busy 1, count u32 + objectives, count u32 + WorldLocation2 ids (u32),
  RewardType u32 (NF writes 64 bits: wrong), RewardThreshold 3 x u32,
  WorldSocketId 14`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0,
            team: 1,
            elapsed_ms: 0,
            busy: false,
            objectives: [],
            locations: [],
            reward_type: 0,
            reward_thresholds: [0, 0, 0],
            world_socket_id: 0

  @impl true
  def opcode, do: :server_public_event_start

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.team, 14)
     |> PacketWriter.write_bits(p.elapsed_ms, 32)
     |> PacketWriter.write_bits(if(p.busy, do: 1, else: 0), 1)
     |> PublicEventData.write_list(p.objectives, &PublicEventData.write_objective/2)
     |> PublicEventData.write_locations(p.locations)
     |> PacketWriter.write_bits(p.reward_type, 32)
     |> PublicEventData.write_thresholds(p.reward_thresholds)
     |> PacketWriter.write_bits(p.world_socket_id, 14)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventLeave do
  @moduledoc """
  ServerPublicEventLeave (0x0113): the player left an event (PublicEventLeave).
  Layout: `PublicEventId 14, Reason u32` (PublicEventRemoveReason 0 Logout,
  1 Success, 2 Failure, 3 LeftArea).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, reason: 3

  @impl true
  def opcode, do: :server_public_event_leave

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.event_id, 14) |> PacketWriter.write_bits(p.reason, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventEnd do
  @moduledoc """
  ServerPublicEventEnd (0x00D6): the event ended for this participant
  (PublicEventEnd), with the summary the stats window shows.

  Layout (client): `PublicEventId 14, Reason u32, ElapsedTimeMs u32, personal
  stats, count u32 + team stats, count u32 + participant stats, count u32 +
  (ObjectiveId 15, Status u32), RewardTier u32, RewardType u32,
  RewardThreshold 3 x u32`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0,
            reason: 1,
            elapsed_ms: 0,
            personal_stats: %{},
            team_stats: [],
            participants: [],
            objective_statuses: [],
            reward_tier: 0,
            reward_type: 0,
            reward_thresholds: [0, 0, 0]

  @impl true
  def opcode, do: :server_public_event_end

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.reason, 32)
     |> PacketWriter.write_bits(p.elapsed_ms, 32)
     |> PublicEventData.write_stats(p.personal_stats)
     |> PublicEventData.write_list(p.team_stats, &PublicEventData.write_team_stats/2)
     |> PublicEventData.write_list(p.participants, &PublicEventData.write_participant/2)
     |> PublicEventData.write_list(p.objective_statuses, fn w, {id, status} ->
       w |> PacketWriter.write_bits(id, 15) |> PacketWriter.write_bits(PublicEventData.status(status), 32)
     end)
     |> PacketWriter.write_bits(p.reward_tier, 32)
     |> PacketWriter.write_bits(p.reward_type, 32)
     |> PublicEventData.write_thresholds(p.reward_thresholds)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventStatsUpdate do
  @moduledoc """
  ServerPublicEventStatsUpdate (0x0130): live stats (PublicEventStatsUpdate).
  Layout: `PublicEventId 14, count u32 + team stats, count u32 + participant stats`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0, team_stats: [], participants: []

  @impl true
  def opcode, do: :server_public_event_stats_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PublicEventData.write_list(p.team_stats, &PublicEventData.write_team_stats/2)
     |> PublicEventData.write_list(p.participants, &PublicEventData.write_participant/2)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventLocationUpdate do
  @moduledoc """
  ServerPublicEventLocationUpdate (0x0131): add or remove a location of an
  event or objective. Layout: `ObjectId u32 (NF: 14 bits, wrong), Operation 3
  (PublicEventOperationType), WorldLocation2Id 17`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct object_id: 0, operation: 0, location: 0

  @impl true
  def opcode, do: :server_public_event_location_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.object_id, 32)
     |> PacketWriter.write_bits(p.operation, 3)
     |> PacketWriter.write_bits(p.location, 17)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventObjectiveUpdate do
  @moduledoc """
  ServerPublicEventObjectiveUpdate (0x0132): an objective's full state
  (PublicEventObjectiveUpdate). Layout: one objective (see
  `BezgelorProtocol.Packets.World.PublicEventData.write_objective/2`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct objective: %{id: 0}

  @impl true
  def opcode, do: :server_public_event_objective_update

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PublicEventData.write_objective(writer, p.objective)}
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventObjectiveNotificationMode do
  @moduledoc """
  ServerPublicEventObjectiveNotificationMode (0x0133): `ObjectiveId 15 (NF: 14),
  NotificationMode u32` (0 Normal, 1 LowTime, 2 Warn, 3 Serious, 4 Critical,
  5 Achieving).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct objective_id: 0, mode: 0

  @impl true
  def opcode, do: :server_public_event_objective_notification_mode

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.objective_id, 15) |> PacketWriter.write_bits(p.mode, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventObjectiveStatusUpdate do
  @moduledoc """
  ServerPublicEventObjectiveStatusUpdate (0x0134): an objective's status only.
  Layout: `ObjectiveId 15`, objective status.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct objective_id: 0, status: %{}

  @impl true
  def opcode, do: :server_public_event_objective_status_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.objective_id, 15) |> PublicEventData.write_status(p.status)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventTeamMultiplier do
  @moduledoc "ServerPublicEventTeamMultiplier (0x0135): `EventId 14, TeamMultiplier u32`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, multiplier: 0

  @impl true
  def opcode, do: :server_public_event_team_multiplier

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.event_id, 14) |> PacketWriter.write_bits(p.multiplier, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventTimeUpdate do
  @moduledoc "ServerPublicEventTimeUpdate (0x0136): `EventId 14, Busy 1, ElapsedTimeMs u32`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, busy: false, elapsed_ms: 0

  @impl true
  def opcode, do: :server_public_event_time_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(if(p.busy, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(p.elapsed_ms, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventPersonalStatsUpdate do
  @moduledoc "ServerPublicEventPersonalStatsUpdate (0x0137): `EventId 14`, stats."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0, stats: %{}

  @impl true
  def opcode, do: :server_public_event_personal_stats_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.event_id, 14) |> PublicEventData.write_stats(p.stats)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventMapRegionUpdate do
  @moduledoc """
  ServerPublicEventMapRegionUpdate (0x0138): `ObjectiveId u32, Operation 3,
  MapRegion (WorldSocketId 14, WorldLocation2Id 17)`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct objective_id: 0, operation: 0, region: {0, 0}

  @impl true
  def opcode, do: :server_public_event_map_region_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.objective_id, 32)
     |> PacketWriter.write_bits(p.operation, 3)
     |> PublicEventData.write_map_region(p.region)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventResetObjectiveState do
  @moduledoc "ServerPublicEventResetObjectiveState (0x013A): `PublicEventId 14, PublicEventTeamId 14`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, team: 1

  @impl true
  def opcode, do: :server_public_event_reset_objective_state

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok, writer |> PacketWriter.write_bits(p.event_id, 14) |> PacketWriter.write_bits(p.team, 14)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventPersonalStatUpdate do
  @moduledoc """
  ServerPublicEventPersonalStatUpdate (0x013B): one personal stat.
  `EventId 14, StatType u32 (PublicEventStat), Value u32`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0, stat: :contributions, value: 0

  @impl true
  def opcode, do: :server_public_event_personal_stat_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(PublicEventData.stat_type(p.stat), 32)
     |> PacketWriter.write_bits(p.value, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventVoteInitate do
  @moduledoc """
  ServerPublicEventVoteInitate (0x06F1, the client's spelling): a vote starts
  (PublicEventInitiateVote) without tallies. `EventId 14, VoteId 14, TeamId 14`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, vote_id: 0, team: 1

  @impl true
  def opcode, do: :server_public_event_vote_initate

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.vote_id, 14)
     |> PacketWriter.write_bits(p.team, 14)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventBombDropped do
  @moduledoc "ServerPublicEventBombDropped (0x06F5): `CarrierUnitId u32, Unknown 1`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct carrier_unit_id: 0, unknown: false

  @impl true
  def opcode, do: :server_public_event_bomb_dropped

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.carrier_unit_id, 32)
     |> PacketWriter.write_bits(if(p.unknown, do: 1, else: 0), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventBombStatus do
  @moduledoc """
  ServerPublicEventBombStatus (0x06F6): `EventId 14 (missing from NF),
  CarrierUnitId u32, TimeInMs u32`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, carrier_unit_id: 0, time_ms: 0

  @impl true
  def opcode, do: :server_public_event_bomb_status

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.carrier_unit_id, 32)
     |> PacketWriter.write_bits(p.time_ms, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventObjectiveStart do
  @moduledoc """
  ServerPublicEventObjectiveStart (0x06F9): `ObjectiveId 15`; the client shows
  the objective's start message (PublicEventObjectiveStartMessage).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct objective_id: 0

  @impl true
  def opcode, do: :server_public_event_objective_start

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_bits(writer, p.objective_id, 15)}
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventVoteEnd do
  @moduledoc "ServerPublicEventVoteEnd (0x06FD): `EventId 14, VoteId 14, Winner u32`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, vote_id: 0, winner: 0

  @impl true
  def opcode, do: :server_public_event_vote_end

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.vote_id, 14)
     |> PacketWriter.write_bits(p.winner, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventDetailedVoteInitiate do
  @moduledoc """
  ServerPublicEventDetailedVoteInitiate (0x06FE): a vote with its current
  tallies. `EventId 14, VoteId 14, TeamId 14, count u32 + tallies (Choice u32,
  Votes u32), CanPlayerVote 1, ElapsedTimeMs u32`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct event_id: 0, vote_id: 0, team: 1, tallies: [], can_vote: true, elapsed_ms: 0

  @impl true
  def opcode, do: :server_public_event_detailed_vote_initiate

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.vote_id, 14)
     |> PacketWriter.write_bits(p.team, 14)
     |> PublicEventData.write_list(p.tallies, fn w, {choice, votes} ->
       w |> PacketWriter.write_bits(choice, 32) |> PacketWriter.write_bits(votes, 32)
     end)
     |> PacketWriter.write_bits(if(p.can_vote, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(p.elapsed_ms, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventVoteTally do
  @moduledoc "ServerPublicEventVoteTally (0x06FF): a member voted. `EventId 14, VoteId 14, Choice u32`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, vote_id: 0, choice: 0

  @impl true
  def opcode, do: :server_public_event_vote_tally

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 14)
     |> PacketWriter.write_bits(p.vote_id, 14)
     |> PacketWriter.write_bits(p.choice, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventTriggerUiUpdates do
  @moduledoc "ServerPublicEventTriggerUiUpdates (0x0700): `EventId u32 (NF: 14 bits, wrong), Start 1`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct event_id: 0, start: true

  @impl true
  def opcode, do: :server_public_event_trigger_ui_updates

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.event_id, 32)
     |> PacketWriter.write_bits(if(p.start, do: 1, else: 0), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerMapTrackedUnitDisable do
  @moduledoc "ServerMapTrackedUnitDisable (0x0848): `TrackedUnitId u32`."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0

  @impl true
  def opcode, do: :server_map_tracked_unit_disable

  @impl true
  def write(%__MODULE__{} = p, writer), do: {:ok, PacketWriter.write_bits(writer, p.unit_id, 32)}
end

defmodule BezgelorProtocol.Packets.World.ServerMapTrackedUnitUpdate do
  @moduledoc """
  ServerMapTrackedUnitUpdate (0x0849): a unit tracked on the map for an
  objective. `TrackedUnitId u32, Position 3 x float, PublicEventObjectiveId 15
  (NF: 14 bits, wrong)`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, position: {0.0, 0.0, 0.0}, objective_id: 0

  @impl true
  def opcode, do: :server_map_tracked_unit_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {x, y, z} = p.position

    {:ok,
     writer
     |> PacketWriter.write_bits(p.unit_id, 32)
     |> PacketWriter.write_float32_bits(x / 1)
     |> PacketWriter.write_float32_bits(y / 1)
     |> PacketWriter.write_float32_bits(z / 1)
     |> PacketWriter.write_bits(p.objective_id, 15)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventUnitAdd do
  @moduledoc """
  ServerPublicEventUnitAdd (0x08BB): a unit's event memberships. `UnitId u32
  (missing from NF), count u32 + (ObjectId u32, Operation 3)` where the
  operation is PublicEventOperationType (0 AddToEvent: ObjectId is the event,
  2 AddToObjective: ObjectId is the objective). The client reads only these two here (0x1403edc6b), and drops the
  message when it does not have the unit.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PublicEventData

  defstruct unit_id: 0, operations: []

  @impl true
  def opcode, do: :server_public_event_unit_add

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.unit_id, 32)
     |> PublicEventData.write_list(p.operations, fn w, {object_id, operation} ->
       w |> PacketWriter.write_bits(object_id, 32) |> PacketWriter.write_bits(operation, 3)
     end)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPublicEventUnitUpdate do
  @moduledoc """
  ServerPublicEventUnitUpdate (0x08BC): one membership change of a unit.
  `UnitId u32, ObjectId u32, Operation 3` (PublicEventOperationType: 0 and 2 as in ServerPublicEventUnitAdd, 1 and 3
  take the unit out of the event or the objective again, 0x1403edd03).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct unit_id: 0, object_id: 0, operation: 0

  @impl true
  def opcode, do: :server_public_event_unit_update

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.unit_id, 32)
     |> PacketWriter.write_bits(p.object_id, 32)
     |> PacketWriter.write_bits(p.operation, 3)}
  end
end

defmodule BezgelorProtocol.Packets.World.ClientPublicEvent do
  @moduledoc """
  The public event client messages (layouts from the client's pack functions):

  | Message | Sent by | Payload |
  |---|---|---|
  | ClientPublicEventVote 0x06EE | `PublicEvent.CastVote` (PublicEventVote addon) | EventId 14, VoteId 14, TeamId 14, Choice u32 |
  | ClientPublicEventRequestScoreboard 0x06FA | `PublicEvent:RequestScoreboard` (PublicEventStats) | EventId 14, Subscribe 1 |
  """

  alias BezgelorProtocol.PacketReader

  @doc "Read a public event message: `{:ok, map}` or `{:error, reason}`."
  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(:client_public_event_vote, payload) do
    r = PacketReader.new(payload)

    with {:ok, event_id, r} <- PacketReader.read_bits(r, 14),
         {:ok, vote_id, r} <- PacketReader.read_bits(r, 14),
         {:ok, team, r} <- PacketReader.read_bits(r, 14),
         {:ok, choice, _r} <- PacketReader.read_bits(r, 32) do
      {:ok, %{event_id: event_id, vote_id: vote_id, team: team, choice: choice}}
    end
  end

  def read(:client_public_event_request_scoreboard, payload) do
    r = PacketReader.new(payload)

    with {:ok, event_id, r} <- PacketReader.read_bits(r, 14),
         {:ok, subscribe, _r} <- PacketReader.read_bits(r, 1) do
      {:ok, %{event_id: event_id, subscribe: subscribe == 1}}
    end
  end

  def read(opcode, _payload), do: {:error, {:not_a_public_event_message, opcode}}
end
