defmodule BezgelorWorld.Spell.MentalBoonTest do
  @moduledoc """
  Mental Boon (Spell4Base 19258): "Heal yourself and hurt allies every 0.5 s for 6 s", scaled by the Psi Points
  spent, with Nimble. The press's periodic Proxy casts an area spell every tick, whose only row is a Proxy with no
  tickTime and its spell in dataBits01 (`Caster.proxied_spell/1`); read from dataBits00 it cast spell 0 and nobody
  was healed (GitHub #2911).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, DamageCalculator, PlayerProperties, PropertyModifiers, Vital}

  @base 19_258
  @esper 0x2000_0001
  @ally 0x2000_0002
  @pos {100.0, 0.0, 100.0}
  @dash_regen 39
  @healing_done 162
  @focus 15

  defp player(guid, position, health, psi) do
    vitals =
      for v <- Enum.to_list(5..11) ++ [15, 18, 19],
          {:ok, c} <- [Vital.canonical(v, 3)],
          into: %{},
          do: {c, 1_000.0}

    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: health,
      max_health: 100_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(3, 50) |> Map.put(35, 1_000.0) |> Map.put(36, 1_000.0),
      alive?: true,
      class: 3,
      vitals: Map.put(vitals, 6, psi / 1),
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp ahead(distance), do: Telegraph.point_for_telegraph(@pos, :math.pi() / 2, distance)

  defp world(units) do
    %{
      units_near: fn _position, _radius -> units end,
      unit: fn guid -> Enum.find(units, &(&1.guid == guid)) end,
      # 100% of the amount, and no critical hit.
      random: fn
        95, 103 -> 100
        _low, high -> high
      end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  # The actions of the press of tier `tier` by the first of `units`, without its ticks.
  defp press(tier, [esper | _] = units) do
    {:ok, spell4} = Store.get_spell4_for_tier(@base, tier)
    run(%{spell4_id: spell4.id, user_initiated: false}, esper, world(units))
  end

  # The actions of one tick of each periodic Proxy the press left on the Esper.
  defp tick(tier, [esper | _] = units) do
    for {:apply_aura, @esper, %{periodic: %{kind: :proxy}} = aura} <- press(tier, units),
        {:proxy_tick, @esper, request} <- Caster.periodic_tick(aura, esper),
        action <- run(request, esper, world(units)),
        do: action
  end

  defp run(request, caster, world) do
    {state, actions} = Caster.cast(Caster.new(), request, caster, 0)
    actions ++ follow(state, actions, caster, world, 0, 60)
  end

  defp follow(_state, [], _caster, _world, _now, _left), do: []

  defp follow(state, [{:schedule, ms, id} | rest], caster, world, now, left) when left > 0 do
    {state, more} = Caster.execute(state, id, caster, now + ms, world)
    more ++ follow(state, rest ++ more, caster, world, now + ms, left - 1)
  end

  defp follow(state, [{:delayed_cast, ms, request} | rest], caster, world, now, left)
       when left > 0 do
    {state, more} = Caster.cast(state, request, caster, now + ms)
    more ++ follow(state, more ++ rest, caster, world, now + ms, left - 1)
  end

  defp follow(state, [_ | rest], caster, world, now, left),
    do: follow(state, rest, caster, world, now, left)

  defp heals(actions), do: Enum.sort(for {:heal, guid, amount} <- actions, do: {guid, amount})

  defp nimble(actions) do
    Enum.sort(
      for {:apply_aura, guid, %{modifier: %{property: @dash_regen} = modifier} = aura} <- actions,
          do: {guid, Float.round(modifier.percentage, 2), aura.duration}
    )
  end

  defp focus_gained(actions),
    do: Enum.sum(for {:modify_vital, @esper, @focus, n} when n > 0 <- actions, do: n)

  # What a heal row restores with the harness's rolls (100% variance, no critical hit).
  defp restored(esper, per_support_power, per_level),
    do:
      round(per_support_power * DamageCalculator.support_power(esper)) +
        round(per_level * esper.level)

  test "a tick heals the Esper alone, by the Psi Points spent" do
    for {psi, per_support_power, per_level} <- [
          {1, 0.014, 0.75},
          {3, 0.053, 2.86},
          {5, 0.089, 4.76}
        ] do
      esper = player(@esper, @pos, 20_000, psi)
      assert [{@esper, amount}] = heals(tick(1, [esper]))
      assert_in_delta amount, restored(esper, per_support_power, per_level), 1
    end
  end

  test "a tick heals a hurt ally as much as the Esper, and none out of its area" do
    esper = player(@esper, @pos, 20_000, 5)
    near = player(@ally, ahead(5.0), 20_000, 0)

    assert [{@esper, amount}, {@ally, amount}] = heals(tick(1, [esper, near]))
    # Constraints 450: 15 m, plus the ally's hit radius of 1 m.
    assert [_, _] = heals(tick(1, [esper, %{near | position: ahead(15.5)}]))
    assert [{@esper, ^amount}] = heals(tick(1, [esper, %{near | position: ahead(17.0)}]))
  end

  # "Yourself and $(spell=36562.aoeTc) hurt allies": 4, the most injured first.
  test "a tick heals the Esper and the 4 allies missing the most health" do
    esper = player(@esper, @pos, 90_000, 5)
    allies = for n <- 1..6, do: player(@ally + n, ahead(1.0 + n), 90_000 - n * 5_000, 0)
    foe = %{player(@ally + 9, ahead(2.0), 1_000, 0) | type: :creature, faction: 171}

    healed = for {guid, _} <- heals(tick(1, [esper, foe | allies])), do: guid
    assert healed == [@esper | for(n <- 3..6, do: @ally + n)]
  end

  test "a tick grants Nimble to those it heals, by the Psi Points spent" do
    ally = player(@ally, ahead(5.0), 20_000, 0)

    assert nimble(tick(1, [player(@esper, @pos, 20_000, 1), ally])) == [
             {@esper, 1.15, 550},
             {@ally, 1.15, 550}
           ]

    assert nimble(tick(1, [player(@esper, @pos, 20_000, 5), ally])) == [
             {@esper, 1.42, 550},
             {@ally, 1.42, 550}
           ]
  end

  # The ability's tier 4 is Spell4 tier 5 (the base ability is tier 1).
  test "from tier 4 each heal gives the Esper 1 Focus" do
    esper = player(@esper, @pos, 20_000, 5)
    ally = player(@ally, ahead(5.0), 20_000, 0)

    assert focus_gained(tick(5, [esper])) == 1
    assert focus_gained(tick(5, [esper, ally])) == 2
    assert focus_gained(tick(4, [esper, ally])) == 0
    assert focus_gained(tick(1, [esper, ally])) == 0
  end

  test "tier 8's Bastion makes the heals of its own cast 6% larger" do
    esper = player(@esper, @pos, 20_000, 5)

    bastion =
      for {:apply_aura, @esper, %{modifier: %{property: @healing_done}} = aura} <-
            press(9, [esper]),
          do: aura

    assert [%{duration: 6_000, modifier: %{percentage: percentage}}] = bastion
    assert_in_delta percentage, 1.06, 0.001

    properties =
      PropertyModifiers.apply(
        esper.properties,
        bastion,
        esper.level,
        &Store.unit_property_default/1
      )

    assert [{@esper, plain}] = heals(tick(9, [esper]))
    assert [{@esper, raised}] = heals(tick(9, [%{esper | properties: properties}]))
    assert_in_delta plain, restored(esper, 0.137, 4.76), 1
    assert_in_delta raised, plain * 1.06, 1

    assert for(
             {:apply_aura, _, %{modifier: %{property: @healing_done}}} <- press(8, [esper]),
             do: 1
           ) == []
  end

  # Other Proxy rows have the same shape (no tickTime, only dataBits01). A player's cast reads them by a rule of their own
  # (`Spell.ProxyRow`, `ProxyRowTest`); a creature's leaves them alone.
  # Annihilation's Tier 8 field (60071, row 228840) is the one other that anybody casts (`AnnihilationT8ZoneTest`).
  test "only Mental Boon's area spells and Annihilation's field cast an instant Proxy's dataBits01 whoever casts them" do
    esper = player(@esper, @pos, 20_000, 5)

    casts_of = fn caster ->
      for spell4 <- Store.list(:spells),
          row <- Store.get_spell4_effects(spell4.id),
          Map.get(row, :effectType) == 0x1A,
          Map.get(row, :tickTime, 0) == 0 and Map.get(row, :dataBits00, 0) == 0,
          child = Map.get(row, :dataBits01, 0),
          child > 0 do
        target = %{flags: row.targetFlags, unit: esper, effects: []}

        {_, _, proxies} =
          Caster.run_effect(row, spell4, caster, {[target], [], []}, world([esper]))

        {spell4.description =~ "Mental Boon - AoE Heal/Buff" or row[:id] == 228_840,
         Enum.any?(proxies, &(&1[:spell4_id] == child))}
      end
    end

    casts = casts_of.(Map.put(esper, :type, :creature))
    assert Enum.frequencies(casts) == %{{true, true} => 46, {false, false} => length(casts) - 46}
    assert %{{true, true} => 46} = by_player = Enum.frequencies(casts_of.(esper))
    refute is_map_key(by_player, {true, false})
    assert length(casts) > 100
  end
end
