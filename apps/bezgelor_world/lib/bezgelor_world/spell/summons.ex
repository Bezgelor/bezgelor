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

  ## Rows a script does

  Sylvan Test of Spirit's Sense (Spell4 36715) has a row for the Scent Trail of each of its three digs, behind
  "objective 3, 4 or 5 is active" (prerequisites 12683 to 12685). The digs are not sequential steps, so all three are
  active at once here. A recording of the live servers has one trail,
  along a spline of the client's: `BezgelorWorld.Scripts.SylvanTestOfSpirit.Bar` sends it, and `actions/5` puts none.

  ## The personal stations

  Two items of the store put a station up for their user: the Personal Banking Terminal (spell 82069, "Summon Temporary
  Banking Terminal") and the Personal Runecrafting Station (82386). Their spells have no SummonCreature row, only a Fluff:
  retail's server put the unit. The client's tables name the two (Creature2 71447 "Store - Personal Bank" and 71681 "Store -
  Personal Runecrafting Station") and their tooltips say the rest: for 3 minutes, and no other player can use them (texts
  695524 and 703115). `station/2` puts them (docs/design/designed-values.md, "The personal stations").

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
          optional(:keep_height) => boolean(),
          optional(:personal) => boolean(),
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

  # The personal stations: the item's spell => its station, for how long, and how far ahead of its user (m, ours: within the
  # 3 m the runecrafting station is used from).
  @stations %{82_069 => 71_447, 82_386 => 71_681}
  @station_ms 180_000
  @station_ahead 2.5

  # Spells whose creatures their script puts (see the moduledoc).
  @scripted [36_715]

  @doc "Does the spell put its caster's own station up (`station/2`)? It is about its caster, whatever they have targeted."
  @spec station?(non_neg_integer() | nil) :: boolean()
  def station?(spell4_id), do: is_map_key(@stations, spell4_id)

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
        Map.get(spell4, :id) not in @scripted,
        Bitwise.band(t.flags, flags) != 0,
        (Map.get(effect, :dataBits00) || 0) > 0,
        do: {:summon_creature, caster.guid, summon(effect, t.unit, caster, spell4, target_position)}
  end

  @doc """
  The `{:summon_creature, caster_guid, summon}` of a spell that puts its caster's own station up, in front of them and
  turned to them (`personal`: nobody else has it, and it keeps its own faction and level). None for any other spell. Pure.
  """
  @spec station(map(), map()) :: [{:summon_creature, non_neg_integer(), t()}]
  def station(%{id: spell4_id}, %{type: :player} = caster)
      when is_map_key(@stations, spell4_id) do
    {x, y, z} = caster.position
    heading = yaw(caster)

    [
      {:summon_creature, caster.guid,
       %{
         creature_id: @stations[spell4_id],
         source_spell4_id: spell4_id,
         count: 1,
         position:
           {x - :math.sin(heading) * @station_ahead, y, z - :math.cos(heading) * @station_ahead},
         personal: true,
         yaw: heading + :math.pi(),
         angle: 0.0,
         min_distance: 0.0,
         max_distance: 0.0,
         duration_ms: @station_ms
       }}
    ]
  end

  def station(_spell4, _caster), do: []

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
        end
    }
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
