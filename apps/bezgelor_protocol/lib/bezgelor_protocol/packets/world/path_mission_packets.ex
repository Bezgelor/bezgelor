defmodule BezgelorProtocol.Packets.World.PathMissionPacket do
  @moduledoc """
  Field-list definitions for the path mission messages (Soldier holdouts,
  Scientist scans, Explorer hunts and power maps, Settler builds). Each
  message is its own module, defined with `defmessage/3` from its client
  layout (`docs/community/protocol/families/paths.md`, client unpack / pack
  functions in `decomp/msgs/`), bit-packed with no byte alignment in between,
  as the client reads it.

  Field types:

    * `n` (integer) - an unsigned integer of `n` bits;
    * `:float` - a 32-bit float;
    * `:wstring` - the client's wide string (1 + 7/15 bits length, UTF-16);
    * `:u32_list` - a 32-bit count, then that many 32-bit values;
    * `{:list, count_bits, fields}` - a count, then that many structs;
    * `{:bytes, n}` - `n` raw bytes (a binary).

  Server messages get a `write/2` (`Writable`), client messages a `read/1`
  (`Readable`).
  """

  import Bitwise

  alias BezgelorProtocol.{PacketReader, PacketWriter}

  @doc false
  defmacro defmessage(module, opcode, fields, opts \\ []) do
    direction = Keyword.get(opts, :direction, :server)
    doc = Keyword.get(opts, :doc, "")

    quote bind_quoted: [
            module: module,
            opcode: opcode,
            fields: fields,
            direction: direction,
            doc: doc
          ] do
      defmodule module do
        @moduledoc doc <>
                     "\n\nLayout (bit-packed): " <>
                     Enum.map_join(fields, ", ", fn {name, type} ->
                       "`#{name}` #{inspect(type)}"
                     end)

        @fields fields
        defstruct Enum.map(fields, fn {name, type} ->
                    {name, BezgelorProtocol.Packets.World.PathMissionPacket.default(type)}
                  end)

        @type t :: %__MODULE__{}

        if direction == :server do
          @behaviour BezgelorProtocol.Packet.Writable
          @impl true
          def write(%__MODULE__{} = packet, writer),
            do:
              {:ok,
               BezgelorProtocol.Packets.World.PathMissionPacket.write_fields(
                 writer,
                 @fields,
                 packet
               )}
        else
          @behaviour BezgelorProtocol.Packet.Readable
          @impl true
          def read(reader) do
            case BezgelorProtocol.Packets.World.PathMissionPacket.read_fields(reader, @fields) do
              {:ok, values, reader} -> {:ok, struct(__MODULE__, values), reader}
              error -> error
            end
          end
        end

        @impl true
        def opcode, do: unquote(opcode)

        @doc "The field list."
        def fields, do: @fields
      end
    end
  end

  @doc false
  def default(:float), do: 0.0
  def default(:wstring), do: ""
  def default(:u32_list), do: []
  def default({:list, _, _}), do: []
  def default({:bytes, n}), do: :binary.copy(<<0>>, n)
  def default(_bits), do: 0

  @doc false
  def write_fields(writer, fields, values) do
    Enum.reduce(fields, writer, fn {name, type}, w ->
      write_field(w, type, Map.get(values, name, default(type)))
    end)
  end

  defp write_field(w, bits, value) when is_integer(bits),
    do: PacketWriter.write_bits(w, band(int(value), (1 <<< bits) - 1), bits)

  defp write_field(w, :float, value), do: PacketWriter.write_float32_bits(w, value / 1)
  defp write_field(w, :wstring, value), do: PacketWriter.write_wide_string(w, value || "")

  defp write_field(w, :u32_list, values) do
    Enum.reduce(values, PacketWriter.write_bits(w, length(values), 32), fn v, w ->
      PacketWriter.write_bits(w, band(int(v), 0xFFFF_FFFF), 32)
    end)
  end

  defp write_field(w, {:list, count_bits, fields}, items) do
    Enum.reduce(items, PacketWriter.write_bits(w, length(items), count_bits), fn item, w ->
      write_fields(w, fields, item)
    end)
  end

  defp write_field(w, {:bytes, n}, value) do
    bytes = binary_part(value <> :binary.copy(<<0>>, n), 0, n)
    PacketWriter.write_bytes_bits(w, bytes)
  end

  defp int(true), do: 1
  defp int(false), do: 0
  defp int(nil), do: 0
  defp int(v) when is_integer(v), do: v

  @doc false
  def read_fields(reader, fields) do
    Enum.reduce_while(fields, {:ok, %{}, reader}, fn {name, type}, {:ok, acc, r} ->
      case read_field(r, type) do
        {:ok, value, r} -> {:cont, {:ok, Map.put(acc, name, value), r}}
        error -> {:halt, error}
      end
    end)
  end

  defp read_field(r, bits) when is_integer(bits), do: PacketReader.read_bits(r, bits)

  defp read_field(r, :float) do
    with {:ok, raw, r} <- PacketReader.read_bits(r, 32) do
      <<f::little-float-32>> = <<raw::little-32>>
      {:ok, f, r}
    end
  end

  defp read_field(r, :wstring) do
    with {:ok, extended, r} <- PacketReader.read_bits(r, 1),
         {:ok, length, r} <- PacketReader.read_bits(r, if(extended == 1, do: 15, else: 7)),
         {:ok, bytes, r} <- read_bytes(r, length * 2) do
      {:ok, :unicode.characters_to_binary(bytes, {:utf16, :little}, :utf8), r}
    end
  end

  defp read_field(r, {:bytes, n}), do: read_bytes(r, n)

  defp read_bytes(r, 0), do: {:ok, <<>>, r}

  defp read_bytes(r, n) do
    Enum.reduce_while(1..n, {:ok, <<>>, r}, fn _, {:ok, acc, r} ->
      case PacketReader.read_bits(r, 8) do
        {:ok, byte, r} -> {:cont, {:ok, acc <> <<byte>>, r}}
        error -> {:halt, error}
      end
    end)
  end
