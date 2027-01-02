defmodule BezgelorWorld.Path.Missions do
  @moduledoc """
  Path mission progress rules (pure). NexusForever has no path missions; this
  is designed from the client tables and from how the client reads a mission's
  progress (decompiled PathMission methods, see `ServerPathMissionUpdate`).

  A mission's progress is what the client is sent:
  `%{mission_id, completed, objective_flags, state_flags}`.

  Driven server-side so far (PathMission.pathMissionTypeEnum -> target table):

    * 4 Soldier Assassinate (PathSoldierAssassinate) and 7 Soldier SWAT
      (PathSoldierSWAT): a kill of the target creature (`creature2Id`, or any
      creature of `targetGroupId`) adds one; complete at `count`. A SWAT mission
      counts a hit of its tool too (`BezgelorWorld.Path.SwatTools`), each unit
      once. One the client's data counts by its tool (`BezgelorData.Paths.counted_by_tool/0`)
      adds one for a target the tool takes hold of, and none for a kill. One whose row names
      neither a creature nor a group ("Stimulus Pack-Age!", 3256) adds one for each use of its tool.
    * 5 Soldier Demolition and 6 Soldier Rescue (PathSoldierActivate): an
      activation (ClientActivateUnitCast) of the target adds one, or - when
      the row has a `soldierActivateModeEnum` - sets one checklist bit per
      distinct unit (the client counts set bits for these); complete at `count`.
    * 17 Explorer ActivateChecklist (PathExplorerActivate): one checklist bit
      per distinct activated target unit; complete at `count`.

  `objective_flags` holds the count or the checklist bits. `state_flags` bit 0
  is "started": the client shows Assassinate/Demolition/Rescue/SWAT as
  Unlocked until it is set (set by the first progress here), and hides Scan /
  ScanChecklist missions (shows them as NoMission) unless it is set (set from
  the start here, so they are listed). A scavenger hunt is started by bit 30
  (`hunt_started?/1`). Every other type reads as Started. The client is sent the
  low 32 bits; above them a Settler hub's mission keeps what the player has put
  in each of the hub's avenues (`BezgelorWorld.Path.Settler.avenues/2`).

  Every other type is advanced by its own system with `advance/3` (`{:add, n}`, `{:bit, index}`,
  `{:check, unit_bit}`, `{:flags, flags}`, `:start` or `:complete`), with what the client counts for
  that type (`style/1`: a count, a checklist bitmask, or completion only) and how many it needs
  (`needed_for/1`, designed where the client computes it): Soldier holdouts
  (`BezgelorWorld.Scripts.PathHoldout`), Scientist scans and datacubes
  (`BezgelorWorld.Path.Scientist`), Explorer nodes, hunts, power maps and doors
  (`BezgelorWorld.Path.Explorer`), Settler hubs, projects, civil service, public safety and caches
  (`BezgelorWorld.Path.Settler`).
  """

  import Bitwise

  alias BezgelorData.Paths, as: PathData

  @type progress :: %{
          mission_id: non_neg_integer(),
          completed: boolean(),
          objective_flags: non_neg_integer(),
          state_flags: non_neg_integer()
        }

  @started 1
  # GetMissionState `0x14056b410` (type 13): Started with bit 30, else Unlocked.
  @hunt_started 0x40000000

  @assassinate 4
  @demolition 5
  @rescue_mission 6
  @swat 7
  @scan 2
  @scan_checklist 14
  @explorer_activate_checklist 17

  @doc "Progress of a mission the player has just been given."
  @spec new(map()) :: progress()
  def new(%{id: id} = row) do
    %{
      mission_id: id,
      completed: false,
      objective_flags: 0,
      state_flags: if(row.pathMissionTypeEnum in [@scan, @scan_checklist], do: @started, else: 0)
    }
  end

  @doc """
  How a mission is driven: `{:kill, target}`, `{:tool, target}` (its tool lands on
  the target), `{:use, target}` (its tool is used), `{:activate, target}`,
  `{:activate_checklist, target}` or `:none`.
  """
  @spec driver(map()) :: {:kill | :tool | :use | :activate | :activate_checklist, map()} | :none
  def driver(%{pathMissionTypeEnum: type} = row) do
    case {type, PathData.target(row)} do
      {_, nil} ->
        :none

      {@swat, target} ->
        cond do
          is_map_key(PathData.counted_by_tool(), row.id) -> {:tool, target}
          names_no_unit?(target) -> {:use, target}
          true -> {:kill, target}
        end

      {@assassinate, target} ->
        {:kill, target}

      {t, %{soldierActivateModeEnum: 0} = target} when t in [@demolition, @rescue_mission] ->
        {:activate, target}

      {t, target} when t in [@demolition, @rescue_mission] ->
        {:activate_checklist, target}

      {@explorer_activate_checklist, target} ->
        {:activate_checklist, target}

      _ ->
        :none
    end
  end

  def driver(_row), do: :none

  defp names_no_unit?(target),
    do: (Map.get(target, :creature2Id) || 0) == 0 and (Map.get(target, :targetGroupId) || 0) == 0

  @doc "Does a target row name this creature (directly or by its target group)?"
  @spec targets?(map(), non_neg_integer()) :: boolean()
  def targets?(target, creature_id) do
    Map.get(target, :creature2Id, 0) == creature_id or
      creature_id in PathData.target_group_creatures(Map.get(target, :targetGroupId, 0))
  end

  @doc "How many the mission needs (the target row's count; at least 1)."
  @spec needed(map()) :: pos_integer()
  def needed(target), do: max(Map.get(target, :count, 1), 1)

  @doc "One more of a counted mission (kill / plain activate)."
  @spec add_one(progress(), map()) :: progress()
  def add_one(%{completed: true} = progress, _target), do: progress

  def add_one(progress, target) do
    count = min(progress.objective_flags + 1, needed(target))

    %{
      progress
      | objective_flags: count,
        state_flags: bor(progress.state_flags, @started),
        completed: count >= needed(target)
    }
  end

  @doc """
  One more checklist bit of a checklist mission: the unit's own bit (its spawn's
  QuestChecklistIdx, which the client reads to draw the unit done) when it has one that is
  clear, else the lowest clear one.
  """
  @spec add_check(progress(), map(), non_neg_integer() | nil) :: progress()
  def add_check(progress, target, unit_bit \\ nil)

  def add_check(%{completed: true} = progress, _target, _unit_bit), do: progress

  def add_check(progress, target, unit_bit) do
    free? = &(band(progress.objective_flags, bsl(1, &1)) == 0)

    bit =
      if is_integer(unit_bit) and unit_bit >= 0 and unit_bit < 32 and free?.(unit_bit),
        do: unit_bit,
        else: Enum.find(0..31, free?)

    flags =
      if bit && (bit == unit_bit or bit < needed(target)),
        do: bor(progress.objective_flags, bsl(1, bit)),
        else: progress.objective_flags

    %{
      progress
      | objective_flags: flags,
        state_flags: bor(progress.state_flags, @started),
        completed: popcount(flags) >= needed(target)
    }
  end

  @doc """
  Is a unit's checklist index a bit of its own, 0 to 31? The index comes from ServerEntityCreate,
  where 255 is "none"; the client reads an index modulo 32 (0x140575ae0), so 33 reads bit 1.
  """
  @spec own_bit?(term()) :: boolean()
  def own_bit?(bit), do: is_integer(bit) and bit in 0..31

  @doc "Mark a mission complete (all its objectives, for the GM command)."
  @spec complete(progress(), map(), non_neg_integer() | nil) :: progress()
  def complete(progress, row, faction_id \\ nil) do
    flags =
      case style(row) do
        :bits -> bsl(1, min(needed_for(row), 31)) - 1
        :count -> needed_for(row, faction_id)
        :flag -> progress.objective_flags
      end

    %{
      progress
      | completed: true,
        objective_flags: flags,
        state_flags: bor(progress.state_flags, @started)
    }
  end

  @doc """
  Does this mission wait for its beacon? An Assassinate, Demolition, Rescue or
  SWAT mission with a beacon (Creature2 `pathMissionIdSoldier`) counts no kill
  or activation until the Soldier has used the beacon (`:start`). Counting
  before it started the mission silently, and the client then takes the
  beacon's activation away (it offers it only for an unstarted mission), so a
  tester who killed a spiderbot first could never use the beacon (designed).
  """
  @spec awaits_beacon?(map(), progress()) :: boolean()
  def awaits_beacon?(%{id: id, pathMissionTypeEnum: type}, progress)
      when type in [@assassinate, @demolition, @rescue_mission, @swat] do
    not started?(progress) and
      match?(%{beacons: [_ | _]}, PathData.soldier_mission(id))
  end

  def awaits_beacon?(_row, _progress), do: false

  @doc "Has the mission been started (state flag bit 0)?"
  @spec started?(progress()) :: boolean()
  def started?(progress), do: band(progress.state_flags, @started) != 0

  @doc """
  Has the scavenger hunt been started at its start creature (state flag bit 30)? The client fires
  PlayerPathExplorerScavengerHuntStarted when the bit comes on (`0x14056b690`) and shows the clues, their
  proximity and the dig button only with it.
  """
  @spec hunt_started?(progress()) :: boolean()
  def hunt_started?(progress), do: band(progress.state_flags, @hunt_started) != 0

  @doc """
  The Spell4 a started mission puts on the path tracker (ServerQuestSpellShortcut,
  reason 0): a SWAT mission's tool ("EMP-athizer" for M3181), or nil. The
  mission-to-spell link is derived (`BezgelorData.Paths.soldier_mission/1`);
  only SWAT missions use it here - the spells tagged for Assassinate,
  Demolition and Rescue missions are effects (explosions, quest flavour), not
  tools the player casts (designed).
  """
  @spec tool_spell(map()) :: non_neg_integer() | nil
  def tool_spell(%{id: id, pathMissionTypeEnum: @swat}) do
    case PathData.soldier_mission(id) do
      %{spell: spell} when is_integer(spell) and spell > 0 -> spell
      _ -> nil
    end
  end

  def tool_spell(_row), do: nil

  @doc "Number of set bits."
  def popcount(n), do: n |> Integer.digits(2) |> Enum.sum()

  # ---------------------------------------------------------------------------
  # Every mission type (client PathMission GetNumCompleted `0x14056d0d0`)

  @holdout 0
  @explorer_area 3
  @explorer_door 12
  @scavenger_hunt 13
  @vista 15
  @explore_zone 16
  @power_map 18
  @settler_hub 19
  @field_study 20
  @infrastructure 21
  @experimentation 22
  @specimen_survey 23
  @datacube 24
  @mayor 25
  @sheriff 26
  @scout 27

  @doc """
  The mission's state as the client's PathMission `GetMissionState` answers it
  (WildStar64.exe `0x14056b410`, vtable +0xd0): 4 when complete; otherwise by
  pathMissionTypeEnum - Scan and ScanChecklist (2, 14) 3 when started else 1,
  Assassinate to SWAT (4-7) 3 when started else 2, ScavengerHunt (13) 3 when state
  flag bit 30 is set else 2, any other type 3. Holdout (0) and PowerMap (18) ask
  their own object (an active holdout, a running power map): here 3 when started
  else 2 (designed). A mission the client was not given reads 0.
  """
  @spec client_state(progress() | nil, map() | nil) :: 0..4
  def client_state(nil, _row), do: 0
  def client_state(%{completed: true}, _row), do: 4

  def client_state(progress, %{pathMissionTypeEnum: type}) when type in [@scan, @scan_checklist],
    do: if(started?(progress), do: 3, else: 1)

  def client_state(progress, %{pathMissionTypeEnum: type}) when type in [@holdout, @power_map] or type in 4..7,
    do: if(started?(progress), do: 3, else: 2)

  def client_state(progress, %{pathMissionTypeEnum: @scavenger_hunt}),
    do: if(band(progress.state_flags, bsl(1, 30)) != 0, do: 3, else: 2)

  def client_state(_progress, _row), do: 3

  @doc """
  How the client counts a mission's objective flags: `:count` (the flags are a
  number: Scan percent, Assassinate, SWAT, Hub, Infrastructure, Datacube,
  PowerMap), `:bits` (a checklist bitmask: Area, Vista, Scout, ScavengerHunt,
  ActivateChecklist, FieldStudy, SpecimenSurvey, Mayor, Sheriff, ScanChecklist,
  Demolition/Rescue with a mode) or `:flag` (only completed counts: Holdout,
  Door, ExploreZone, Experimentation).
  """
  @spec style(map()) :: :count | :bits | :flag
  def style(%{pathMissionTypeEnum: type} = row) do
    cond do
      type in [@holdout, @explorer_door, @explore_zone, @experimentation] ->
        :flag

      type in [@scan, @assassinate, @swat, @settler_hub, @infrastructure, @datacube, @power_map] ->
        :count

      type in [@demolition, @rescue_mission] ->
        if match?({:activate, _}, driver(row)), do: :count, else: :bits

      true ->
        :bits
    end
  end

  @doc """
  How many a mission needs, as the client's GetNumNeeded (`0x14056d330`)
  computes it where the tables say: target counts, PathExplorerArea node
  counts, clue counts, PowerMap collectQuantity, PathSettlerHub /
  PathSettlerInfrastructure missionCount, non-empty Mayor / SpecimenSurvey /
  FieldStudy texts and Sheriff quests, ScanChecklist checklistCount; 100 for
  Scan (percent). A DatacubeDiscovery needs the datacubes of its zone that the
  player's faction can find (`faction_id`, a Faction2 id; nil: both factions'), as the
  client's count does (`0x1404a85e0`); designed: those that have a creature. Flag types need 1.
  """
  @spec needed_for(map(), non_neg_integer() | nil) :: pos_integer()
  def needed_for(row, faction_id \\ nil)

  def needed_for(%{pathMissionTypeEnum: type, objectId: object} = row, faction_id) do
    n =
      cond do
        type in [@assassinate, @swat, @demolition, @rescue_mission, @explorer_activate_checklist] ->
          case PathData.target(row),
            do: (
              nil -> 1
              target -> needed(target)
            )

        type == @scan ->
          100

        type == @scan_checklist ->
          field(PathData.row(:scientist_creature_info, object), :checklistCount)

        type in [@explorer_area, @vista, @scout] ->
          length(BezgelorWorld.Path.Explorer.nodes(row))

        type == @scavenger_hunt ->
          length(clues(object))

        type == @power_map ->
          field(PathData.row(:power_map, object), :collectQuantity)

        type == @settler_hub ->
          field(PathData.row(:settler_hub, object), :missionCount)

        type == @infrastructure ->
          field(PathData.row(:infrastructure, object), :missionCount)

        type == @mayor ->
          texts(PathData.row(:mayor, object), "localizedTextId", 0..7)

        type == @sheriff ->
          nonzero(PathData.row(:sheriff, object), "quest2IdSheriff", 0..7)

        type == @specimen_survey ->
          texts(PathData.row(:specimen_survey, object), "localizedTextIdObjective", 0..9)

        type == @field_study ->
          texts(PathData.row(:field_study, object), "localizedTextIdChecklist", 0..7)

        type == @datacube ->
          length(BezgelorWorld.Path.Scientist.zone_datacubes(object, faction_id))

        true ->
          1
      end

    max(n, 1)
  end

  def needed_for(_row, _faction_id), do: 1

  @doc "The clue ids of a scavenger hunt, in order (their index is the objective bit)."
  @spec clues(non_neg_integer()) :: [non_neg_integer()]
  def clues(hunt_id) do
    case PathData.row(:scavenger_hunt, hunt_id) do
      nil ->
        []

      hunt ->
        for i <- 0..6, id = Map.get(hunt, :"pathExplorerScavengerClueId0#{i}", 0), id > 0, do: id
    end
  end

  defp field(nil, _key), do: 1
  defp field(row, key), do: Map.get(row, key, 1)

  defp nonzero(nil, _prefix, _range), do: 1

  defp nonzero(row, prefix, range) do
    Enum.count(range, fn i ->
      Map.get(row, column(prefix, i), 0) != 0
    end)
  end

  # Text columns the client counts: GetNumNeeded skips a text that is empty (0x14056d4eb SpecimenSurvey,
  # 0x1405726f0 FieldStudy, 0x14056d538 Mayor). "Elemental Life" (2218) names eight texts, two of them "":
  # six objectives, not eight.
  defp texts(nil, _prefix, _range), do: 1

  defp texts(row, prefix, range),
    do: Enum.count(range, &(BezgelorData.Names.text(Map.get(row, column(prefix, &1), 0)) != nil))

  defp column(prefix, i),
    do: String.to_atom(prefix <> String.pad_leading(Integer.to_string(i), 2, "0"))

  @doc """
  Advance a mission: `{:add, n}` (a count), `{:add, n, needed}` (a count whose need the caller knows),
  `{:contribute, avenue, n}` (a count and a Settler hub's avenue: what the full avenue doesn't take counts for
  nothing), `{:bit, index}` (a checklist bit;
  ignored past what the mission needs), `{:check, unit_bit}` (one more unit of a checklist whose units
  hold their own bits, which can lie past what the mission needs: `add_check/3`), `:start` (started, no progress: a
  Soldier beacon, a scavenger hunt's start creature) or `:complete`. A completed mission doesn't change.
  """
  @spec advance(
          progress(),
          map(),
          {:add, non_neg_integer()}
          | {:add, pos_integer(), pos_integer()}
          | {:contribute, non_neg_integer(), pos_integer()}
          | {:bit, non_neg_integer()}
          | {:check, non_neg_integer() | nil}
          | {:flags, non_neg_integer()}
          | :start
          | :complete
        ) :: progress()
  def advance(%{completed: true} = progress, _row, _step), do: progress

  def advance(progress, row, :complete), do: complete(progress, row)

  # A scavenger hunt's start creature was used.
  def advance(progress, %{pathMissionTypeEnum: @scavenger_hunt}, :start),
    do: %{progress | state_flags: bor(progress.state_flags, @hunt_started)}

  # Started without progress: a Soldier mission's beacon was used (Unlocked -> Started).
  def advance(progress, _row, :start),
    do: %{progress | state_flags: bor(progress.state_flags, @started)}

  # Raw flags for a type the client doesn't count (ExploreZone's visited subzones).
  def advance(progress, _row, {:flags, flags}), do: %{progress | objective_flags: flags}

  # A build at a Settler hub: the mission counts what its avenue takes, up to the avenue's maximum.
  def advance(progress, %{pathMissionTypeEnum: @settler_hub} = row, {:contribute, avenue, n}) do
    hub = PathData.row(:settler_hub, row.objectId) || %{}
    {flags, taken} = BezgelorWorld.Path.Settler.fill_avenue(progress.state_flags, hub, avenue, n)
    advance(%{progress | state_flags: flags}, row, {:add, taken})
  end

  def advance(progress, row, {:add, n}), do: advance(progress, row, {:add, n, needed_for(row)})

  def advance(progress, _row, {:add, n, needed}) do
    count = min(progress.objective_flags + n, needed)

    %{
      progress
      | objective_flags: count,
        state_flags: bor(progress.state_flags, @started),
        completed: count >= needed
    }
  end

  # A count known as a whole (a discovery's datacubes); what was counted before is kept.
  def advance(%{objective_flags: counted} = progress, _row, {:count, n, needed}) do
    count = n |> max(counted) |> min(needed)

    if count == counted and count < needed,
      do: progress,
      else: advance(%{progress | objective_flags: count}, nil, {:add, 0, needed})
  end

  def advance(progress, row, {:check, unit_bit}),
    do: add_check(progress, %{count: needed_for(row)}, unit_bit)

  def advance(progress, row, {:bit, index}) do
    needed = needed_for(row)

    flags =
      if index < min(needed, 32),
        do: bor(progress.objective_flags, bsl(1, index)),
        else: progress.objective_flags

    %{
      progress
      | objective_flags: flags,
        state_flags: bor(progress.state_flags, @started),
        completed: popcount(flags) >= needed
    }
  end

  @doc "Is checklist bit `index` of a mission set?"
  @spec bit?(progress(), non_neg_integer()) :: boolean()
  def bit?(progress, index), do: band(progress.objective_flags, bsl(1, index)) != 0

  @doc """
  Path XP for completing a mission at path `level` (designed): a fifth of the
  XP between the current path level and the next (PathLevel.tbl), and at least
  the client's own mission XP figure (PathMission `GetRewardXp` returns
  GameFormula 378 dataint0, 25; no UI shows it). Five missions per path level
  takes a player who does most of a zone's missions to path level 30 around
  the level cap, as on live.
  """
  @spec reward_xp(0..3, pos_integer()) :: non_neg_integer()
  def reward_xp(path, level) do
    floor_xp =
      case BezgelorData.Store.get_game_formula(378) do
        {:ok, %{dataint0: xp}} when xp > 0 -> xp
        _ -> 25
      end

    case {PathData.xp_for_level(path, level), PathData.xp_for_level(path, level + 1)} do
      {current, next} when is_integer(current) and is_integer(next) ->
        max(floor_xp, round((next - current) / 5))

      _ ->
        floor_xp
    end
  end
end
