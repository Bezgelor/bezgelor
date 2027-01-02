defmodule BezgelorWorld.Spell.TelegraphRowsTest do
  @moduledoc """
  The telegraph-row rule (`BezgelorWorld.Spell.TelegraphRows`): which Spell4Telegraph rows of an
  execution are hit areas. Pure tests on synthetic rows, and the generalisation measure over every
  spell in the client tables: how many multi-row executions the flag rule decides, how many have
  rows of different geometry only (each a hit area, nothing to decide) and how many still need the
  identical-geometry stop-gap.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, CastMethod, TelegraphRows}

  defp row(id, flags, opts \\ []) do
    Map.merge(
      %{
        id: id,
        damageShapeEnum: 0,
        param00: 5.0,
        param01: 0.0,
        param02: 0.0,
        param03: 0.0,
        param04: 0.0,
        param05: 0.0,
        xPositionOffset: 0.0,
        yPositionOffset: 0.0,
        zPositionOffset: 0.0,
        rotationDegrees: 0.0,
        telegraphDamageFlags: flags,
        displayFlags: 0,
        targetTypeFlags: 1,
        phaseFlags: 0xFFFF_FFFF
      },
      Map.new(opts)
    )
  end

  defp placed(rows), do: Enum.map(rows, &Telegraph.new(&1, {0.0, 0.0, 0.0}, 0.0))
  defp ids(telegraphs), do: Enum.map(telegraphs, & &1.telegraph_damage.id)

  describe "hit_areas/1" do
    test "one row is the hit area, hidden or not" do
      assert [1] = [row(1, 64)] |> placed() |> TelegraphRows.hit_areas() |> ids()

      assert [1] =
               [row(1, 544, displayFlags: 14)] |> placed() |> TelegraphRows.hit_areas() |> ids()
    end

    test "Telekinetic Strike's rows: the hidden row (64) is the hit area, the decals (1568, 4640) are not" do
      rows = [row(133, 4640, displayFlags: 14), row(125, 1568, displayFlags: 15), row(2169, 64)]
      assert [2169] = rows |> placed() |> TelegraphRows.hit_areas() |> ids()
      refute rows |> placed() |> TelegraphRows.hit_areas() |> TelegraphRows.merge_identical?()
    end

    test "rows of different geometry: the hidden ones are hit areas, a larger decal is not" do
      # Ice Field: hidden 4-long segments under one 16-long decal.
      rows = [
        row(10, 0x5040, damageShapeEnum: 2, param02: 4.0, zPositionOffset: 2.0),
        row(11, 0x5040, damageShapeEnum: 2, param02: 4.0, zPositionOffset: 6.0),
        row(14, 0x4020, damageShapeEnum: 2, param02: 16.0, zPositionOffset: 8.0, displayFlags: 14)
      ]

      assert [10, 11] = rows |> placed() |> TelegraphRows.hit_areas() |> ids()
    end

    test "no hidden row: every row is a hit area, and identical geometry is merged" do
      # Gamma Rays: three lanes. Precision Strike: two identical rows.
      lanes = [
        row(310, 512),
        row(311, 544, xPositionOffset: 1.2),
        row(312, 544, xPositionOffset: -1.2)
      ]

      assert [310, 311, 312] = lanes |> placed() |> TelegraphRows.hit_areas() |> ids()
      assert lanes |> placed() |> TelegraphRows.merge_identical?()
    end

    test "display flags (the previews for caster and others) do not decide anything" do
      # Hyper Wave: a hidden row and two preview decals (displayFlags 1 and 2).
      rows = [
        row(2813, 34_336, displayFlags: 1),
        row(2814, 64),
        row(4011, 66_080, displayFlags: 2)
      ]

      assert [2814] = rows |> placed() |> TelegraphRows.hit_areas() |> ids()
      # Without the hidden row both previews are hit areas of one geometry (merged as one target).
      previews = [row(153, 34_336, displayFlags: 1), row(1333, 66_080, displayFlags: 2)]
      assert [153, 1333] = previews |> placed() |> TelegraphRows.hit_areas() |> ids()
      assert TelegraphRows.classify(previews) == :identical_geometry
    end
  end

  describe "hit_areas/2: a lane of every phase beside the phase's own rows (#1999)" do
    test "in a phase, the phase's rows hit and the every-phase lane is drawn only" do
      lane = row(4890, 3_428_384, damageShapeEnum: 7)
      segment = row(4886, 17_567_744, damageShapeEnum: 2, phaseFlags: 1)
      assert [4886] = [segment, lane] |> placed() |> TelegraphRows.hit_areas(0) |> ids()
      # Outside a multiphase execution, or with only one kind of row, nothing changes.
      assert [4886, 4890] = [segment, lane] |> placed() |> TelegraphRows.hit_areas() |> ids()
      assert [4890] = [lane] |> placed() |> TelegraphRows.hit_areas(0) |> ids()
      # A hidden row still decides first.
      hidden = row(1, 64, phaseFlags: 0xFFFF_FFFF)
      assert [1] = [segment, lane, hidden] |> placed() |> TelegraphRows.hit_areas(0) |> ids()
    end

    test "Crushing Rush (46797) hits with one segment per phase, not with its lane too" do
      rows = Store.get_spell4_telegraphs(46_797)
      {:ok, spell4} = Store.get(:spells, 46_797)

      per_phase =
        for step <- executions(spell4) do
          active = rows |> Enum.filter(&CastMethod.in_phase?(&1, step.phase)) |> placed()
          active |> TelegraphRows.hit_areas(step.phase) |> ids() |> Enum.sort()
        end

      assert per_phase == [[4886], [4887], [4888], [4889], [4891]]
    end
  end

  describe "classify/1" do
    test "single, flag rule, distinct, identical geometry" do
      assert TelegraphRows.classify([row(1, 64)]) == :single
      assert TelegraphRows.classify([row(1, 64), row(2, 1568)]) == :flag_rule
      assert TelegraphRows.classify([row(1, 32), row(2, 32, param00: 7.0)]) == :distinct
      assert TelegraphRows.classify([row(1, 32), row(2, 4096)]) == :identical_geometry
    end
  end

  # The phases a cast executes (a channel's pulses are one: they use the same rows).
  defp executions(spell4),
    do: spell4 |> CastMethod.schedule(0) |> Map.fetch!(:steps) |> Enum.uniq_by(& &1.phase)

  defp geometry(td) do
    Map.take(
      td,
      [:damageShapeEnum, :param00, :param01, :param02, :param03, :param04, :param05] ++
        [:xPositionOffset, :yPositionOffset, :zPositionOffset, :rotationDegrees, :targetTypeFlags]
    )
  end

  # Every execution (each phase of a multiphase spell, the one execution of the others) of every
  # Spell4 with Spell4Telegraph rows, classified by the rule. Recorded in the semantic registry
  # (spell_effects.json, targetFlags 4) and docs/research/2026-10-13-telegraph-rows.md.
  test "generalisation: how many multi-row executions the flag rule decides" do
    counts =
      for spell4 <- Store.list(:spells),
          rows = Store.get_spell4_telegraphs(spell4.id),
          length(rows) > 1,
          step <- executions(spell4),
          active = Enum.filter(rows, &CastMethod.in_phase?(&1, step.phase)),
          reduce: %{} do
        acc -> Map.update(acc, TelegraphRows.classify(active), 1, &(&1 + 1))
      end

    multi = counts |> Map.delete(:single) |> Map.values() |> Enum.sum()
    decided = Map.get(counts, :flag_rule, 0) + Map.get(counts, :distinct, 0)

    IO.puts(
      "\ntelegraph rows: #{multi} multi-row executions; flag rule #{counts[:flag_rule]}, " <>
        "distinct geometry #{counts[:distinct]}, identical geometry (stop-gap) #{counts[:identical_geometry]}"
    )

    # docs/research/2026-10-13-telegraph-rows.md: 7,753 executions, 3,417 decided by the flag,
    # 3,516 of different geometry only, 820 with the stop-gap (89% without a special case).
    assert counts[:flag_rule] == 3_417
    assert counts[:distinct] == 3_516
    assert counts[:identical_geometry] == 820
    assert decided / multi > 0.85
  end

  test "an execution with hidden rows never repeats a geometry among them (no stop-gap needed there)" do
    repeats =
      for spell4 <- Store.list(:spells),
          spell4.id != 0,
          rows = Store.get_spell4_telegraphs(spell4.id),
          Enum.any?(rows, &TelegraphRows.hidden?/1),
          step <- executions(spell4),
          hidden =
            rows
            |> Enum.filter(&CastMethod.in_phase?(&1, step.phase))
            |> Enum.filter(&TelegraphRows.hidden?/1),
          hidden |> Enum.uniq_by(&geometry/1) |> length() < length(hidden),
          do: spell4.id

    assert repeats == []
  end

  describe "mark_segments/1" do
    # Two pieces of a lane, 5 m long, the second at the end of the first and one phase later.
    defp pieces(second \\ []) do
      piece = [damageShapeEnum: 7, param00: 3.0, param02: 5.0]

      [
        row(1, 0x40, piece ++ [phaseFlags: 0x1]),
        row(2, 0x40, Keyword.merge(piece ++ [phaseFlags: 0x2, zPositionOffset: 5.0], second))
      ]
    end

    defp marked(rows, yaw \\ 0.0) do
      placed = Enum.map(rows, &Telegraph.new(&1, {7.0, 0.0, -3.0}, yaw))
      for t <- TelegraphRows.mark_segments(placed), TelegraphRows.segment?(t), do: t.telegraph_damage.id
    end

    test "pieces end to end that go off one after another are segments, whichever way they face" do
      for yaw <- [0.0, 0.7, 3.0, -2.0], do: assert(marked(pieces(), yaw) == [1, 2])
      assert marked(pieces(zPositionOffset: 7.4)) == [1, 2]
      assert marked(pieces(zPositionOffset: 2.6)) == [1, 2]
    end

    test "other lanes are not" do
      for {why, second} <- [
            {"the same phase", [phaseFlags: 0x1]},
            {"every phase", [phaseFlags: 0xFFFF_FFFF]},
            {"further off than half a piece", [zPositionOffset: 7.6]},
            {"over one another", [zPositionOffset: 2.4]},
            {"beside each other", [xPositionOffset: 0.2]},
            {"another facing", [rotationDegrees: 10.0]},
            {"drawn, not hidden", [telegraphDamageFlags: 0x20]},
            {"a square", [damageShapeEnum: 2]}
          ],
          do: assert(marked(pieces(second)) == [], why)

      assert marked(Enum.take(pieces(), 1)) == []
    end

    # The same count as `follows` in tools/ground_truth/creature_damage.py finds.
    test "over the client's tables: 141 multiphase spells with 474 segments" do
      unit = %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}

      caught =
        for spell4 <- Store.list(:spells),
            spell4.id != 0,
            n = Enum.count(Caster.telegraphs(spell4, unit), &TelegraphRows.segment?/1),
            n > 0,
            into: %{},
            do: {spell4.id, n}

      assert {map_size(caught), caught |> Map.values() |> Enum.sum()} == {141, 474}
      # Bum Rush, Projected Spirit's heal, Annihilation; Stinger Charge, Furious Charge; Selene's Whirlwind.
      for id <- [58_512, 36_696, 41_625, 54_655, 53_506, 42_478], do: assert(is_map_key(caught, id), "#{id}")
      # Gamma Rays, Charged Shot, Electrocute's lanes go off as one.
      for id <- [29_874, 34_775, 49_011], do: refute(is_map_key(caught, id), "#{id}")
    end
  end

  describe "drawn_by/1" do
    defp shown(telegraphs), do: for(t <- telegraphs, do: {t.telegraph_damage.id, for({td, _place, _turn} <- t.drawn_by, do: td.id)})

    test "a hidden cone gets the drawn cones of its spell, and no other row does" do
      cone = [damageShapeEnum: 4, param00: 0.0, param01: 8.0, param02: 60.0]
      far = cone ++ [zPositionOffset: 5.0]
      rows = [row(1, 0x40, cone), row(2, 0x200, cone), row(3, 0, far), row(4, 0, damageShapeEnum: 0, param00: 8.0), row(5, 0x40, damageShapeEnum: 0, param00: 8.0)]
      # (the reticle of a spell aimed at the ground is no part of the cast's drawing)
      placed = placed(rows ++ [row(6, 0x100, cone)])
      assert placed |> TelegraphRows.drawn_by() |> shown() == [{1, [2, 3]}, {2, []}, {3, []}, {4, []}, {5, []}, {6, []}]

      # What the spell that cast it draws counts where it draws no cone itself.
      parents = placed([row(7, 0x200, cone), row(8, 0x40, cone), row(9, 0, damageShapeEnum: 0, param00: 8.0)])
      assert [{1, [2, 3]} | _] = placed |> TelegraphRows.drawn_by(parents) |> shown()
      assert [row(1, 0x40, cone)] |> placed() |> TelegraphRows.drawn_by(parents) |> shown() == [{1, [7]}]
      # none drawn: as it was
      assert [row(1, 0x40, cone)] |> placed() |> TelegraphRows.drawn_by() |> shown() == [{1, []}]
    end

    test "Crushing Swing (49913): a creature's three hidden cones have the one drawn over them, a player's cones nothing" do
      {:ok, spell4} = Store.get(:spells, 49_913)
      unit = %{type: :creature, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
      drawn = fn unit -> spell4 |> Caster.telegraphs(unit) |> shown() end
      assert Enum.sort(drawn.(unit)) == [{5840, []}, {5841, [5840]}, {5842, [5840]}, {5843, [5840]}]
      assert Enum.all?(drawn.(%{unit | type: :player}), &match?({_, []}, &1))
    end

    test "a healer's Dual Fire (45123) ends where it is drawn, 25 m out" do
      {:ok, spell4} = Store.get(:spells, 45_123)
      unit = %{type: :creature, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
      telegraphs = Caster.telegraphs(spell4, unit)
      assert Enum.sort(shown(telegraphs)) == [{4285, []}, {4286, [4285]}]
      hit? = fn ahead -> telegraphs |> TelegraphRows.hit_areas() |> Enum.any?(&Telegraph.inside?(&1, {0.0, 0.0, -ahead}, 1.0)) end
      assert Enum.map([1.0, 24.9, 25.1, 25.9], hit?) == [true, true, false, false]
    end

    test "Stagger's strike (77972) has the cone that the spell which cast it (77971) draws" do
      unit = %{
        guid: 0x4000_0100,
        type: :creature,
        entity_type: 0,
        position: {0.0, 0.0, 0.0},
        rotation: {0.0, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 1264,
        level: 50,
        health: 1_000,
        max_health: 1_000,
        shield: 0,
        max_shield: 0,
        properties: %{},
        alive?: true,
        abilities: [],
        action_set: [],
        vitals: %{},
        auras: [],
        class: nil
      }

      for {request, drawn} <- [{%{parent_spell4_id: 77_971}, [2188]}, {%{}, []}] do
        request = Map.merge(%{spell4_id: 77_972, target_id: unit.guid, target_position: {0.0, 0.0, -5.0}, user_initiated: false}, request)
        {caster, _actions} = Caster.cast(Caster.new(), request, unit, 0)
        assert [%{telegraphs: telegraphs}] = Map.values(caster.pending)
        assert shown(telegraphs) == [{2189, drawn}]
        hit? = fn ahead -> Enum.any?(telegraphs, &Telegraph.inside?(&1, {0.0, 0.0, -ahead}, 1.0)) end
        assert Enum.map([7.9, 8.4], hit?) == [true, drawn == []]
      end
    end
  end

  describe "once_per_unit?/1" do
    test "Evil Eye hits a unit once however many of its three drawn rows hold it" do
      assert TelegraphRows.once_per_unit?(56_490)
    end

    test "other spells keep one hit per hit area (Gamma Rays' lanes), and no spell is fine" do
      refute TelegraphRows.once_per_unit?(29_874)
      refute TelegraphRows.once_per_unit?(nil)
    end
  end
end
