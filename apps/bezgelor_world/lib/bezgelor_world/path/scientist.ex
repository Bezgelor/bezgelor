defmodule BezgelorWorld.Path.Scientist do
  @moduledoc """
  Scientist missions, the rules (pure): scans with the scanbot (Scan 2,
  ScanChecklist 14, FieldStudy 20, SpecimenSurvey 23), datacube discovery
  (24) and experimentation (22). NexusForever has none of it.

  From the client: the scanbot profiles (PathScientistScanBotProfile: its
  creature, scanTimeMS, maxSeekDistance, cooldowns), the scan data of a mission
  (PathScientistCreatureInfo: checklistCount, the buff spell4IdBuff00 a scan
  gives), the messages (ServerPathScientistScanbotState,
  ...AddCreatureInfoToCreature, ...AddFieldStudyToCreature,
  ...AddSpecimenSurveyToCreature). Designed (docs/design/designed-values.md,
  "Paths"):

    * **what can be scanned** for a mission: `BezgelorData.Paths.scan_targets/1`
      (derived from the creature data; see the tool's notes), for a SpecimenSurvey the
      creatures of `BezgelorData.Paths.survey_objectives/1`;
    * **how a scan happens**: with the scanbot out, the player's current
      target is scanned when it is a scan target within the profile's
      maxSeekDistance (live: target, then the path action); the scan takes the
      profile's scanTimeMS and the scanbot then cools down for
      minCooldownTimeMs. Each unit is scanned once per player;
    * **what a scan is worth**: Scan missions #{20}% (five scans); a
      ScanChecklist the scanned unit's own bit (its spawn's QuestChecklistIdx) and
      a SpecimenSurvey the bit of the objective the creature belongs to, the
      bits the client itself asks for before it offers a scan (0x140573dc0,
      0x140574160); a FieldStudy the lowest free bit (what the subject does
      while it is scanned is not looked at);
    * a datacube discovery counts each distinct datacube creature of the
      zone (Creature2.datacubeId, Datacube type 0) the player activates;
    * an experiment's code is four of its patterns drawn at random (a pattern
      may repeat), new each time the window opens; the client scores the
      attempts and reports only a solved code, which completes the mission.
  """

  import Bitwise

  alias BezgelorData.Lore
  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Path.Missions
  alias BezgelorWorld.Spell.Prerequisite

  @scan 2
  @scan_checklist 14
  @field_study 20
  @experimentation 22
  @specimen_survey 23
  @datacube 24

  @scan_percent 20
  @default_profile 1
  # How far from the scanned unit the scanbot hovers (designed: inside every profile's scanAOERange).
  @scan_hover 3.0

  @doc "Mission types a scan advances."
  def scan_types, do: [@scan, @scan_checklist, @field_study, @specimen_survey]

  @doc "Experimentation and datacube mission types."
  def experimentation_type, do: @experimentation
  def datacube_type, do: @datacube

  @doc "Percent one scan adds to a Scan mission."
  def scan_percent, do: @scan_percent

  @doc "A scanbot profile row (default profile #{@default_profile} when unknown)."
  def profile(id) do
    PathData.row(:scanbot_profile, id) || PathData.row(:scanbot_profile, @default_profile) ||
      %{
        id: @default_profile,
        creature2Id: 12_664,
        scanTimeMS: 3_200,
        maxSeekDistance: 30.0,
        minCooldownTimeMs: 5_000
      }
  end

  @doc "Scan duration (ms) of a profile."
  def scan_ms(profile), do: max(Map.get(profile, :scanTimeMS, 3_200), 500)

  @doc "Cooldown (ms) after a scan."
  def cooldown_ms(profile), do: max(Map.get(profile, :minCooldownTimeMs, 5_000), 0)

  @doc """
  The cast that shows a scan (#1297): Spell4 45403 "Scientist Scanbot Scan" (Spell4Base 29445,
  "EverstarGrove - Medical Scanbot Scan - Flavor Fluff"), a visual-only spell. Its visual group
  (9317) plays VisualEffect 13200 on the caster, the scanbot model's own AP_State0_State1,
  AP_State1_Idle and AP_State1_State0 sequences (ModelSequence 1109, 1120, 1112: the scanning
  pose), and VisualEffect 22367 (Decor_FadeIn.m3, a 2 s glow) on the target. The client's tables
  name no scan spell for the player's own scanbot (PathScientistScanBotProfile has no spell
  column), so this flavor spell, made for a scanbot creature, is the chosen look. Designed
  (docs/design/designed-values.md, "Scientist scanbot scan visual").
  """
  def scan_visual_spell, do: 45_403

  @doc "How near the unit the scanbot must be for the scan's beam (scanAOERange, 6 m when unset)."
  def scan_reach(profile) do
    case Map.get(profile, :scanAOERange, 6.0) do
      d when is_number(d) and d > 0 -> d / 1
      _ -> 6.0
    end
  end

  @doc """
  Where the scanbot hovers while it scans: #{@scan_hover} m from the scanned unit at `target`, on
  the side of the player at `player` (so it does not fly through the unit), at the higher of the
  unit's and the player's height: a unit whose origin lies in the ground (a crystal, a plant) would
  otherwise put the bot under the terrain (seen in the client test of #1297).
  """
  def scan_spot({tx, ty, tz}, {px, py, pz}) do
    dx = px - tx
    dz = pz - tz
    len = :math.sqrt(dx * dx + dz * dz)

    y = max(ty, py)

    if len < 0.01,
      do: {tx, y, tz},
      else: {tx + dx / len * @scan_hover, y, tz + dz / len * @scan_hover}
  end

  @doc "The yaw that faces from `from` to `to` (forward is (-sin yaw, -cos yaw), as for pets)."
  def yaw_towards({fx, _, fz}, {tx, _, tz}), do: :math.atan2(-(tx - fx), -(tz - fz))

  @doc "How far from the player the scanbot scans."
  def seek_distance(profile) do
    case Map.get(profile, :maxSeekDistance, 30.0) do
      d when d > 0 -> d / 1
      _ -> 30.0
    end
  end

  @doc """
  The step a scan of a unit of creature `creature_id`, whose spawn has checklist index `unit_bit`, makes
  on mission `row`, or nil when it makes none: the creature isn't one of its targets, or what it stands
  for is done. A ScanChecklist takes the unit's own bit (the lowest free one for a unit whose index is
  not 0 to 31), a SpecimenSurvey the bit of the creature's objective: the client asks for that bit
  before it offers the scan, so another bit would show a unit done that is not and leave this one open.
  """
  @spec scan_step(map(), map(), non_neg_integer(), non_neg_integer() | nil) :: tuple() | nil
  def scan_step(%{pathMissionTypeEnum: type} = row, progress, creature_id, unit_bit \\ nil) do
    full? = full?(row, progress)

    if creature_id in targets(row) and open_creature?(row, progress, creature_id, full?) and
         open_unit?(row, progress, unit_bit, full?) do
      cond do
        type == @scan -> {:add, @scan_percent}
        type == @specimen_survey -> {:bit, objective_index(row, creature_id)}
        type == @scan_checklist and Missions.own_bit?(unit_bit) -> {:check, unit_bit}
        true -> {:bit, next_bit(progress.objective_flags)}
      end
    end
  end

  @doc """
  Has a mission every bit it needs without being completed (its need was once counted too high)? It then
  takes one more scan of any target, which completes it.
  """
  @spec full?(map(), map()) :: boolean()
  def full?(%{pathMissionTypeEnum: @scan}, _progress), do: false
  def full?(_row, %{objective_flags: 0}), do: false

  def full?(row, progress),
    do: Missions.popcount(progress.objective_flags) >= Missions.needed_for(row)

  @doc """
  Does mission `row` still want a scan of target creature `creature_id`: it can be used by now
  (`ready?/3`) and, for a SpecimenSurvey, its objective is open? `full?` is `full?/2`'s answer.
  """
  @spec open_creature?(map(), map(), non_neg_integer(), boolean()) :: boolean()
  def open_creature?(
        %{pathMissionTypeEnum: @specimen_survey} = row,
        progress,
        creature_id,
        full?
      ),
      do:
        ready?(row, progress, creature_id) and
          (full? or not Missions.bit?(progress, objective_index(row, creature_id)))

  def open_creature?(row, progress, creature_id, _full?), do: ready?(row, progress, creature_id)

  @doc "Does mission `row` still want a scan of a unit with checklist index `unit_bit`?"
  @spec open_unit?(map(), map(), non_neg_integer() | nil, boolean()) :: boolean()
  def open_unit?(%{pathMissionTypeEnum: @scan_checklist}, progress, unit_bit, full?),
    do: full? or not Missions.own_bit?(unit_bit) or not Missions.bit?(progress, unit_bit)

  def open_unit?(_row, _progress, _unit_bit, _full?), do: true

  @doc "Mission types that can count more units than the world has (`all_held?/3`)."
  def unit_bound_types, do: [@scan, @scan_checklist, @specimen_survey]

  @doc """
  How many of the units in its episode `all_held?/3` has to know: a Scan ends with its fifth scan, so more than five
  units change nothing; a mission of bits needs the bit of each.
  """
  @spec units_asked(map()) :: pos_integer()
  def units_asked(%{pathMissionTypeEnum: @scan}), do: div(100, @scan_percent)
  def units_asked(_row), do: 1_000_000

  @doc """
  Has the player what the units in the mission's episode can give: every bit, or for a Scan (which counts
  scans, not units) as many scans as there are units? `units` are the targets that stand in
  its episode, `[{creature_id, checklist index}]`. Some missions need more than that: "Forgotten
  Filtration" (1693) needs five scans, and the world has a frame and three valves. Such a mission is
  complete with what there is (designed). False where there are no units and, for a mission
  of bits, where one has no bit of its own.
  """
  @spec all_held?(map(), map(), [{non_neg_integer(), non_neg_integer() | nil}]) :: boolean()
  def all_held?(%{pathMissionTypeEnum: @scan}, progress, units),
    do: units != [] and progress.objective_flags >= @scan_percent * length(units)

  def all_held?(row, progress, units) do
    bits =
      Enum.map(units, fn {creature_id, unit_bit} ->
        case row do
          %{pathMissionTypeEnum: @specimen_survey} -> objective_index(row, creature_id)
          _ -> unit_bit
        end
      end)

    bits != [] and
      Enum.all?(bits, &(Missions.own_bit?(&1) and Missions.bit?(progress, &1)))
  end

  # PrerequisiteType PlayerPathMissionObjectiveIsCompleted: a bit of a path mission.
  @mission_bit 220

  @doc """
  Can a unit of creature `creature_id` be used yet at this point of mission `row`? Its own interaction
  condition (Creature2 prerequisiteIdAnimState) says so where it reads bits of this mission: the Power
  Infuser Control Panel (56579) of "Power of the Resonator" (3242) waits for the two Eldan Generator
  Controllers (32902: bits 4 and 5). Every other unit can.
  """
  @spec ready?(map(), map(), non_neg_integer()) :: boolean()
  def ready?(%{id: id} = row, progress, creature_id) do
    with {:ok, creature} <- Store.get_creature_full(creature_id),
         gate when is_integer(gate) and gate > 0 <- Map.get(creature, :prerequisiteIdAnimState),
         {:ok, entry} <- Store.get_prerequisite(gate),
         true <- reads_only?(entry, id) do
      Prerequisite.met?(gate, %{path_missions: %{id => %{row: row, progress: progress}}})
    else
      _ -> true
    end
  end

  defp reads_only?(entry, mission_id) do
    conditions =
      for i <- 0..2, type = Map.get(entry, :"prerequisiteTypeId#{i}", 0), type != 0 do
        {type, Map.get(entry, :"objectId#{i}")}
      end

    conditions != [] and Enum.all?(conditions, &(&1 == {@mission_bit, mission_id}))
  end

  @doc "Which objective of a SpecimenSurvey mission a creature belongs to, or nil."
  @spec objective_index(map(), non_neg_integer()) :: non_neg_integer() | nil
  def objective_index(%{pathMissionTypeEnum: @specimen_survey, id: id}, creature_id),
    do: Enum.find_index(PathData.survey_objectives(id) || [], &(creature_id in &1))

  def objective_index(_row, _creature_id), do: nil

  @doc """
  What tells the client that a creature is a target of scan mission `row`. It keeps three lists for a
  creature, each filled by its own message, and looks a mission of each type up in its own
  (0x140570c90): the PathScientistCreatureInfo (Scan, ScanChecklist; ServerPathScientistAddCreatureInfoToCreature),
  the PathScientistFieldStudy (ServerPathScientistAddFieldStudyToCreature) and the PathScientistSpecimenSurvey
  with the objective's index (ServerPathScientistAddSpecimenSurveyToCreature).
  """
  @spec marker(map(), non_neg_integer()) ::
          {:creature_info, non_neg_integer()}
          | {:field_study, non_neg_integer()}
          | {:specimen_survey, non_neg_integer(), non_neg_integer()}
          | nil
  def marker(%{pathMissionTypeEnum: @field_study, objectId: object}, _creature_id),
    do: {:field_study, object}

  def marker(%{pathMissionTypeEnum: @specimen_survey, objectId: object} = row, creature_id) do
    case objective_index(row, creature_id) do
      nil -> nil
      index -> {:specimen_survey, object, index}
    end
  end

  def marker(row, _creature_id) do
    case creature_info(row) do
      nil -> nil
      info -> {:creature_info, info}
    end
  end

  @doc """
  Creature2 ids a scan mission counts (derived targets, plus a field study's own creature; a specimen
  survey's are those of its objectives).
  """
  def targets(%{pathMissionTypeEnum: @field_study, objectId: object, id: id}) do
    own =
      case PathData.row(:field_study, object) do
        %{creature2Id: c, targetGroupId: g} -> [c | PathData.target_group_creatures(g)]
        _ -> []
      end

    Enum.reject(Enum.uniq(own ++ PathData.scan_targets(id)), &(&1 == 0))
  end

  def targets(%{pathMissionTypeEnum: @specimen_survey, id: id}) do
    case PathData.survey_objectives(id) do
      nil -> []
      objectives -> objectives |> Enum.concat() |> Enum.uniq()
    end
  end

  def targets(%{id: id}), do: PathData.scan_targets(id)

  @doc "The PathScientistCreatureInfo id a mission's targets carry (Scan / ScanChecklist objectId), or nil."
  def creature_info(%{pathMissionTypeEnum: type, objectId: object})
      when type in [@scan, @scan_checklist],
      do: object

  def creature_info(_row), do: nil

  @doc "The buff a scan for this mission gives (PathScientistCreatureInfo.spell4IdBuff00), or nil."
  def scan_buff(row), do: info_buff(creature_info(row))

  @doc "The buff of a PathScientistCreatureInfo (spell4IdBuff00), or nil."
  def info_buff(id) do
    with id when is_integer(id) <- id,
         %{spell4IdBuff00: spell} when spell > 0 <- PathData.row(:scientist_creature_info, id) do
      spell
    else
      _ -> nil
    end
  end

  # "Shield of the Hoogle Guardian" (34686, mission 1714) is a 30 s Fluff on the scanned totem. Its visuals, which
  # the client loops as long as it lasts (VisualEffect flags 4), are a pink comet at scale 40 and a purple ring pulse at
  # scale 15: a scientist beside the totem stands inside them, and the whole screen flashes white and purple. Strong
  # flashing can hurt, so it is not cast. What it is for is in its row (dataBits01): "Hoogle Totem Protection Aura"
  # (34687, 5 % less physical damage for 3 minutes), which the scientist gets instead. No other scan buff has a
  # lasting visual of that size.
  @instead %{34_686 => 34_687}

  @doc """
  The cast a scan's buff `spell` is, `{caster, spell, target}`.

  A spell aimed at its own caster (Spell4TargetMechanics targetType 0) is the scanned unit's own, at itself: its rows on
  the caster (targetFlags 1) are about that unit. "Domesticate Timber Raven" (43453) makes its caster Friendly To All and
  takes it away, "Hacked Robot" (30955) gives it another name and side, "Bot Hack" (42566) disorients it. The live game
  shows it of 30955 (docs/design/designed-values.md, "Who casts a scan's spell").

  A spell for the units round its caster (targetType 2) is the scanned unit's too, and its circle lies round that unit:
  the burst of a Fiera Flower (41351), the gas of an egg (46977), the strength of a Girrok (39017), which a scientist
  gets inside the circle only. Seven missions show it on recordings. One with no circle to draw (no Spell4Telegraph row:
  "Mineral Coated", 39023) the unit casts at the scientist, who has it wherever they stand.

  One with rows on its target alone is cast by the scientist, at the unit: "Dissect Medusa" (76091, gore on the
  creature), "Soothed" (63671, a FactionSet), "Accelerated Plague" (31063, damage, which no unit does to itself). A spell
  aimed at one target (targetType 1, the Vitalium Glow heal 26247) is the scientist's, at the scientist. So is the one
  that takes the place of a spell whose look is not shown to a player (`@instead`).
  """
  @spec buff_cast(non_neg_integer(), unit, unit) :: {unit, non_neg_integer(), unit}
        when unit: term()
  def buff_cast(spell, scientist, _scanned) when is_map_key(@instead, spell),
    do: {scientist, @instead[spell], scientist}

  def buff_cast(spell, scientist, scanned) do
    case target_type(spell) do
      0 ->
        if(on_caster?(spell), do: {scanned, spell, scanned}, else: {scientist, spell, scanned})

      2 ->
        {scanned, spell,
         if(Store.get_spell4_telegraphs(spell) == [], do: scientist, else: scanned)}

      _ ->
        {scientist, spell, scientist}
    end
  end

  # The cast time of most of the scan spells that lie round their unit (12 of 29): as long as a scan.
  @as_long_as_a_scan 3_000
  # Spell4Effects.effectType DespawnUnit
  @effect_despawn_unit 0x61

  @doc """
  Does the scan's spell take its own unit away before the scan would be over? A Timber Raven goes 250 ms after its
  spell begins (43453), a loftite crystal after a second (47044): begun with the scan's beam, like the others
  (`Zone.PathHooks`), the beam would play on nothing. An egg goes as the scan ends (33645, 3,100 ms) or later.
  """
  @spec takes_unit_away?(non_neg_integer()) :: boolean()
  def takes_unit_away?(spell) do
    with {:unit, ^spell, :unit} <- buff_cast(spell, :scientist, :unit),
         {:ok, spell4} <- BezgelorData.get_spell(spell) do
      Enum.any?(
        Store.get_spell4_effects(spell),
        &(Map.get(&1, :effectType) == @effect_despawn_unit and
            (spell4.cast_time || 0) + (Map.get(&1, :delayTime) || 0) < @as_long_as_a_scan)
      )
    else
      _ -> false
    end
  end

  defp target_type(spell) do
    case BezgelorData.get_spell(spell) do
      {:ok, spell4} -> Store.spell4_target_type(spell4)
      _ -> nil
    end
  end

  defp on_caster?(spell),
    do:
      Enum.any?(Store.get_spell4_effects(spell), &(((Map.get(&1, :targetFlags) || 0) &&& 1) != 0))

  # Datacubes that stand nowhere here: neither the client's tables nor the capture say where "Questionable Omniscience"
  # (61, Whitevale), "Destructive Conclusion" (610, the Southern Grimvault) and "Negative Consequences" (665, Blighthaven)
  # were. No mission asks for one until it has a place (`datacube_places_test.exs` says when to take it out of this list).
  @no_place [61, 610, 665]

  @doc "The datacubes with a unit that stands nowhere in our world, so that no player can find them."
  @spec datacubes_without_place() :: [non_neg_integer()]
  def datacubes_without_place, do: @no_place

  @doc """
  The datacubes a DatacubeDiscovery mission (objectId = PathScientistDatacubeDiscovery)
  counts for a player of `faction_id` (a Faction2 id; nil: both factions'): Datacube rows of
  type 0 in its zone that a creature holds and that are for everybody or for that faction
  (`datacubeFactionEnum`). Whitevale, Farside and the Southern Grimvault have datacubes of each
  faction, which the other one never sees. One that stands nowhere yet is left out (`datacubes_without_place/0`).
  """
  @spec zone_datacubes(non_neg_integer(), non_neg_integer() | nil) :: [non_neg_integer()]
  def zone_datacubes(discovery_id, faction_id \\ nil) do
    faction = PathData.faction_enum(faction_id) || 0

    with %{worldZoneId: zone} <- PathData.row(:datacube_discovery, discovery_id) do
      held =
        for {_creature, datacube} <- PathData.datacube_creatures(),
            into: MapSet.new(),
            do: datacube

      for d <- Store.get_zone_datacubes(zone),
          Map.get(d, :datacubeTypeEnum, 0) == 0,
          MapSet.member?(held, d.id),
          Lore.for_faction?(d, faction),
          d.id not in @no_place,
          do: d.id
    else
      _ -> []
    end
    |> Enum.sort()
  end

  @doc """
  The step activating a datacube creature makes on a discovery mission of a player of
  `faction_id` who has the datacubes `found`, or nil: how many of the zone's they have with it, whenever and on
  whatever path the others were read.
  """
  @spec datacube_step(map(), non_neg_integer(), MapSet.t(), non_neg_integer() | nil) ::
          tuple() | nil
  def datacube_step(row, creature_id, found, faction_id \\ nil)

  def datacube_step(
        %{pathMissionTypeEnum: @datacube, objectId: object},
        creature_id,
        found,
        faction_id
      ) do
    cubes = zone_datacubes(object, faction_id)

    with datacube when is_integer(datacube) <- PathData.datacube_for_creature(creature_id),
         true <- datacube in cubes do
      {:count, Enum.count(cubes, &(&1 == datacube or MapSet.member?(found, &1))), length(cubes)}
    else
      _ -> nil
    end
  end

  def datacube_step(_row, _creature, _found, _faction_id), do: nil

  @doc "The datacubes the character has read (`BezgelorWorld.Lore.Datacubes`), while it is online."
  @spec read_datacubes(integer() | nil) :: MapSet.t(non_neg_integer())
  def read_datacubes(character_id) do
    for {{:datacube, id}, _progress} <- BezgelorWorld.Progress.PlayerCache.datacubes(character_id),
        into: MapSet.new(),
        do: id
  end

  @code_length 4
  @scan_mission_types [@scan, @scan_checklist, @field_study, @specimen_survey]

  @doc """
  The patterns the client offers for experiment `experiment_id`: its
  PathScientistExperimentationPattern ids whose pathMissionId is a scan mission
  (the client's loader 0x1406188b0 keeps a pattern only when that mission's type
  is Scan, ScanChecklist, FieldStudy or SpecimenSurvey).
  """
  @spec experiment_patterns(non_neg_integer()) :: [non_neg_integer()]
  def experiment_patterns(experiment_id) do
    for %{id: id, pathMissionId: mission} <- PathData.experimentation_patterns(experiment_id),
        match?(
          %{pathMissionTypeEnum: t} when t in @scan_mission_types,
          PathData.mission(mission)
        ),
        do: id
  end

  @doc """
  A new code for experiment `experiment_id`: #{@code_length} pattern ids, each
  drawn from `experiment_patterns/1` (a pattern may repeat), or nil when the
  experiment has none. The client keeps it as the answer
  (ServerPathScientistExperimentationInvoke, handler 0x140618ed0) and scores
  each attempt against it itself.
  """
  @spec experiment_code(non_neg_integer(), ([non_neg_integer()] -> non_neg_integer())) ::
          [non_neg_integer()] | nil
  def experiment_code(experiment_id, pick \\ &Enum.random/1) do
    case experiment_patterns(experiment_id) do
      [] -> nil
      patterns -> for _ <- 1..@code_length, do: pick.(patterns)
    end
  end

  @doc "The 16 bytes of a code (#{@code_length} little-endian uint32 pattern ids), as both messages carry it."
  @spec code_bytes([non_neg_integer()]) :: binary()
  def code_bytes(code), do: for(id <- code, into: <<>>, do: <<id::little-32>>)

  defp next_bit(flags), do: Enum.find(0..31, 31, &(band(flags, bsl(1, &1)) == 0))
end
