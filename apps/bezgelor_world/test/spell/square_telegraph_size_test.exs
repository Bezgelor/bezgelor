defmodule BezgelorWorld.Spell.SquareTelegraphSizeTest do
  @moduledoc """
  The client's own square and rectangle rows against the ranges of the abilities that use them: a Square's sizes and a
  Rectangle's width are whole sizes (GitHub #2288, #170; docs/design/designed-values.md, "Telegraphs: squares and
  rectangles").
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, TelegraphRows}

  # {ability, Spell4 id of tier 1, how far ahead of the caster its squares end}
  @squares [
    {"Mending Probes", 41_333, 15.0},
    {"Empowering Probes", 41_533, 25.0},
    {"Flash", 41_926, 17.5},
    {"Crisis Wave", 41_382, 17.6},
    {"Collider", 34_750, 16.0}
  ]

  defp placed(spell4_id) do
    rows = Store.get_spell4_telegraphs(spell4_id)
    assert rows != [], "no telegraph rows for #{spell4_id}"
    for td <- rows, do: Telegraph.new(td, {0.0, 0.0, 0.0}, 0.0)
  end

  defp hit?(telegraphs, position), do: Enum.any?(telegraphs, &Telegraph.inside?(&1, position, 0.0))

  for {name, spell4_id, ends} <- @squares do
    test "#{name} reaches #{ends} m ahead and no farther" do
      telegraphs = placed(unquote(spell4_id))
      assert Enum.all?(telegraphs, &(&1.telegraph_damage.damageShapeEnum == 2))
      assert hit?(telegraphs, {0.0, 0.0, -(unquote(ends) - 0.2)}), "it does not reach #{unquote(ends) - 0.2} m"
      refute hit?(telegraphs, {0.0, 0.0, -(unquote(ends) + 0.2)}), "it still hits at #{unquote(ends) + 0.2} m"
      {:ok, %{max_range: range}} = Store.get(:spells, unquote(spell4_id))
      assert unquote(ends) <= range + 0.2, "it reaches #{unquote(ends)} m, past its range of #{range} m"
    end
  end

  test "Soothe's lane is 4.5 m wide and ends 30 m ahead" do
    telegraphs = placed(36_941)
    assert hit?(telegraphs, {2.2, 0.0, -15.0})
    refute hit?(telegraphs, {2.3, 0.0, -15.0})
    refute hit?(telegraphs, {-2.3, 0.0, -15.0})
    assert hit?(telegraphs, {0.0, 0.0, -29.9})
    refute hit?(telegraphs, {0.0, 0.0, -30.1})
  end

  # Gamma Rays: a lane 0.9 m wide ahead and one 1.2 m to either side, so a side lane begins 0.75 m from the foe the Medic
  # faces. Tooltip: "Deal ... damage with 3 beams ... foes can be hit by each beam"; in retail logs a lone foe takes
  # three hits in 92 % of the casts, one with a hit radius of 1.4 m included.
  @gamma_rays [{29_874, 34_775, 35_886}, {52_427, 52_437, 52_446}]

  for {radius, beams} <- [{0.5, 1}, {1.0, 3}, {1.4, 3}], {center, left, right} <- @gamma_rays do
    test "a foe with a hit radius of #{radius} m straight ahead takes #{beams} of Gamma Rays' beams (#{center})" do
      # (the center lane's spell also draws the side lanes, which their own spells hit)
      [middle] = for t <- placed(unquote(center)), t.telegraph_damage.xPositionOffset == 0, do: t
      lanes = [[middle], placed(unquote(left)), placed(unquote(right))]

      for distance <- [2.0, 5.0, 10.0, 15.0] do
        hits = Enum.count(lanes, fn lane -> Enum.any?(lane, &Telegraph.inside?(&1, {0.0, 0.0, -distance}, unquote(radius))) end)
        assert hits == unquote(beams), "#{hits} hits at #{distance} m"
      end
    end
  end

  test "Charged Shot takes a foe whose body touches its lane, 3.5 m wide and 35 m long" do
    telegraphs = placed(49_011)
    hit? = fn position, radius -> Enum.any?(telegraphs, &Telegraph.inside?(&1, position, radius)) end

    for radius <- [1.0, 2.0], side <- [1, -1] do
      assert hit?.({side * (1.65 + radius), 0.0, -10.0}, radius)
      refute hit?.({side * (1.85 + radius), 0.0, -10.0}, radius)
      assert hit?.({0.0, 0.0, -(34.9 + radius)}, radius)
      refute hit?.({0.0, 0.0, -(35.1 + radius)}, radius)
    end
  end

  # Lanes that go off piece after piece. Stinger Charge hit its target once in all 287 retail casts read; Furious Charge has
  # pieces of 5 m with 1 m between them.
  for {name, spell4_id, one, two} <- [
        {"Furious Charge", 53_506, [4.0, 5.4, 5.6, 11.4, 11.6, 15.0], []},
        {"Bum Rush", 58_512, [3.0, 4.4, 5.6, 9.4, 10.6, 14.4, 15.6], [5.0, 10.0, 15.0]}
      ] do
    test "#{name}'s pieces take a player near a joint once, at the joint itself twice where they touch" do
      {:ok, spell4} = Store.get(:spells, unquote(spell4_id))
      unit = %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
      pieces = for t <- Caster.telegraphs(spell4, unit), TelegraphRows.segment?(t), do: t
      hits = fn ahead, side -> Enum.count(pieces, &Telegraph.inside?(&1, {side, 0.0, -ahead}, 1.0)) end

      for d <- unquote(one), do: assert(hits.(d, 0.0) == 1, "#{hits.(d, 0.0)} pieces at #{d} m")
      # A known limit, as before (docs/design/designed-values.md).
      for d <- unquote(two), do: assert(hits.(d, 0.0) == 2, "#{hits.(d, 0.0)} pieces at #{d} m")
      # The sides take the whole radius.
      half = hd(pieces).telegraph_damage.param00 / 2
      assert hits.(3.0, half + 0.9) == 1
      assert hits.(3.0, half + 1.1) == 0
    end
  end
end