end

defmodule BezgelorProtocol.Packets.World.PathMissionPackets do
  @moduledoc """
  The path mission messages (designed server side; NexusForever handles none
  of them). Layouts from the client (`docs/community/protocol/families/paths.md`);
  every server message is oracle-tested in
  `test/client_oracle/path_mission_packets_test.exs`. Enum values are the
  client's Lua constants (`PathMission.*`, registered at `0x67ac55`...).
  """

  import BezgelorProtocol.Packets.World.PathMissionPacket, only: [defmessage: 4]

  alias BezgelorProtocol.Packets.World, as: W

  # ---- Soldier holdouts -------------------------------------------------------------

  defmessage(
    W.ServerPathSoldierHoldoutStatus,
    :server_path_soldier_holdout_status,
    [
      path_soldier_event_id: 14,
      units: {:list, 32, [unit_id: 32, value: 32]},
      unit_id: 32,
      is_boss: 1,
      mode: 32,
      delay_time: 32,
      wave_index: 32,
      max_defend_health: :float,
      max_auxiliary_health: :float,
      start_time_offset: 32
    ],
    doc: """
    ServerPathSoldierHoldoutStatus (0x067B): a holdout's state, sent to every
    participant; fires `SoldierHoldoutStatus` (the holdout window opens and
    refreshes). `mode` is PlayerPathSoldierEventMode (Inactive 0, Setup 1,
    InitialDelay 2, Active 3); `units` the defend units (unit id, 0);
    `unit_id` the holdout's beacon; `delay_time` ms already run on the window's clock (a timed
    kind's since its start, another's since its last wave; handler 0x1406163a0, read by
    `GetElapsedTime` 0x140682f40); `wave_index` the last released wave's `waveIndex` in
    PathSoldierEventWave (0x140616cf0 counts the different ones up to it), 0xFFFFFFFF before a
    holdout's first wave; `start_time_offset` ms since the start.
    """
  )

  defmessage(
    W.ServerPathSoldierTriggerOrdersTextOnUnit,
    :server_path_soldier_trigger_orders_text_on_unit,
    [path_mission_id: 15, unit_id: 32],
    doc: """
    ServerPathSoldierTriggerOrdersTextOnUnit (0x0677): the Soldier mission's
    beacon speaks its orders. Client unpack `0x14007a3a0` (mission 15 bits, unit
    32); handler `0x1406122b0` finds the unit, requires its Creature2
    `pathMissionIdSoldier` to be this mission, and has it say the mission's
    `localizedTextIdSoldierOrders` (PathMission +0x48; default text 195005 "Get
    out there and rescue our men, Soldier!") with `self` = the beacon and
    `target` = the player. Sent when a beacon starts its mission.
    """
  )

  defmessage(
    W.ServerPathSoldierHoldOutNextWave,
    :server_path_soldier_hold_out_next_wave,
    [path_soldier_event_id: 14, wave_index: 32, is_boss: 1],
    doc:
      "ServerPathSoldierHoldOutNextWave (0x0679): a wave was released (`SoldierHoldoutNextWave`: screen flash)."
  )

  defmessage(
    W.ServerPathSoldierHoldoutEnd,
    :server_path_soldier_holdout_end,
    [path_soldier_event_id: 14, reason: 32],
    doc: """
    ServerPathSoldierHoldoutEnd (0x067C): the holdout ended (`SoldierHoldoutEnd`).
    `reason` is PlayerPathSoldierResult: FailUnknown 0, FailTimeOut 1,
    FailDefenceDeath 2, FailLostResources 3, FailNoParticipants 4,
    FailLeaveArea 5, FailDeath 6, FailParticipation 7, ScriptCancel 8, Success 9.
    """
  )

  defmessage(
    W.ServerPathSoldierHoldoutDeath,
    :server_path_soldier_holdout_death,
    [path_soldier_event_id: 14],
    doc:
      "ServerPathSoldierHoldoutDeath (0x067F): a participant died during the holdout (`SoldierHoldoutDeath`)."
  )

  defmessage(
    W.ServerPathSoldierTowerDefenseUnitUpdate,
    :server_path_soldier_tower_defense_unit_update,
    [path_soldier_event_id: 14, unit_id: 32, value: 32, max_health: :float],
    doc: """
    ServerPathSoldierTowerDefenseUnitUpdate (0x0678): one more unit of a running holdout, whatever its kind. The client
    (handler 0x1403cb8e0) keeps pairs of unit and `value` in the set that the units of `ServerPathSoldierHoldoutStatus`
    go to: 0 a unit to defend, 1 an auxiliary one (an item that thieves are after), 2 one that is escaping (a thief with
    an item). `max_health` becomes the most of its kind for 0 and 1. It fires `UpdateSoldierBuild`, so that the window
    does not write "Holdout starting!" as for a status.
    """
  )

  defmessage(
    W.ServerPathSoldierTowerDefenseUnitRemove,
    :server_path_soldier_tower_defense_unit_remove,
    [path_soldier_event_id: 14, unit_id: 32, value: 32],
    doc:
      "ServerPathSoldierTowerDefenseUnitRemove (0x067A): takes a pair of unit and value out of a holdout's units again (`ServerPathSoldierTowerDefenseUnitUpdate`)."
  )

  # ---- Scientist ----------------------------------------------------------------------

  defmessage(
    W.ServerPathScientistScanbotState,
    :server_path_scientist_scanbot_state,
    [scanbot_unit_id: 32, scanbot_cooldown_ms: 32],
    doc:
      "ServerPathScientistScanbotState (0x0669): the player's scanbot unit (0: none) and its scan cooldown."
  )

  defmessage(
    W.ServerPathScientistAddCreatureInfoToCreature,
    :server_path_scientist_add_creature_info_to_creature,
    [unit_id: 32, path_scientist_creature_info_id: 14],
    doc: """
    ServerPathScientistAddCreatureInfoToCreature (0x08B2): a unit carries a
    PathScientistCreatureInfo (scan data: the scan missions it counts for,
    its icon) - the client marks it scannable.
    """
  )

  defmessage(
    W.ServerPathScientistAddSpecimenSurveyToCreature,
    :server_path_scientist_add_specimen_survey_to_creature,
    [unit_id: 32, path_scientist_specimen_survey_id: 14, objective_index: 32],
    doc:
      "ServerPathScientistAddSpecimenSurveyToCreature (0x08B4): a unit is objective `objective_index` of a specimen survey."
  )

  defmessage(
    W.ServerPathScientistAddFieldStudyToCreature,
    :server_path_scientist_add_field_study_to_creature,
    [unit_id: 32, path_scientist_field_study_id: 14],
    doc:
      "ServerPathScientistAddFieldStudyToCreature (0x08B5): a unit is the subject of a field study."
  )

  defmessage(
    W.ServerPathScientistExperimentationInvoke,
    :server_path_scientist_experimentation_invoke,
    [unit_id: 32, current_pattern: {:bytes, 16}],
    doc:
      "ServerPathScientistExperimentationInvoke (0x0667): opens the experimentation window for a unit."
  )

  # ---- Explorer ------------------------------------------------------------------------

  defmessage(
    W.ServerPathExplorerScavengerHuntClueAddWorldLocation,
    :server_path_explorer_scavenger_hunt_clue_add_world_location,
    [world_location2_id: 17, path_explorer_scavenger_clue_id: 14],
    doc:
      "ServerPathExplorerScavengerHuntClueAddWorldLocation (0x06B8): a clue's place (a dig site) on the map."
  )

  defmessage(
    W.ServerPathExplorerScavengerHuntClueAddUnitList,
    :server_path_explorer_scavenger_hunt_clue_add_unit_list,
    [path_explorer_scavenger_clue_id: 14, unit_ids: :u32_list],
    doc: "ServerPathExplorerScavengerHuntClueAddUnitList (0x06B9): the units that solve a clue."
  )

  defmessage(
    W.ServerPathExplorerScavengerHuntClueRemoveByClueId,
    :server_path_explorer_scavenger_hunt_clue_remove_by_clue_id,
    [path_explorer_scavenger_clue_id: 14],
    doc:
      "ServerPathExplorerScavengerHuntClueRemoveByClueId (0x06B7): a clue is solved (its markers go)."
  )

  defmessage(
    W.ServerPathExplorerPowerMapStarted,
    :server_path_explorer_power_map_started,
    [path_explorer_power_map_id: 14, unit_id: 32],
    doc:
      "ServerPathExplorerPowerMapStarted (0x00F5): a power map run started, `unit_id` is the unit to follow. Like all power map messages it names the PathExplorerPowerMap row (the mission's objectId), by which the client finds the mission (0x1404804a0, type 18), not the PathMission."
  )

  for {name, opcode, what} <- [
        {W.ServerPathExplorerPowerMapEntered, :server_path_explorer_power_map_entered, "entered"},
        {W.ServerPathExplorerPowerMapExited, :server_path_explorer_power_map_exited, "exited"},
        {W.ServerPathExplorerPowerMapFailed, :server_path_explorer_power_map_failed, "failed"},
        {W.ServerPathExplorerPowerMapWaiting, :server_path_explorer_power_map_waiting, "waiting"}
      ] do
    defmessage(name, opcode, [path_explorer_power_map_id: 14],
      doc: "The power map of a mission #{what}."
    )
  end

  # ---- Settler -------------------------------------------------------------------------

  @group_status [
    path_settler_improvement_group_id: 14,
    tier: 32,
    remaining_time_ms: 32,
    bundle_count: 32
  ]

  defmessage(
    W.ServerPathSettlerBuildInvoke,
    :server_path_settler_build_invoke,
    [settler_hub_unit_id: 32, path_settler_improvement_group_ids: :u32_list],
    doc:
      "ServerPathSettlerBuildInvoke (0x066D): opens the build window of a depot for its improvement groups."
  )

  defmessage(
    W.ServerPathSettlerBuildResult,
    :server_path_settler_build_result,
    [result: 32, unknown: 15, path_settler_improvement_group_id: 14],
    doc:
      "ServerPathSettlerBuildResult (0x066C): the answer to ClientPathSettlerImprovementBuildTier (0: built)."
  )

  defmessage(
    W.ServerPathSettlerBuildStatus,
    :server_path_settler_build_status,
    [path_settler_hub_id: 14] ++ @group_status,
    doc:
      "ServerPathSettlerBuildStatus (0x0671): one improvement group's tier, time left and bundles."
  )

  defmessage(
    W.ServerPathSettlerBuildStatusList,
    :server_path_settler_build_status_list,
    [path_settler_hub_id: 14, statuses: {:list, 32, @group_status}],
    doc: "ServerPathSettlerBuildStatusList (0x066E): every improvement group of a hub."
  )

  defmessage(
    W.ServerPathSettlerHubReward,
    :server_path_settler_hub_reward,
    [path_settler_hub_id: 14],
    doc:
      "ServerPathSettlerHubReward (0x066F): the hub's reward notice (PathSettlerHub localizedTextIdRewardNotify)."
  )

  defmessage(
    W.ServerPathSettlerHubUpdate,
    :server_path_settler_hub_update,
    [
      path_settler_hub_id: 14,
      avenue_economy: 32,
      avenue_security: 32,
      avenue_quality_of_life: 32
    ],
    doc: """
    ServerPathSettlerHubUpdate (0x08B7): how far a hub's three avenues have come, in contribution points:
    the bars of the Expansion mission window. The client reads 14 bits and three u32 (unpack function
    `0x1400981c0`) and its handler (`0x140611eb0`) puts them in the hub's object; `GetSettlerHubValues`
    (`0x1406ef8d0`) gives the window each value, at most PathSettlerHub maxAvenueEconomy,
    maxAvenueSecurity and maxAvenueQualityOfLife.
    """
  )

  defmessage(
    W.ServerPathSettlerAddImprovementInfoToUnit,
    :server_path_settler_add_improvement_info_to_unit,
    [
      unit_id: 32,
      path_settler_improvement_group_id: 14,
      remaining_time: 32,
      owners: {:list, 32, [owner: :wstring]},
      improvements: {:list, 32, [name: :wstring, tier: 32]}
    ],
    doc:
      "ServerPathSettlerAddImprovementInfoToUnit (0x08B6): who built a depot's improvement and its time left."
  )

  defmessage(
    W.ServerPathSettlerInfrastructureUpdated,
    :server_path_settler_infrastructure_updated,
    [path_settler_infrastructure_id: 32, state: 2, percent_complete: :float],
    doc: """
    ServerPathSettlerInfrastructureUpdated (0x0674): a project's state
    (SettlerInfrastructureState Inactive 0, Building 1, Built 2) and its percent (0 to 100): delivered
    while building, time left once built. The id is the PathSettlerInfrastructure row's (the client's
    lookup at 0x1403ed09d; NexusForever's model names the field PathMissionId).
    """
  )

  for {name, opcode, what} <- [
        {W.ServerPathSettlerInfrastructureStarted, :server_path_settler_infrastructure_started,
         "started"},
        {W.ServerPathSettlerInfrastructureComplete, :server_path_settler_infrastructure_complete,
         "complete"}
      ] do
    defmessage(name, opcode, [unused: 32], doc: "A settler project #{what}.")
  end

  # ---- Client messages -----------------------------------------------------------------

  defmessage(
    W.ClientPathExplorerProgressReport,
    :client_path_explorer_progress_report,
    [path_mission_id: 15, explorer_node_index: 32],
    direction: :client,
    doc:
      "ClientPathExplorerProgressReport (0x00F3): the player reached a node of an explorer mission (pack `0x14007b050`)."
  )

  defmessage(
    W.ClientCastPathExplorerSearching,
    :client_cast_path_explorer_searching,
    [client_spell_cast_unique_id: 32, search_radius_band: 2, path_explorer_scavenger_clue_id: 14],
    direction: :client,
    doc:
      "ClientCastPathExplorerSearching (0x0099): the player searches (digs) for a scavenger hunt clue."
  )

  defmessage(
    W.ClientPathExplorerPowerMapProgress,
    :client_path_explorer_power_map_progress,
    [path_explorer_power_map_id: 14],
    direction: :client,
    doc:
      "ClientPathExplorerPowerMapProgress (0x00F9): the player asks to start a power map (its window's Start button or the path action key, 0x14056fedf)."
  )

  defmessage(
    W.ClientPathScientistRequestScanbot,
    :client_path_scientist_request_scanbot,
    [scanbot_profile: 32, is_game_command: 1],
    direction: :client,
    doc:
      "ClientPathScientistRequestScanbot (0x0180): summon the scanbot (PlayerPathLib.ScientistToggleScanBot / PathAction)."
  )

  defmessage(
    W.ClientPathScientistDismissScanbot,
    :client_path_scientist_dismiss_scanbot,
    [],
    direction: :client,
    doc: "ClientPathScientistDismissScanbot (0x00F0): dismiss the scanbot."
  )

  defmessage(
    W.ClientPathScientistDismissScanbotPathAction,
    :client_path_scientist_dismiss_scanbot_path_action,
    [],
    direction: :client,
    doc:
      "ClientPathScientistDismissScanbotPathAction (0x015F): the path action (the Scan button and key) while the scanbot is out. The name is the project's table name; the client's path action function (0x140571200) sends it in place of the summon (0x0180), so it asks the bot to scan and does not dismiss it."
  )

  defmessage(
    W.ClientPathMissionAttemptScientistExperimentation,
    :client_path_mission_attempt_scientist_experimentation,
    [choices: {:bytes, 16}],
    direction: :client,
    doc:
      "ClientPathMissionAttemptScientistExperimentation (0x066A): the player's experimentation choices."
  )

  defmessage(
    W.ClientPathSettlerImprovementBuildTier,
    :client_path_settler_improvement_build_tier,
    [path_settler_improvement_group_id: 14, build_tier: 32],
    direction: :client,
    doc:
      "ClientPathSettlerImprovementBuildTier (0x0670): build (or extend) a tier of an improvement group."
  )
end
