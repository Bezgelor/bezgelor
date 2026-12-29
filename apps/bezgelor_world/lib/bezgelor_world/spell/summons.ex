defmodule BezgelorWorld.Spell.Summons do
  @moduledoc """
  SummonCreature (Spell4Effects type 0x15): the spell puts creatures in the world for its caster.
  NexusForever has the type and no handler; the client has no code for it (the creature comes to
  it as any other, ServerEntityCreate).

  ## Evidence

  The 1,951 rows read, by the values they share:

    * `dataBits00`: the Creature2 (683 different; Fear Fetish Mojo's 108392: 31530 "Moodie Fear
      Fetish - Q6667"; the Skug Queen's 7702 "Skug Larva - Summoned NPC");
    * `dataBits02`: how many (1 in 1,842 rows; up to 15);
    * `dataBits03` and `dataBits04`: whole metres, the nearest and farthest it is put from where
      the row lands (5 and 5 in 682 rows; 10 and 12 for the Shadow Master's minions; none for the
      Fetish, which is put at the point);
    * `dataBits05`: degrees, 90, 180, 270, 360 and steps of 72 or 60 across the rows of one spell
      (the Shadow Master's 0/72/144/216/288, the Warplot ship's 60/180/300): the direction each
      row's creature is put in, round the spot the row lands on;
    * the row's `targetFlags`: where (1 the caster, 1,268 rows; 2 the primary target, 580: the
      Fetish at its cast's field unit, `Spell.FieldUnit`; 4 the telegraph's targets);
    * `durationTime`: how long it stays (60 s in 560 rows, 10 s in 187; none in 197);
    * `dataBits06`: a TelegraphDamage of the row's own spell, whose spot the creature comes out of. In 70 of the 92 rows
      that have a value it is one of the spell's own (Spell4Telegraph), over 30 spells, a different one for each row of a
      spell with several: Divide and Conquer (57345) has 8362 to 8364, 6 m ahead of the caster and 6 m to either side,
      Release Drones (63374) six circles 20 to 23 m off. A recording on the retail servers (youtube ruuZRgLYlWQ, 15:38 to
      15:40) shows the first: the circles, then a Spawnling out of each.

  Not read (no meaning found in the client or the tables): `dataBits01` (164 values, 1 to 636;
  the Fetish's 17; the same value across unrelated creatures, perhaps a behaviour of the retail
  server's own), `dataBits06` in the other 22 rows (15 spells: 8663 in six Settler spells, 8 in five), `dataBits07`
  (4294967293 in 33 rows), `dataBits08` (6 rows, Spell4-like ids), `dataBits09` (18 rows).

  ## What the server does

  `actions/4` turns each row into `{:summon_creature, caster_guid, summon}` for each target its
  flags take; `BezgelorWorld.Zone.Summons` puts `count` creatures at their spots for the caster
  and takes them away when the duration runs out. The row's duration still holds the cast's
  ServerSpellFinish (Fear Fetish Mojo's 10 s, as before).

  **Designed** (docs/design/designed-values.md, "Spells: auras and effects"): each creature is put
  `dataBits03`..`dataBits04` m (a random distance between them) from the spot (its telegraph's, where the row names one) in the direction
  `dataBits05` degrees round from the caster's facing, facing as the caster; on the caster's
  faction and level; a player's creature only fights back, a creature's joins its summoner's fight;
  a row with no duration lasts `undated_ms/0`.

  ## A trail to the step it is for

  A row whose caster prerequisite is only "objective N of quest Q is the active one" (type 43,
  Equal) is put for that step, and when objective N is about a unit (its `data` is a Creature2),
  the creature runs to the nearest of those units (`goal_creature_id`, `Zone.Summons.send_off/4`).
  Across the client data three rows match: Sylvan Test of Spirit's Sense (Spell4 36715) puts the
  Scent Trail 33496, 33498 or 33499 for the dig on (objectives 3, 4 and 5, prerequisites
  12683-12685), each dig a Dig Spot (33216, 33224, 33225). That it runs, straight, at the
  creature's run speed, is **designed** (docs/design/designed-values.md, "Spells: auras and
  effects"); the data gives no path or speed, and retail moved it from a server script.

  ## Over its spot

  The Aquaplasm Sample (59003) of an Ikthian Vent ("Aqua Hysteria" 9374, Spell4 69530) hangs in the air over the vent
  (`@overhead`), where the same spell throws the player past it. The row says nothing of a height; the archive's sightings
  of the sample do (docs/design/designed-values.md, "Ikthian Vents").
  """

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store

  @effect_summon_creature 0x15
  # "Create Portal - Capital City" (Spell4Base 38229) puts "Scientist - Invis Unit - Portal to Illium" (68264,
  # Dominion) or "Scientist -Invis unit - Portal to Thayd" (68259, Exile); neither has an activate spell, so nobody
  # could use the portal (GitHub #2589, #2574). The zones' portal abilities put the usable portals of the same
  # capitals, "Scientist - Portal to Illium" (53899, activate 58846 "Portal CSI Teleport - Illium") and "Scientist -
  # Portal to Thayd" (53902, 58851): the capital ability puts those. Designed (docs/design/designed-values.md).
  @usable_portals %{68_264 => 53_899, 68_259 => 53_902}
  # How far over the row's spot a creature hangs (m). The Aquaplasm Sample: the Jabbithole archive saw 18, each over a
  # vent, 22.5 to 24 m up.
  @overhead %{59_003 => 23.0}
  # A row with no durationTime: designed (none in the data says how long).
  @undated_ms 300_000

  @type t :: %{
          optional(:goal_creature_id) => pos_integer() | nil,
          optional(:keep_height) => boolean(),
          creature_id: pos_integer(),
          source_spell4_id: non_neg_integer(),
          count: pos_integer(),
          position: {float(), float(), float()},
          yaw: float(),
          angle: float(),
          min_distance: float(),
          max_distance: float(),
          duration_ms: pos_integer()
        }

  # Prerequisite type 43, IsObjectiveActive; comparison 1, Equal (`Spell.Prerequisite`).
  @prerequisite_objective_active 43
  @equal 1

  @doc "The SummonCreature effect type."
  @spec type() :: non_neg_integer()
  def type, do: @effect_summon_creature

  @doc "How long a creature of a row with no duration stays (ms, designed)."
  @spec undated_ms() :: pos_integer()
  def undated_ms, do: @undated_ms

  @doc """
  The `{:summon_creature, caster_guid, summon}` actions of a SummonCreature `effect` of `spell4`
  cast by `caster`: one for each target whose flags match the row's targetFlags. `target_position` is where the
  cast was aimed, for a telegraph that lies there. Pure.
  """
  @spec actions(map(), [map()], map(), map(), {number(), number(), number()} | nil) :: [
          {:summon_creature, non_neg_integer(), t()}
        ]
  def actions(effect, targets, caster, spell4, target_position \\ nil) do
    flags = Map.get(effect, :targetFlags, 0) || 0

    for t <- targets,
        Bitwise.band(t.flags, flags) != 0,
        (Map.get(effect, :dataBits00) || 0) > 0,
        do: {:summon_creature, caster.guid, summon(effect, t.unit, caster, spell4, target_position)}
  end

  @doc """
  Whether an instance of `world_id` at `difficulty` (0 normal, 1 veteran) puts no `creature_id` for a
  SummonCreature row: its instance data's `skip_summons` (`{"normal": [creature2 ids], "veteran": [...]}`).
  Opt-in: an instance without the key skips none. The Ruins of Kel Voreth's normal Bloodsucker Flea casts the
  same Bloodburst 63099 as the veteran one, whose row summons the veteran Bloodspawn 56575 (about 170,000
  health at level 25); retail had Bloodspawn on veteran only.
  """
  @spec skipped?(integer(), integer(), integer()) :: boolean()
  def skipped?(world_id, difficulty, creature_id) do
    case BezgelorData.Instances.for_world(world_id) do
      %{"skip_summons" => %{} = skip} ->
        creature_id in List.wrap(skip[if(difficulty == 1, do: "veteran", else: "normal")])

      _ ->
        false
    end
  end

  @doc "What a SummonCreature `effect` of `spell4` puts at `at` (a Spell.Unit) for `caster`."
  @spec summon(map(), map(), map(), map(), {number(), number(), number()} | nil) :: t()
  def summon(effect, at, caster, spell4, target_position \\ nil) do
    {near, far} =
      Enum.min_max([Map.get(effect, :dataBits03) || 0, Map.get(effect, :dataBits04) || 0])

    creature_id = Map.get(@usable_portals, Map.get(effect, :dataBits00), Map.get(effect, :dataBits00))
    overhead = Map.get(@overhead, creature_id)
    {x, y, z} = spot(effect, at.position, target_position, yaw(caster), spell4)

    %{
      creature_id: creature_id,
      source_spell4_id: Map.get(spell4, :id, 0),
      count: max(Map.get(effect, :dataBits02) || 1, 1),
      position: {x, y + (overhead || 0), z},
      keep_height: overhead != nil,
      yaw: yaw(caster),
      angle: (Map.get(effect, :dataBits05) || 0) / 1,
      min_distance: near / 1,
      max_distance: far / 1,
      duration_ms:
        case Map.get(effect, :durationTime) do
          ms when is_integer(ms) and ms > 0 -> ms
          _ -> @undated_ms
        end,
      goal_creature_id: goal_creature_id(effect)
    }
  end

  @doc """
  The Creature2 a row's creature runs to, or nil: the unit of objective N of quest Q when the
  row's caster prerequisite is only "objective N of Q is active" (see the moduledoc).
  """
  @spec goal_creature_id(map()) :: pos_integer() | nil
  def goal_creature_id(effect) do
    with id when is_integer(id) and id > 0 <- Map.get(effect, :prerequisiteIdCasterApply),
         {:ok, p} <- BezgelorData.get_prerequisite(id),
         [{@prerequisite_objective_active, @equal, quest_id, index}] <- conditions(p),
         {:ok, info} <- BezgelorWorld.Quest.Info.get(quest_id),
         %{data: creature_id} when is_integer(creature_id) and creature_id > 0 <-
           Enum.at(info.objectives, index),
         {:ok, _creature} <- BezgelorData.get_creature(creature_id) do
      creature_id
    else
      _ -> nil
    end
  end

  defp conditions(p) do
    for i <- 0..2,
        type = Map.get(p, :"prerequisiteTypeId#{i}", 0) || 0,
        type != 0,
        do:
          {type, Map.get(p, :"prerequisiteComparisonId#{i}", 0), Map.get(p, :"objectId#{i}", 0),
           Map.get(p, :"value#{i}", 0)}
  end

  @doc """
  The spots of `summon`'s creatures: `count` of them, each `min_distance`..`max_distance` from
  its position (`random.()` in [0, 1) picks between them) in the direction `angle` degrees round
  from its facing. Forward is (-sin yaw, -cos yaw).
  """
  @spec positions(t(), (-> float())) :: [{float(), float(), float()}]
  def positions(summon, random \\ &:rand.uniform/0) do
    {x, y, z} = summon.position
    heading = summon.yaw + summon.angle * :math.pi() / 180

    for _ <- 1..summon.count do
      d = summon.min_distance + (summon.max_distance - summon.min_distance) * random.()
      {x - :math.sin(heading) * d, y / 1, z - :math.cos(heading) * d}
    end
  end

  # Where the row's own telegraph lies when `dataBits06` names one of its spell's, else where the row lands.
  # (a telegraph with targetTypeFlags 0x2 lies at the target: `Spell.Caster`'s telegraphs)
  @telegraph_at_target 0x02
  defp spot(effect, position, target_position, yaw, spell4) do
    with id when is_integer(id) and id > 0 <- Map.get(effect, :dataBits06),
         %{} = telegraph <- Enum.find(Store.get_spell4_telegraphs(Map.get(spell4, :id, 0)), &(&1.id == id)) do
      at_target? = Bitwise.band(Map.get(telegraph, :targetTypeFlags) || 0, @telegraph_at_target) != 0
      Telegraph.new(telegraph, (at_target? && target_position) || position, yaw).position
    else
      _ -> position
    end
  end

  defp yaw(%{rotation: {yaw, _, _}}) when is_number(yaw), do: yaw / 1
  defp yaw(_), do: 0.0
end
