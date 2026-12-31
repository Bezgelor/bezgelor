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
        child = Map.get(effect, :dataBits00, 0),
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
