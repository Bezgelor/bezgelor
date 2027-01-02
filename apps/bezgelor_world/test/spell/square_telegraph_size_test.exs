defmodule BezgelorWorld.Spell.SquareTelegraphSizeTest do
  @moduledoc """
  The client's own square and rectangle rows against the ranges of the abilities that use them: a Square's sizes and a
  Rectangle's width are whole sizes (GitHub #2288, #170; docs/design/designed-values.md, "Telegraphs: squares and
  rectangles").
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, TelegraphRows, Unit}
  alias BezgelorWorld.Zone.{Creatures, Mounts}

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

  # Whose lane it is decides how much of a unit's hit radius counts at its edge: Charged Shot, 3.5 m wide and 35 m long,
  # and the same lane cast by each kind of unit the zone builds.
  for {who, unit, reach} <- [
        {"a player", %{type: :player}, 1.0},
        {"a player's class pet", %{type: :creature, owner_guid: 7}, 1.0},
        {"a creature", %{type: :creature, owner_guid: nil}, 0.5},
        {"a creature without the field", %{type: :creature}, 0.5}
      ] do
    test "#{who}'s lane takes a unit of 1 m up to #{reach} m from its edge" do
      {:ok, spell4} = Store.get(:spells, 49_011)
      here = %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
      telegraphs = Caster.telegraphs(spell4, Map.merge(here, unquote(Macro.escape(unit))))
      hit? = fn position -> Enum.any?(telegraphs, &Telegraph.inside?(&1, position, 1.0)) end

      for side <- [1, -1] do
        assert hit?.({side * (1.65 + unquote(reach)), 0.0, -10.0})
        refute hit?.({side * (1.85 + unquote(reach)), 0.0, -10.0})
      end

      assert hit?.({0.0, 0.0, -(34.9 + unquote(reach))})
      refute hit?.({0.0, 0.0, -(35.1 + unquote(reach))})
    end
  end

  test "whose lane it is, for the units as the zone builds them" do
    {:ok, spell4} = Store.get(:spells, 49_011)
    whole? = fn unit -> spell4 |> Caster.telegraphs(unit) |> Enum.map(& &1.whole_lane_edge) |> Enum.uniq() end

    built = fn spawn_def ->
      spawn_def = Map.merge(%{creature_id: 67_602, position: [10.0, 0.0, 10.0]}, spawn_def)
      {{:ok, guid}, creatures} = Creatures.spawn_dynamic(Creatures.new(51), spawn_def)
      Unit.from_creature(creatures.creatures[guid])
    end

    assert whole?.(built.(%{})) == [false]
    assert whole?.(built.(%{summon: 7})) == [false], "a helper that a player's spell called"
    assert whole?.(built.(%{pet: %{owner: 7}})) == [true], "a class pet"

    pilot = %{type: :player, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
    tank = %{health: 900, max_health: 1_000, level: 20, creature_id: 38_378}
    assert whole?.(Mounts.as_fighter(pilot, tank)) == [true], "a player in a vehicle that fights"
  end

  # And how wide its cones are: Electrostatic Pulse (39074), five cones of 40 degrees from 17 to 26 m and five from 28 to
  # 40 m between them. A creature's take nobody beside what the client draws; a player's and their pet's are NexusForever's.
  for {who, unit, beside?} <- [
        {"a player", %{type: :player}, true},
        {"a player's class pet", %{type: :creature, owner_guid: 7}, true},
        {"a creature", %{type: :creature, owner_guid: nil}, false},
        {"a creature without the field", %{type: :creature}, false}
      ] do
    test "#{who}'s cones that start far out #{if beside?, do: "take", else: "do not take"} a unit 24.7 degrees off their middle" do
      {:ok, spell4} = Store.get(:spells, 39_074)
      here = %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.955}
      cones = for %{telegraph_damage: %{damageShapeEnum: 4}} = t <- Caster.telegraphs(spell4, Map.merge(here, unquote(Macro.escape(unit)))), do: t
      assert length(cones) == 10

      for t <- cones, side <- [1, -1] do
        distance = (t.telegraph_damage.param00 + t.telegraph_damage.param01) / 2
        at = fn degrees -> Telegraph.point_for_telegraph(t.position, t.yaw + :math.pi() / 2 + side * degrees * :math.pi() / 180, distance) end
        assert Telegraph.inside?(t, at.(0.0), 1.0)
        assert Telegraph.inside?(t, at.(19.9), 1.0)
        assert Telegraph.inside?(t, at.(24.7), 1.0) == unquote(beside?), "row #{t.telegraph_damage.id}, #{distance} m out"
      end
    end
  end

  test "a creature's telegraphs keep the edge test of a cone: `whole_lane_edge` tells whose it is" do
    unit = %{type: :creature, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}, hit_radius: 1.0}
    {:ok, spell4} = Store.get(:spells, 53_506)
    assert [_ | _] = placed = Caster.telegraphs(spell4, unit)
    assert Enum.all?(placed, &(&1.caster_is_player and not &1.whole_lane_edge))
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
