defmodule BezgelorWorld.Spell.TelegraphRows do
  @moduledoc """
  Which of a cast's Spell4Telegraph rows are hit areas (select targets) and which are only drawn.

  A spell often has several rows: a hit area and decals for the client to draw. The client decides
  which rows to draw from `TelegraphDamage.telegraphDamageFlags` (WildStar64.exe 1.7.8.16042):

    * bit 0x40: the row is never drawn. The cast-time spawner's filter (FUN_140542d90) skips rows
      with 0x40 or 0x100 before reading `displayFlags`; both targeting previews (FUN_1405ca010 for
      `displayFlags` bit 0x1, FUN_1405ca390 for 0x2) skip rows with 0x40; the ground-placement
      preview (FUN_14053a210) skips 0x40 and draws only 0x100 rows. No other code in the client
      tests bit 0x40 of the field.
    * bit 0x100: the ground-placement reticle (drawn while placing, not during the cast).
    * `displayFlags` 0x4 / 0x8: drawn in the two stages of a cast (FUN_140542d90); 0x1 / 0x2: drawn
      in the two targeting previews.

  So a row with 0x40 exists only for the server: it is the hit area. The rule here: **among the rows
  of one execution (after the phase filter), if any has 0x40, those rows are the hit areas and the
  others are decals; otherwise every row is a hit area.** Telekinetic Strike's three rows (64, 1568,
  4640) and Mind Burst's two (64, 9760) hit once; a wave whose hidden segments advance phase by phase
  under one long decal (Ice Field, Trample, Pulse Blast's damage spell) hits with the segment of the
  phase, not with the decal in every phase. Per execution, not per spell: Trample's last phase has
  only its impact circle (a decal-like row without 0x40) and its damage runs in that phase.

  Spells without a 0x40 row sometimes repeat one geometry (two preview rows for the two targeting
  previews, a placement reticle and its decal, duplicated data) or draw one area with several shapes
  (Paralytic Surge's square and cone). `BezgelorWorld.Spell.Caster` takes a unit once per execution
  however many hit areas hold it, so both are one target (docs/research/2026-10-13-telegraph-rows.md).
  """

  import Bitwise

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.CastMethod

  @hidden 0x40
  # ... or the reticle of a spell aimed at the ground, which no cast draws.
  @not_drawn 0x140
  @effect_proxy 0x1A
  @effect_damage 0x08
  @target_telegraph 0x4

  @doc "Is the TelegraphDamage row one the client never draws (telegraphDamageFlags 0x40)?"
  @spec hidden?(map()) :: boolean()
  def hidden?(td), do: band(Map.get(td, :telegraphDamageFlags) || 0, @hidden) != 0

  @doc """
  The telegraphs of one execution that select targets: the hidden ones when there are any; else, in a
  phase of a multiphase cast (`phase` >= 0) whose rows include both rows of that phase and rows of
  every phase (`phaseFlags` 0xFFFFFFFF), the phase's own rows; else all.

  The every-phase row beside per-phase rows is the lane the whole cast is drawn in, the per-phase rows
  the segments that advance along it: Crushing Rush (Spell4 46797, the Soulcore Vindicator of
  Augment Facility X426) has a 15 m lane (TelegraphDamage 4890, all phases, drawn only during the cast
  bar) and one 10 m segment per phase (4886-4889, then the end circle 4891). Counting the lane too
  selected a player inside both twice in the same step, two hits of about 5.4k that read as one
  (GitHub #1999). This is the reading the hidden-row rule gives the same layout with the flag set (Ice
  Field, Trample). Designed (docs/design/designed-values.md, Telegraphs): the client does not say which
  rows retail hit with; 97 multiphase spells have this layout.
  """
  @spec hit_areas([Telegraph.t()], integer()) :: [Telegraph.t()]
  def hit_areas(telegraphs, phase \\ -1) do
    case Enum.filter(telegraphs, &hidden?(&1.telegraph_damage)) do
      [] -> phase_rows(telegraphs, phase)
      hidden -> hidden
    end
  end

  @all_phases 0xFFFFFFFF

  defp phase_rows(telegraphs, phase) when phase >= 0 do
    {every, own} = Enum.split_with(telegraphs, &every_phase?(&1.telegraph_damage))
    if every != [] and own != [], do: own, else: telegraphs
  end

  defp phase_rows(telegraphs, _phase), do: telegraphs

  defp every_phase?(td), do: Map.get(td, :phaseFlags) == @all_phases

  @rectangle 7
  # Pieces on one line lie at most this far (m) beside each other.
  @in_line 0.1

  @doc """
  Marks the pieces of a lane that goes off piece after piece (`segment?` in their rows): of the placed telegraphs of one
  spell, each Rectangle that has another at one of its ends, on the same line and with the same facing, which goes off in
  another phase. "At its end" allows a gap or an overlap of half the shorter piece: of the 404 pieces in the client's tables that
  have one ahead or behind on their line 339 meet it exactly, and most others leave 0.5 to 2.5 m free (Furious Charge
  53506: 5 m pieces, 1 m apart). A hidden row and a drawn one are no pieces of one lane.

  Such a piece counts half a unit's hit radius at its ends (`BezgelorCore.Telegraph.inside?/3`), so that no more units
  near a joint are hit twice than with half the radius everywhere (docs/design/designed-values.md, "Telegraphs: squares
  and rectangles").
  """
  @spec mark_segments([Telegraph.t()]) :: [Telegraph.t()]
  def mark_segments(telegraphs) do
    case Enum.filter(telegraphs, &(Map.get(&1.telegraph_damage, :damageShapeEnum) == @rectangle)) do
      [_, _ | _] = lanes ->
        for t <- telegraphs, do: if(t in lanes and piece?(t, lanes), do: mark(t), else: t)

      _ ->
        telegraphs
    end
  end

  defp mark(t), do: %{t | telegraph_damage: Map.put(t.telegraph_damage, :segment?, true)}

  @cones [4, 8]

  @doc """
  Gives each hidden cone (Cone 4, LongCone 8) among the placed telegraphs of one spell the drawn cones of that spell
  (`BezgelorCore.Telegraph.shown_as/2`): what a player sees of it. Crushing Swing (49913) strikes with three hidden cones of
  50 degrees, one after another, under one drawn cone of 150; the hidden 25 m of a healer's Dual Fire (45123) lie under a row
  that ends in the same place and begins 2 m behind its caster, drawn at its bare size (telegraphDamageFlags 0x200).

  A spell that draws no cone of its own is shown by the placed telegraphs of the spell that cast it, `parents`: Stagger (77971)
  draws the cone its Proxy 77972 strikes with. A hidden cone with no drawn one in either stays as it is.
  """
  @spec drawn_by([Telegraph.t()], [Telegraph.t()]) :: [Telegraph.t()]
  def drawn_by(telegraphs, parents \\ []) do
    hidden? = &(cone?(&1) and hidden?(&1.telegraph_damage))
    shown? = &(cone?(&1) and band(Map.get(&1.telegraph_damage, :telegraphDamageFlags) || 0, @not_drawn) == 0)

    if Enum.any?(telegraphs, hidden?) do
      shown = with [] <- Enum.filter(telegraphs, shown?), do: Enum.filter(parents, shown?)
      for t <- telegraphs, do: if(hidden?.(t), do: Telegraph.shown_as(t, shown), else: t)
    else
      telegraphs
    end
  end

  defp cone?(t), do: Map.get(t.telegraph_damage, :damageShapeEnum) in @cones

  # TelegraphDamage targetTypeFlags of a row that lies on the target.
  @on_target 0x2

  @doc """
  How far ahead each of these spells takes a unit when a creature casts it: for a spell that strikes with cones alone, ahead of
  its caster and from where it stands, the drawn ends of those the client draws (of all, when it draws none) as
  `{metres, metres more for each metre of the unit's hit radius}` (`BezgelorCore.Telegraph.drawn_cone_end/2`). Other
  spells are left out. `cones_reach/2` reads it.
  """
  @spec cone_ends([non_neg_integer()]) :: [[{float(), float()}]]
  def cone_ends(spell4_ids) do
    for id <- spell4_ids, [_ | _] = rows <- [Store.get_spell4_telegraphs(id)], Enum.all?(rows, &ahead?/1) do
      seen = with [] <- Enum.filter(rows, &(band(&1[:telegraphDamageFlags] || 0, @not_drawn) == 0)), do: rows

      for td <- seen do
        bare = Telegraph.drawn_cone_end(td, 0.0)
        {bare, Telegraph.drawn_cone_end(td, 1.0) - bare}
      end
    end
  end

  @doc "How near a creature must be for each of the spells of `cone_ends/1` to take a unit with this hit radius ahead of it, or nil."
  @spec cones_reach([[{float(), float()}]], number()) :: float() | nil
  def cones_reach(ends, hit_radius) do
    for(spell <- ends, do: spell |> Enum.map(fn {to, more} -> to + more * hit_radius end) |> Enum.max())
    |> Enum.min(fn -> nil end)
  end

  # A cone from where its caster stands, the way it faces.
  defp ahead?(td) do
    td[:damageShapeEnum] in @cones and band(td[:targetTypeFlags] || 0, @on_target) == 0 and
      Enum.all?([:xPositionOffset, :zPositionOffset, :rotationDegrees], &((td[&1] || 0) == 0))
  end

  @doc "Is it a piece of a lane that goes off piece after piece (`mark_segments/1`)?"
  @spec segment?(Telegraph.t()) :: boolean()
  def segment?(%Telegraph{telegraph_damage: td}), do: Map.get(td, :segment?, false)

  defp piece?(t, lanes),
    do: Enum.any?(lanes, &(apart_in_time?(t, &1) and (follows?(t, &1) or follows?(&1, t))))

  # Neither goes off in the phase the other begins with.
  defp apart_in_time?(%{telegraph_damage: a}, %{telegraph_damage: b}) do
    {a, b} = {Map.get(a, :phaseFlags) || 0, Map.get(b, :phaseFlags) || 0}
    a != 0 and b != 0 and band(b, first_phase(a)) == 0 and band(a, first_phase(b)) == 0
  end

  # The lowest bit that is set.
  defp first_phase(flags), do: band(flags, -flags)

  # Does `next` begin where `t` ends?
  defp follows?(t, next) do
    {along, across} = Telegraph.in_frame(t, next.position)
    {length, next_length} = {row_length(t), row_length(next)}

    abs(t.yaw - next.yaw) < 0.001 and hidden?(t.telegraph_damage) == hidden?(next.telegraph_damage) and
      abs(across) <= @in_line and abs(along - length) <= min(length, next_length) / 2
  end

  defp row_length(t), do: (Map.get(t.telegraph_damage, :param02) || 0) / 1

  # Spell4 ids: drawn attacks of creatures with a step no shape covers.
  @empty_steps Enum.concat([
                 # Lateral Slice's ten spells
                 [34_150, 35_569, 35_570, 35_571, 41_256, 66_007, 66_008, 66_009, 66_010, 66_171],
                 # Avatus's four swipes
                 [46_747, 46_752, 46_753, 46_754],
                 # Spore Bomb
                 [38_119, 38_431],
                 # Fire Wave
                 [72_947],
                 # Grinder
                 [77_937],
                 # Donuts (Obsidian Spikehorde)
                 [47_489]
               ])

  # Spell4 ids: Ice Storm, Pound to a Pulp, Lacerate, Upload.
  @shape_goes_on [44_449, 66_388, 54_406, 43_469]

  @doc """
  The telegraphs of a cast that belong to its step `phase` (-1: all of them).

  Four attacks have steps with damage none of their rows belongs to, right after a step with one: Ice
  Storm's circle has the first of six hits, Pound to a Pulp's every other one while it is drawn all
  the time, Lacerate's circle runs one step ahead of its damage, and Upload's last ring is drawn
  during its last second but belongs to the step before. In such a step the shape drawn last strikes
  again. Designed (docs/design/designed-values.md, "The shape drawn last strikes on"); without it
  the unit the attack is cast at was hit wherever it stood, and nobody else was.
  """
  @spec of_step([Telegraph.t()], non_neg_integer() | nil, integer()) :: [Telegraph.t()]
  def of_step(telegraphs, spell4_id, phase) do
    case in_step(telegraphs, phase) do
      [] when phase > 0 and spell4_id in @shape_goes_on -> drawn_last(telegraphs, phase - 1)
      rows -> rows
    end
  end

  defp in_step(telegraphs, phase),
    do: Enum.filter(telegraphs, &CastMethod.in_phase?(&1.telegraph_damage, phase))

  # The rows of the nearest step before with any, and of those the ones whose drawing begins last.
  defp drawn_last(telegraphs, phase) do
    rows = Enum.find_value(phase..0//-1, [], &with([] <- in_step(telegraphs, &1), do: nil))
    begins = &(Map.get(&1.telegraph_damage, :telegraphTimeStartMs) || 0)
    last = rows |> Enum.map(begins) |> Enum.max(fn -> 0 end)
    Enum.filter(rows, &(begins.(&1) == last))
  end

  @doc """
  Is this a step of a drawn attack without a shape of its own, which hits nobody by itself?

  A creature's cast without a telegraph hits its primary target wherever it stands
  (`BezgelorWorld.Spell.Caster`). Asked step by step, that also held for a multiphase attack in a step
  none of its rows belongs to: Lateral Slice's ninth step struck the unit it was cast at once more than
  a player beside it, and struck it after it had stepped out as well. For a step (`phase` >= 0) of the
  spells listed here the answer is yes. Designed (docs/design/designed-values.md, "A step of a drawn
  attack without a shape"); other multiphase spells with such a step keep the hit until each is looked
  at, for in some of them the shape of an earlier step goes on (`of_step/3`).
  """
  @spec empty_step?(non_neg_integer() | nil, integer()) :: boolean()
  def empty_step?(spell4_id, phase), do: phase >= 0 and spell4_id in @empty_steps

  @doc """
  The telegraphs of one execution without the lanes its Proxy spells hit themselves.

  Some spells draw several lanes but deal their own damage in one of them: the others belong to
  Proxy spells they cast, each with its own damage and a hidden (0x40) hit row in that lane. Gamma
  Rays (Spell4 29874) draws a centre lane (row 310) and two side lanes (311, 312, x +-1.2) and casts
  Left Line (34775) and Right Line (35886), whose hidden rows 2451 and 2452 lie in the side lanes:
  counting 311 and 312 as Gamma Rays' own hit areas too gave 5 hits where the player expects one
  per beam (production report 14, bez-4bpk).

  The rule: a row of the cast that is not hidden, and has the same shape, width (param00), x offset
  and rotation as a hidden row of a Proxy child that runs in the same phase (`phase`, -1 for all)
  and is cast from the caster (its targetFlags do not aim it at telegraph targets), is that child's
  lane, not a hit area of the cast; as long as the cast keeps a lane of its own (when every row is
  a child's lane, as in Relentless Strikes and hundreds of others whose Proxy repeats the cast's one
  area, nothing changes). The length may differ (Gamma Rays' lanes start 1 unit ahead of the
  Lines'). A blanket "0x20 means decal" rule would be wrong: over a thousand spells have one 0x20
  row that hits.
  """
  @spec without_proxy_lanes([Telegraph.t()], non_neg_integer() | nil, integer()) :: [
          Telegraph.t()
        ]
  def without_proxy_lanes(telegraphs, spell4_id, phase \\ -1)

  def without_proxy_lanes(telegraphs, spell4_id, phase) when is_integer(spell4_id) do
    case proxy_lanes(spell4_id, phase) do
      [] ->
        telegraphs

      lanes ->
        case Enum.reject(telegraphs, &proxy_lane?(&1.telegraph_damage, lanes)) do
          [] -> telegraphs
          kept -> kept
        end
    end
  end

  def without_proxy_lanes(telegraphs, _spell4_id, _phase), do: telegraphs

  defp proxy_lane?(td, lanes), do: not hidden?(td) and lane_key(td) in lanes

  @doc """
  The lanes (`lane_key/1`) the hidden rows of a spell's Proxy children hit, for the children cast
  from the caster in `phase` (-1: any).
  """
  @spec proxy_lanes(non_neg_integer(), integer()) :: [term()]
  def proxy_lanes(spell4_id, phase \\ -1) do
    for %{effectType: @effect_proxy} = effect <- Store.get_spell4_effects(spell4_id),
        band(Map.get(effect, :targetFlags, 0) || 0, @target_telegraph) == 0,
        CastMethod.in_phase?(effect, phase),
        child = BezgelorWorld.Spell.ProxyRow.spell(effect),
        is_integer(child) and child > 0 and child != spell4_id,
        td <- Store.get_spell4_telegraphs(child),
        hidden?(td),
        uniq: true,
        do: lane_key(td)
  end

  @doc """
  Does `without_proxy_lanes/3` change which of the spell's rows hit, in some phase where the spell
  harms its telegraph targets? (Some of its rows, not all, are a Proxy child's lanes, it has no
  hidden row, which would make the hidden rows the hit areas anyway, and a Damage effect aimed at
  telegraph targets runs in that phase.) At client 16042: Gamma Rays' tiers and variants only.
  """
  @spec proxy_lanes?(non_neg_integer()) :: boolean()
  def proxy_lanes?(spell4_id) do
    rows = Store.get_spell4_telegraphs(spell4_id)

    phases =
      case Store.get(:spells, spell4_id) do
        {:ok, spell4} ->
          spell4
          |> CastMethod.schedule(0)
          |> Map.fetch!(:steps)
          |> Enum.map(& &1.phase)
          |> Enum.uniq()

        _ ->
          []
      end

    damage_phases =
      for %{effectType: @effect_damage} = e <- Store.get_spell4_effects(spell4_id),
          band(Map.get(e, :targetFlags, 0) || 0, @target_telegraph) != 0,
          phase <- phases,
          CastMethod.in_phase?(e, phase),
          uniq: true,
          do: phase

    not Enum.any?(rows, &hidden?/1) and
      Enum.any?(damage_phases, fn phase ->
        active = Enum.filter(rows, &CastMethod.in_phase?(&1, phase))
        lanes = proxy_lanes(spell4_id, phase)
        shadowed = Enum.count(active, &proxy_lane?(&1, lanes))
        shadowed > 0 and shadowed < length(active)
      end)
  end

  defp lane_key(td) do
    {Map.get(td, :damageShapeEnum), Map.get(td, :param00), Map.get(td, :xPositionOffset),
     Map.get(td, :rotationDegrees)}
  end

  # Spell4 ids: attacks of creatures that strike after their red has gone: Wildfire (Cap'n Barugh), Directed Rage (Gurk and
  # Murk), Symbiotic Shockwave (Genetic Symbiote), Flame Paths (Scorchwing), Rush Down (the Skywings, and 55539 of Murghderer in
  # the Super Brawl, the same rows and times).
  @late_hits [42_079, 77_170, 56_926, 69_980, 66_371, 55_539]

  @doc """
  When (ms after the cast's start) the drawings of an attack that strikes late vanish; `[]` for every other spell.

  Five attacks have steps with damage after the client has taken their red away: Wildfire's fire runs out along the arms 0.3
  to 1.1 s after the cross has gone. Such a hit takes who stood in the red as it vanished and still stands where it
  strikes, and nobody who walked in later. Each spot goes by the last red that covered it (`gone_red/3`).
  Designed (docs/design/designed-values.md, "A hit after the red has gone").
  """
  @spec red_ends(non_neg_integer() | nil, [Telegraph.t()]) :: [pos_integer()]
  def red_ends(spell4_id, telegraphs) when spell4_id in @late_hits,
    do: for(t <- telegraphs, red?(t), uniq: true, do: red_end(t)) |> Enum.sort()

  def red_ends(_spell4_id, _telegraphs), do: []

  @doc "The drawn telegraphs that vanish at `at` (ms after the cast's start)."
  @spec reds_ending([Telegraph.t()], pos_integer()) :: [Telegraph.t()]
  def reds_ending(telegraphs, at), do: Enum.filter(telegraphs, &(red?(&1) and red_end(&1) == at))

  @doc """
  The last red that covered a spot (`covers?`, asked of a telegraph) when a step strikes at `at` and it has gone by then: the
  drawn telegraphs over it that vanished last. `[]` when one is still drawn there, or none was.
  """
  @spec gone_red([Telegraph.t()], integer(), (Telegraph.t() -> boolean())) :: [Telegraph.t()]
  def gone_red(telegraphs, at, covers?) do
    over = for t <- telegraphs, red?(t), red_start(t) <= at, covers?.(t), do: t
    last = over |> Enum.map(&red_end/1) |> Enum.max(fn -> at end)
    if last >= at, do: [], else: Enum.filter(over, &(red_end(&1) == last))
  end

  # Drawn during the cast (`displayFlags` 0x4 / 0x8, see the module's documentation), for a time the row says.
  defp red?(%{telegraph_damage: td}) do
    band(Map.get(td, :telegraphDamageFlags) || 0, 0x140) == 0 and band(Map.get(td, :displayFlags) || 0, 0xC) != 0 and
      (Map.get(td, :telegraphTimeEndMs) || 0) > 0
  end

  defp red_start(t), do: Map.get(t.telegraph_damage, :telegraphTimeStartMs) || 0
  defp red_end(t), do: Map.get(t.telegraph_damage, :telegraphTimeEndMs) || 0

  @doc """
  What makes two hit areas the same area: shape, its parameters, placement and facing. The caster
  no longer needs it (it takes a unit once per execution whatever the geometry).
  """
  @spec geometry_key(Telegraph.t()) :: term()
  def geometry_key(%Telegraph{telegraph_damage: td, position: position, yaw: yaw}) do
    {Map.get(td, :damageShapeEnum), for(i <- 0..5, do: Map.get(td, :"param0#{i}")), position, yaw}
  end

  # Spells whose drawn rows overlap and still hit a unit once, however many of them hold it
  # (spell4 id => basis). Retail evidence only, one spell at a time; the general rule stays.
  @once_per_unit %{
    # Evil Eye (Fragment Zero's prototypes): two cones (8 m 15 degrees, 6 m 90 degrees) and a 5 x 5
    # square, all drawn, all phases, no 0x40 row. A retail video shows one hit per tick
    # (10 (39)); counted per row it hit three times per tick.
    56490 => "retail videos: one hit per tick (https://youtu.be/wUekYjjGdyI?t=257, https://youtu.be/LjaOFIiBE80?t=308)"
  }

  @doc """
  Does the spell hit a unit once per execution even when the unit stands in several of its hit
  areas? Only for the spells listed in `@once_per_unit`, each with retail evidence.
  """
  @spec once_per_unit?(non_neg_integer() | nil) :: boolean()
  def once_per_unit?(spell4_id), do: Map.has_key?(@once_per_unit, spell4_id)

  @doc "Has the execution no hidden row (the case the identical-geometry stop-gap was for)?"
  @spec merge_identical?([Telegraph.t()]) :: boolean()
  def merge_identical?(hit_areas), do: not Enum.any?(hit_areas, &hidden?(&1.telegraph_damage))

  @doc """
  How the rule treats the TelegraphDamage rows of one execution (for the generalisation measure):
  `:single` (one row), `:flag_rule` (a hidden row decides), `:distinct` (no hidden row, every row a
  different area) or `:identical_geometry` (no hidden row, some rows repeat one area: the stop-gap).
  Geometry here is the row's own (shape, parameters, offsets, rotation, placement).
  """
  @spec classify([map()]) :: :single | :flag_rule | :distinct | :identical_geometry
  def classify([_]), do: :single
  def classify([]), do: :single

  def classify(rows) do
    cond do
      Enum.any?(rows, &hidden?/1) -> :flag_rule
      rows |> Enum.uniq_by(&row_geometry/1) |> length() == length(rows) -> :distinct
      true -> :identical_geometry
    end
  end

  defp row_geometry(td) do
    Map.take(td, [
      :damageShapeEnum,
      :param00,
      :param01,
      :param02,
      :param03,
      :param04,
      :param05,
      :xPositionOffset,
      :yPositionOffset,
      :zPositionOffset,
      :rotationDegrees,
      :targetTypeFlags
    ])
  end
end
