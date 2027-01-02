defmodule BezgelorWorld.Combat.NerveInductionTest do
  @moduledoc """
  Tier 8 Nerve Induction (Spell4 88227): "Damage bonus increased to 50% and now stacks but only affects
  Discharge, Collider, Atomize and Fissure" (text 768223). Its bonus row 230911 names the spell group of
  those four (dataBits05 783) and was dropped for it, so the field gave no bonus at all. The lower tiers'
  row names no group: 25% on every technology hit.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster}
  alias BezgelorWorld.Zone.Instance

  @tier_seven 88_226
  @tier_eight 88_227
  @bonus_row 230_911
  @tier_seven_bonus_row 230_909
  @group 783

  # {name, the hit's Spell4, its damage row, the Spell4 of the press}. Fissure hits by its proxy.
  @eligible [
    {"Discharge", 58_832, 141_368, 58_832},
    {"Collider", 34_750, 72_105, 34_750},
    {"Atomize", 41_496, 96_026, 41_496},
    {"Fissure", 41_844, 94_216, 41_843}
  ]
  # A beam of Gamma Rays: a technology hit of the Medic's outside the group.
  @gamma_beam {"Gamma Rays", 34_775, 69_244, 29_874}

  @medic 1
  @other_medic 2
  @foe 3
  @now 10_000

  describe "a hit on a foe in the field" do
    test "of the four named spells gains 50% a stack, added and not compounded" do
      for {name, spell4, _, _} = attack <- @eligible do
        assert @group in Store.get_spell4_groups(spell4), name
        base = hit(@medic, foe([]), attack)
        assert base > 100

        for stacks <- 1..3 do
          foe = foe(List.duplicate(@tier_eight, stacks))

          assert_in_delta hit(@medic, foe, attack),
                          base * (1 + 0.5 * stacks),
                          1,
                          "#{name} at #{stacks} stacks"
        end
      end
    end

    test "of another technology spell gains nothing at Tier 8, and the unscoped 25% at Tier 7" do
      {_, spell4, row, root} = @gamma_beam
      assert effect(row).damageType == 2
      refute Enum.any?([spell4, root], &(@group in Store.get_spell4_groups(&1)))
      base = hit(@medic, foe([]), @gamma_beam)
      assert base > 100

      assert hit(@medic, foe([@tier_eight]), @gamma_beam) == base
      assert hit(@medic, foe([@tier_eight, @tier_eight]), @gamma_beam) == base
      assert_in_delta hit(@medic, foe([@tier_seven]), @gamma_beam), base * 1.25, 1
      # The lower tiers do not stack (stack group 2465, cap 1).
      assert_in_delta hit(@medic, foe([@tier_seven, @tier_seven]), @gamma_beam), base * 1.25, 1
    end

    test "of another Medic gains nothing" do
      for attack <- @eligible,
          do:
            assert(
              hit(@other_medic, foe([@tier_eight, @tier_eight]), attack) ==
                hit(@other_medic, foe([]), attack)
            )
    end

    test "stacks no further than the stack group's cap, and only the bonus stacks" do
      cap = Auras.rule(@tier_eight).cap
      assert cap == 10
      mods = foe(List.duplicate(@tier_eight, cap + 2)).personal_mods

      assert [%{multiplier: bonus}] = Enum.filter(mods, &(&1.code == 7))
      assert_in_delta bonus, 1 + 0.5 * cap, 1.0e-6

      # The 20% less damage dealt to the Medic (codes 3 to 5) is the same at any count.
      reduced =
        for %{code: code, multiplier: m} when code in 3..5 <- mods, do: {code, Float.round(m, 3)}

      assert Enum.sort(reduced) == [{3, 0.8}, {4, 0.8}, {5, 0.8}]
    end
  end

  test "in a zone, each cast of the field raises Discharge's damage and leaves Gamma Rays' alone" do
    {zone, world} = start_zone()
    position = {1000.0, 10.0, 1000.0}

    medic =
      enter_player(zone, 4_527,
        class: 4,
        level: 50,
        position: position,
        health: 1_000_000,
        report: false
      )

    spot = ahead(position, 0.0, 3.0)
    target = spawn_creature(world, spot, health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, target, &Map.put(&1, :auto_attack, false))

    # No crit and no Multi-Hit from the Medic: only the damage roll is left.
    luck = %{29 => 0.0, 34 => 0.0, 102 => 0.0, 154 => 0.0, 35 => 4_000.0}
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[medic].properties, &Map.merge(&1, luck))
    end)

    {_, discharge, _, _} = hd(@eligible)
    {_, gamma, _, _} = @gamma_beam

    measure = fn ->
      {mean_drop(zone, medic, target, discharge), mean_drop(zone, medic, target, gamma)}
    end

    {discharge_base, gamma_base} = measure.()

    for stacks <- 1..2 do
      Instance.cast_spell(zone, medic, %{
        spell4_id: @tier_eight,
        target_id: target,
        ground_position: spot,
        user_initiated: false
      })

      eventually(fn -> match?(%{stacks: ^stacks}, bonus_aura(zone, target)) end)
      {discharge_hit, gamma_hit} = measure.()

      # A hit rolls 95% to 103% of its base, so two means differ by at most 103/95, 8.5%.
      expected = 1 + 0.5 * stacks
      assert_in_delta discharge_hit / discharge_base, expected, 0.09 * expected
      assert_in_delta gamma_hit / gamma_base, 1.0, 0.09
    end
  end

  test "in a zone, a field that one cast lays again and again gives its 25% once" do
    {zone, world} = start_zone()
    position = {1000.0, 10.0, 1000.0}

    medic =
      enter_player(zone, 4_528,
        class: 4,
        level: 50,
        position: position,
        health: 1_000_000,
        report: false
      )

    spot = ahead(position, 0.0, 3.0)
    target = spawn_creature(world, spot, health: 50_000_000, level: 50)
    :ok = Instance.update_creature(zone, target, &Map.put(&1, :auto_attack, false))
    luck = %{29 => 0.0, 34 => 0.0, 102 => 0.0, 154 => 0.0, 35 => 4_000.0}
    {world_id, instance} = zone

    :sys.replace_state(Instance.via_tuple(world_id, instance), fn state ->
      update_in(state.player_info[medic].properties, &Map.merge(&1, luck))
    end)

    {_, discharge, _, _} = hd(@eligible)
    base = mean_drop(zone, medic, target, discharge)

    # Held on, so that copies of its row (each lasting 9.5 s) are on the foe for as long as the test takes.
    Instance.cast_spell(zone, medic, %{
      spell4_id: @tier_seven,
      target_id: target,
      ground_position: spot,
      user_initiated: false,
      repeat_ms: 200
    })

    copies = fn ->
      auras = zone |> creature(target) |> Map.get(:auras, %{}) |> Map.values()
      Enum.count(auras, &(&1.spell4_id == @tier_seven and &1.effect_id == @tier_seven_bonus_row))
    end

    eventually(
      fn -> copies.() >= 3 end,
      20_000,
      "the field's row is on the foe fewer than 3 times"
    )

    # Two copies would give 1.56 and three 1.95.
    held = mean_drop(zone, medic, target, discharge, 1)
    assert copies.() >= 3
    assert_in_delta held / base, 1.25, 0.09 * 1.25
  end

  # -- helpers ------------------------------------------------------------------

  defp bonus_aura(zone, target),
    do:
      zone
      |> creature(target)
      |> Map.get(:auras, %{})
      |> Map.values()
      |> Enum.find(&(&1.effect_id == @bonus_row))

  # The mean of three hits, each a cast of its own, while the Medic holds `held` other casts.
  defp mean_drop(zone, medic, target, spell4, held \\ 0) do
    drops =
      for _ <- 1..3 do
        before = creature(zone, target).entity.health

        Instance.cast_spell(zone, medic, %{
          spell4_id: spell4,
          target_id: target,
          user_initiated: false
        })

        eventually(fn -> creature(zone, target).entity.health < before end)
        eventually(fn -> map_size(zone_state(zone).player_info[medic].caster.pending) == held end)
        before - creature(zone, target).entity.health
      end

    Enum.sum(drops) / length(drops)
  end

  # The foe after these casts of the field by the Medic, one after another.
  defp foe(casts) do
    foe = unit(@foe)

    auras =
      casts
      |> Enum.with_index(1)
      |> Enum.reduce(Auras.new(), fn {spell4, cast_id}, auras ->
        for {:apply_aura, @foe, aura} <-
              run(spell4, Store.get_spell4_effects(spell4), @medic, foe, %{}),
            reduce: auras do
          auras -> auras |> Auras.add(Map.put(aura, :cast_id, cast_id), @now) |> elem(0)
        end
      end)

    Map.put(foe, :personal_mods, Auras.personal_mods(auras))
  end

  defp hit(attacker, foe, {_name, spell4, row, root}) do
    actions = run(spell4, [effect(row)], attacker, foe, %{root_spell4_id: root})
    assert [amount] = for({:damage, @foe, amount, _} <- actions, do: amount)
    amount
  end

  defp run(spell4_id, rows, caster, target, params) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    world = %{effect_id: fn -> System.unique_integer([:positive]) end, random: &fixed/2}
    targets = [%{unit: target, flags: 4, effects: []}]

    {_targets, actions, _proxies} =
      Enum.reduce(
        rows,
        {targets, [], []},
        &Caster.run_effect(&1, spell4, unit(caster), &2, world, params)
      )

    actions
  end

  defp effect(id) do
    {:ok, effect} = Store.get(:spell4_effects, id)
    effect
  end

  defp unit(guid) do
    %{
      guid: guid,
      type: if(guid == @foe, do: :creature, else: :player),
      entity_type: if(guid == @foe, do: 0, else: 20),
      faction: if(guid == @foe, do: 171, else: 166),
      level: 50,
      position: {0.0, 0.0, 0.0},
      health: 1_000_000,
      max_health: 1_000_000,
      alive?: true,
      properties: %{35 => 4_000.0}
    }
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 9_999
end
