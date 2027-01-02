defmodule BezgelorWorld.Spell.ProxyRowTest do
  @moduledoc """
  A Proxy row (effect 26) casts the spell in `dataBits00`. 181 rows of the client's tables (151 spells)
  hold it in `dataBits01` with `dataBits00` 0 and no `tickTime`: Mount Circle Burst 77691 (knockdown
  77692 and heal 77992), Esper Mental Boon's AoE proxies (36562, 36618 to 36621, 55930 to 55969), the
  tier 7 of Spellslinger Voidspring (53498; its other tiers name the spell in `dataBits00`), the tier 9
  of Medic Annihilation (60071) and others (tiers as in the table; the game shows one less). A periodic Proxy row (`tickTime`) keeps `dataBits00` 0: it
  casts `dataBits01` on each tick, by `Spell.AuraEffects`.

  The wire tests cast the proxy spells as the server does (not user-initiated), in a world of an
  Esper or a Spellslinger or a Medic with two allies and two foes round it, and read what they cast:
  the spell, and at whom.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, ProxyRow}
  alias BezgelorWorld.Test.SpellPacketDecode

  @burst 77_691
  @voidspring_tier_7 53_498
  @voidspring_tier_6 53_497
  @mental_boon_aoe 36_562
  @mental_boon_heal 33_258
  @annihilation_tier_9 60_071
  @annihilation_tier_8 60_070

  defp proxy_rows(spell4_id), do: for(%{effectType: 26} = row <- Store.get_spell4_effects(spell4_id), do: row)

  test "a row with dataBits00 casts it, as before" do
    for row <- proxy_rows(@voidspring_tier_6), do: assert(ProxyRow.spell(row) == row.dataBits00)
  end

  test "a row with dataBits00 0, dataBits01 set and no tickTime casts dataBits01" do
    assert Enum.map(proxy_rows(@burst), &ProxyRow.spell/1) == [77_692, 77_992]
    assert Enum.map(proxy_rows(@mental_boon_aoe), &ProxyRow.spell/1) == [@mental_boon_heal]

    assert Enum.map(proxy_rows(@annihilation_tier_9), &ProxyRow.spell/1) == [77_045]
  end

  test "a periodic row with dataBits00 0 casts nothing now: its dataBits01 is cast on each tick" do
    periodic = for row <- proxy_rows(33_257), Map.get(row, :tickTime, 0) > 0, do: row

    assert length(periodic) == 5
    for row <- periodic, do: assert(ProxyRow.spell(row) == 0)
  end

  # -- the wire: what a cast makes -----------------------------------------------------------

  @origin {100.0, 0.0, 100.0}

  defp player(guid, position, class) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      class: class,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 50_000,
      max_health: 100_000,
      alive?: true,
      properties: %{}
    }
  end

  defp foe(guid, position) do
    %{
      guid: guid,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 50,
      health: 100_000,
      max_health: 100_000,
      alive?: true,
      properties: %{}
    }
  end

  @ally_a 0x2000_0002
  @ally_b 0x2000_0003
  @foe_a 0x4000_0001
  @foe_b 0x4000_0002

  # Two allies 4 m and 6 m from the caster, two foes 4 m and 6 m ahead of it.
  defp others do
    {x, y, z} = @origin

    [
      player(@ally_a, {x - 4.0, y, z}, 1),
      player(@ally_b, {x, y, z - 6.0}, 1),
      foe(@foe_a, {x + 4.0, y, z}),
      foe(@foe_b, {x + 6.0, y, z})
    ]
  end

  # The caster casts `spell4_id` as a proxy would (not user-initiated) and the zone runs it for
  # `steps` executions 300 ms apart. Returns what the cast casts in turn: `[{spell4_id, target}]`.
  # `request`: what else the cast's request says (a point on the ground).
  defp cast_by(unit, spell4_id, steps \\ 4, extra \\ [], request \\ %{}) do
    units = [unit | others()] ++ extra

    world = %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      random: fn _, max -> max end,
      effect_id: fn -> 1 end
    }

    request = Map.merge(%{spell4_id: spell4_id, user_initiated: false}, request)
    {caster, actions} = Caster.cast(Caster.new(), request, unit, 0)
    id = hd(for {:schedule, _, id} <- actions, do: id)

    {_caster, seen} =
      Enum.reduce(1..steps, {caster, actions}, fn step, {caster, seen} ->
        {caster, actions} = Caster.execute(caster, id, unit, step * 300, world)
        {caster, seen ++ actions}
      end)

    delayed = for {:delayed_cast, _, %{spell4_id: s} = r} <- seen, do: {s, Map.get(r, :target_id)}

    started =
      for {_, :server_spell_start, bin} <- seen,
          start = SpellPacketDecode.start(bin),
          start.spell4_id != spell4_id,
          do: {start.spell4_id, start.primary_target_id}

    Enum.sort(delayed ++ started)
  end

  defp burster(faction) do
    %{foe(0x4000_0010, @origin) | faction: faction}
  end

  test "a creature's cast leaves such a row alone (Mount Circle Burst 77691, Boulderback's Violent Roar 53274)" do
    assert cast_by(burster(219), @burst) == []

    assert [45_846] == for(row <- proxy_rows(53_274), ProxyRow.second_column?(row), do: ProxyRow.spell(row))
    refute Enum.any?(cast_by(burster(166), 53_274), &match?({45_846, _target}, &1))
  end

  test "nor does a creature's cast at a point on the ground cast it (Jack Shade's Terrorize 75323)" do
    # (Aimed at no unit, a row for the primary target casts its spell at the point: `ground_proxies/5`.)
    assert [75_330] == for(row <- proxy_rows(75_323), ProxyRow.second_column?(row), do: ProxyRow.spell(row))
    at_point = %{ground_position: {130.0, 0.0, 100.0}}
    second? = &match?({75_330, _target}, &1)

    refute Enum.any?(cast_by(burster(219), 75_323, 4, [], at_point), second?)
    # The same cast of a player has it, so the point is what sets it off.
    assert Enum.any?(cast_by(player(0x2000_0001, @origin, 1), 75_323, 4, [], at_point), second?)
  end

  test "Esper Mental Boon's AoE proxy 36562 casts one heal 33258 at the Esper and at each hurt ally near" do
    esper = player(0x2000_0001, @origin, 3)

    # (Its area is the circle of its AoE target constraints round the Esper, `Spell.MentalBoon`: 15 m, 4 units.)
    # Each is healed once, whichever way the row is read; no foe is.
    assert cast_by(esper, @mental_boon_aoe) ==
             for(guid <- [0x2000_0001, @ally_a, @ally_b], do: {@mental_boon_heal, guid})
  end

  test "Spellslinger Voidspring tier 7 is left as it was: its rows name the spells, and cast none of them" do
    rows = for row <- proxy_rows(@voidspring_tier_7), ProxyRow.second_column?(row), do: row
    assert Enum.sort(Enum.map(rows, & &1.dataBits01)) == [53_489, 70_849]
    assert Enum.map(rows, &ProxyRow.spell/1) == [0, 0]

    slinger = player(0x2000_0001, @origin, 7)
    refute Enum.any?(cast_by(slinger, @voidspring_tier_7), fn {spell, _target} -> spell in [53_489, 70_849] end)
  end

  test "Medic Annihilation tier 9 casts the Fluff 77045 at each foe its field hits, and no damage of its own" do
    medic = player(0x2000_0001, @origin, 4)
    # (Its field is two boxes 6 m wide, 20 m long, 3.5 m to either side: foes 8 m ahead on each, either way.)
    {x, y, z} = @origin

    ahead =
      for {dx, dz, n} <- [{3.5, 8.0, 1}, {-3.5, 8.0, 2}, {3.5, -8.0, 3}, {-3.5, -8.0, 4}],
          do: foe(0x4000_0100 + n, {x + dx, y, z + dz})

    nine = cast_by(medic, @annihilation_tier_9, 12, ahead)
    eight = cast_by(medic, @annihilation_tier_8, 12, ahead)

    assert eight == [], "tier 8 casts a spell: #{inspect(eight)}"
    assert nine != [], "tier 9 casts nothing"
    assert Enum.uniq(Enum.map(nine, &elem(&1, 0))) == [77_045], inspect(nine)

    # (At the foes of its field, not at the medic, its allies or the foes behind it. The field's boxes begin 1 m ahead;
    # the two foes of `others/0` stand level with the medic, 4 m and 6 m to its right, and their 1 m bodies touch the
    # right box: a player's lane takes a unit whose body touches it.)
    assert nine |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> Enum.sort() ==
             [@foe_a, @foe_b, 0x4000_0103, 0x4000_0104],
           inspect(nine)

    # 77045 is a Fluff row (effect 17): it adds a visual to the target and no damage or healing.
    assert Enum.map(Store.get_spell4_effects(77_045), & &1.effectType) == [17]
  end

  # -- rows whose hit is for some units only ---------------------------------------------------

  # Four units of a creature round the caster, one on each side, so one stands in a cone whichever way it opens.
  defp around(creature_id, first_guid, distance) do
    {x, y, z} = @origin

    for {{dx, dz}, n} <- Enum.with_index([{1.0, 0.0}, {-1.0, 0.0}, {0.0, 1.0}, {0.0, -1.0}]) do
      (first_guid + n)
      |> foe({x + dx * distance, y, z + dz * distance})
      |> Map.put(:creature_id, creature_id)
    end
  end

  # The Spider Scorcher 30898 of "SWAT: Spider Scorcher" (mission 1091; it counts the Grave Walkers 24125) and the
  # Flamethrower 32176 (mission 1369; Creature2 26805), with a creature no mission of theirs counts (20627).
  for {tool, burn, counted} <- [{30_898, 41_298, 24_125}, {32_176, 36_156, 26_805}] do
    test "the Soldier's SWAT tool #{tool} burns the creatures its mission counts, with #{burn}" do
      soldier = player(0x2000_0001, @origin, 1)
      counted = around(unquote(counted), 0x4000_0200, 5.0)
      others = around(20_627, 0x4000_0300, 6.0)
      casts = cast_by(soldier, unquote(tool), 2, counted ++ others)

      assert casts != [], "the tool burns nothing"
      assert casts |> Enum.map(&elem(&1, 0)) |> Enum.uniq() == [unquote(burn)]
      guids = for unit <- counted, do: unit.guid
      assert Enum.all?(casts, fn {_, target} -> target in guids end), inspect(casts)
    end
  end

  test "the burst of a scanned Fiera Flower or Beryl Bush (27890, 41351) burns no foe beside the scientist" do
    scientist = player(0x2000_0001, @origin, 1)

    for {buff, row, burst} <- [{27_890, 89_956, 40_516}, {41_351, 92_739, 41_352}] do
      assert [%{id: ^row} = effect] = proxy_rows(buff)
      assert ProxyRow.spell(effect) == burst
      assert cast_by(scientist, buff, 8, around(20_627, 0x4000_0300, 2.0)) == []
    end
  end

  test "the plant that casts its burst itself casts it, round itself" do
    flower = 0x4000_0500 |> foe(@origin) |> Map.put(:faction, 219)

    for {buff, burst} <- [{27_890, 40_516}, {41_351, 41_352}] do
      casts = cast_by(flower, buff, 3)
      assert casts != [], "the plant's spell #{buff} has no burst"
      assert Enum.uniq(casts) == [{burst, flower.guid}]
    end
  end
end
