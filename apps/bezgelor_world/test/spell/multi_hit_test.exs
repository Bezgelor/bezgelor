defmodule BezgelorWorld.Spell.MultiHitTest do
  @moduledoc """
  Multi-Hit: the extra hit carries its own landed amounts and absorb, damage-over-time ticks do
  not roll one, and the packet carries it as the hit's one additional result.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, DamageCalculator, PlayerProperties, Prerequisite, Procs}
  alias BezgelorWorld.Test.SpellPacketDecode
  alias BezgelorWorld.Zone.SpecHooks

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  # Warrior: Kick (its own damage row, no missile).
  @kick 38_017
  # The Medic's "On Start" passive and the Fluff its trigger-251 row casts; Atomize's cast
  # prerequisite (22952) asks for it.
  @medic_start 52_081
  @atomize_fluff 54_913
  @atomize_prerequisite 22_952

  # A Warrior whose every hit Multi-Hits (or never, with chance 0.0).
  defp warrior(chance) do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: @pos,
      rotation: {@yaw, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 10,
      health: 600,
      max_health: 600,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(1, 10) |> Map.merge(%{154 => chance, 112 => 0.3, 29 => 0.0, 60 => 0.0}),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: []
    }
  end

  defp enemy(health) do
    %{
      guid: 0x4000_0001,
      type: :creature,
      entity_type: 0,
      position: Telegraph.point_for_telegraph(@pos, @yaw + :math.pi() / 2, 2.0),
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 3,
      health: health,
      max_health: health,
      shield: 0,
      max_shield: 0,
      properties: %{33 => 0.0, 101 => 0.0, 58 => 0.0, 164 => 0.0, 34 => 0.0, 102 => 0.0},
      alive?: true,
      vitals: %{}
    }
  end

  defp kick(me, foe) do
    actions = kick_actions(me, foe)

    {for({:to_all, :server_combat_log, data} <- actions, do: data), kick_results(actions),
     for({:damage, _, n, _} <- actions, do: n)}
  end

  defp kick_results(actions) do
    for {:to_all, :server_spell_go, go} <- actions,
        target <- SpellPacketDecode.go(go).targets,
        %{damage: %{}} = effect <- target.effects,
        do: effect
  end

  defp kick_actions(me, foe) do
    counter = :counters.new(1, [])

    world = %{
      units_near: fn _position, _radius -> [foe] end,
      unit: fn _guid -> foe end,
      random: fn
        95, 103 -> 100
        1, 10_000 -> 10_000
        0, _total -> 0
      end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }

    {c, actions} = Caster.cast(Caster.new(), %{spell4_base_id: @kick, target_id: foe.guid}, me, 0)
    actions = run(c, actions, me, world, actions)

    Enum.flat_map(actions, fn
      {:impact, _ms, _unit, landed, _blocked} -> landed
      action -> [action]
    end)
  end

  defp run(_c, [], _me, _world, acc), do: acc

  defp run(c, [{:schedule, delay, id} | rest], me, world, acc) do
    {c, more} = Caster.execute(c, id, me, delay, world)
    run(c, rest ++ more, me, world, acc ++ more)
  end

  defp run(c, [_ | rest], me, world, acc), do: run(c, rest, me, world, acc)

  defp hit(extra) do
    %{
      adjusted_damage: 100,
      absorbed_amount: 0,
      killed_target: false,
      multi_hit: %{raw_damage: 30, raw_scaled_damage: extra}
    }
  end

  test "the extra hit lands after the hit and shows its own amounts" do
    {d, dealt} = DamageCalculator.land(%{health: 1_000, absorb: 0}, hit(30))
    assert d.adjusted_damage == 100
    assert d.multi_hit.adjusted_damage == 30
    assert d.multi_hit.absorbed_amount == 0
    assert dealt == 130
  end

  test "the extra hit can spend the active absorb's remainder but cannot spill into another pool" do
    {d, dealt} = DamageCalculator.land(%{health: 1_000, absorb_pools: [110, 300]}, hit(30))
    assert d.absorbed_amount == 100
    assert d.multi_hit.absorbed_amount == 10
    assert d.multi_hit.adjusted_damage == 20
    assert dealt == 20
  end

  test "when the main hit depletes an absorb, the extra hit uses the surviving pool" do
    {d, dealt} =
      DamageCalculator.land(%{health: 1_000, absorb_pools: [1, 300]}, %{hit(40) | adjusted_damage: 50})

    assert %{adjusted_damage: 49, absorbed_amount: 1} = d
    assert %{adjusted_damage: 0, absorbed_amount: 40} = d.multi_hit
    assert dealt == 49
  end

  test "the extra hit can be the killing one, with its overkill" do
    {d, dealt} = DamageCalculator.land(%{health: 110, absorb: 0}, hit(30))
    assert dealt == 110
    assert d.killed_target
    assert d.multi_hit.overkill_amount == 20
  end

  test "a certain Multi-Hit chance rolls one on a hit and none on a damage-over-time tick" do
    attacker = %{level: 50, type: :player, properties: %{154 => 1.0, 112 => 0.3}}
    victim = %{level: 50, health: 1_000_000, properties: %{}}
    effect = %{damageType: 0, parameterType00: 10, parameterValue00: 100.0}
    random = fn _low, high -> high end

    assert {:hit, %{multi_hit: %{raw_scaled_damage: extra}}} =
             DamageCalculator.calculate(attacker, victim, effect, random: random)

    assert extra >= 0

    assert {:hit, tick} = DamageCalculator.calculate(attacker, victim, effect, random: random, periodic: true)
    refute Map.has_key?(tick, :multi_hit)
  end

  # The client logs a direct hit and its Multi-Hit from the Go's result (its CombatLogDamage and
  # CombatLogMultiHit, with the spell); combat log entries for them made spell-less doubles.
  test "no chance, no Multi-Hit: one result, no extra hit" do
    {logs, results, damage} = kick(warrior(0.0), enemy(50_000))
    assert logs == []
    assert [%{additional: []}] = results
    assert [_] = damage
  end

  test "a Multi-Hit rides in the Go's result as the extra hit, with its own numbers" do
    {logs, results, [dealt]} = kick(warrior(1.0), enemy(50_000))
    assert logs == []
    assert [%{damage: main, additional: [multi]}] = results
    assert main.adjusted > 0 and multi.adjusted > 0
    assert main.adjusted + multi.adjusted == dealt
    assert multi.raw > 0 and multi.shield == 0
  end

  test "a Multi-Hit reports and spends the survivor separately when the main hit breaks the absorb" do
    foe = Map.merge(enemy(50_000), %{absorb: 1, absorb_pools: [1, 1_000]})
    actions = kick_actions(warrior(1.0), foe)

    assert [%{damage: main, additional: [multi]}] = kick_results(actions)
    refute Enum.any?(actions, &match?({:to_all, :server_combat_log, _}, &1))
    assert %{adjusted: amount, absorbed: 1} = main
    assert %{adjusted: 0, absorbed: extra} = multi
    assert amount > 0 and extra > 1 and extra < 1_000

    assert [{foe.guid, [1, extra]}] ==
             for({:consume_absorb, guid, n} <- actions, do: {guid, n})

    assert [{foe.guid, amount}] == for({:damage, guid, n, _source} <- actions, do: {guid, n})
  end

  # The client reads the extra hit as an AdditionalEffectResult (raw, amount, overheal, absorption,
  # shield, glance or absorb, overkill): in the SpellEffectResult order its landed amount fell on
  # the shield field, and the combat log called every Multi-Hit "Shielded".
  test "the extra hit's landed amount is in the client's amount field, its shield field is 0" do
    {[], [%{additional: [multi]}], _} = kick(warrior(1.0), enemy(50_000))
    assert multi.adjusted > 0
    assert multi.shield == 0 and multi.overheal == 0 and multi.glance == 0
    assert multi.raw >= multi.adjusted
  end

  test "a creature's shield takes its share of the extra hit, from what the hit left of it" do
    shielded = fn shield ->
      foe = %{enemy(50_000) | shield: shield, max_shield: 1_000} |> put_in([:properties, 175], 0.5)
      actions = kick_actions(warrior(1.0), foe)
      [%{damage: main, additional: [multi]}] = kick_results(actions)
      {main, multi, for({:consume_shield, _, n} <- actions, do: n)}
    end

    {main, multi, spent} = shielded.(1_000)
    assert multi.shield > 0 and multi.adjusted - multi.shield in 0..1
    assert spent == [main.shield + multi.shield]

    # One point more than the hit takes: the extra hit gets that point.
    left = main.shield + 1
    assert {%{shield: hit}, %{shield: 1}, [^left]} = shielded.(left)
    assert hit == main.shield
  end

  test "a shield pierce takes its part from a creature's shield in the hit and the extra hit" do
    victim = %{type: :creature, health: 50_000, shield: 10_000, max_shield: 10_000, properties: %{175 => 0.5}}
    # Bolt Caster at Tier 8 between 30 and 70 Volatility (damage row 179055) pierces half.
    roll = %{
      adjusted_damage: 1_000,
      shield_absorb_amount: 0,
      shield_pierce: 0.5,
      multi_hit: %{raw_damage: 400, raw_scaled_damage: 400}
    }

    land = fn victim, roll ->
      {d, _dealt} = DamageCalculator.land(victim, DamageCalculator.apply_shield(victim, roll))
      {d.shield_absorb_amount, d.adjusted_damage, d.multi_hit.shield_absorb_amount, d.multi_hit.adjusted_damage}
    end

    assert land.(victim, roll) == {250, 750, 100, 300}
    assert land.(victim, Map.delete(roll, :shield_pierce)) == {500, 500, 200, 200}
    # A player's shield is not in the extra hit.
    assert land.(%{victim | type: :player}, roll) == {250, 750, 0, 400}
  end

  test "when the extra hit kills, its overkill is the extra hit's" do
    {_logs, _results, [full]} = kick(warrior(0.0), enemy(50_000))
    {[], [%{damage: main, additional: [multi]}], _} = kick(warrior(1.0), enemy(full + 1))
    assert main.overkill == 0
    assert multi.overkill > 0
  end

  # (the zone keeps it at 1 health: `Zone.Creatures.damage/5`)
  test "no hit is told as the killing one of a creature that gives up instead of dying" do
    for chance <- [0.0, 1.0] do
      assert {_, [%{damage: %{killed: killed}}], _} = kick(warrior(chance), enemy(1))
      assert killed in [true, 1]
      assert {_, [%{damage: %{killed: spared}}], _} = kick(warrior(chance), Map.put(enemy(1), :yields?, true))
      assert spared in [false, 0]
    end
  end

  # Atomize is lit by the client while the Fluff is on the player (cast prerequisite 22952).
  test "Atomize's prerequisite is refused without the Fluff and met with it" do
    {:ok, %{prerequisiteTypeId0: 15, value0: @atomize_fluff}} = Store.get_prerequisite(@atomize_prerequisite)
    refute Prerequisite.met?(@atomize_prerequisite, %{warrior(0.0) | class: 4})
    assert Prerequisite.met?(@atomize_prerequisite, %{warrior(0.0) | class: 4, auras: [@atomize_fluff]})
  end

  test "the Medic's On Start Multi-Hit works without enabling unknown damage proc rows" do
    assert @medic_start in SpecHooks.aura_spells(%{class: 4, level: 50}, BezgelorDb.ActionSets.new_state(), 50)

    proc = fn id, trigger, spell ->
      %{
        effect_unique_id: id,
        effect_id: id,
        spell4_id: @medic_start,
        type: 14,
        caster_guid: 7,
        cast_id: 1,
        duration: 0,
        proc: %{trigger: trigger, spell4_id: spell, chance: 1.0, target: 9, cooldown_ms: 250, times: 5, window_at: nil}
      }
    end

    {auras, _} = Auras.add(%{}, proc.(1, 251, @atomize_fluff), 0)
    {auras, _} = Auras.add(auras, proc.(2, 12, 52_449), 0)

    # A different damage row stays off even when it requests the same refund spell.
    assert {_, [], []} = Procs.fire(auras, :dealt_damage, 7, 9, 0)

    # dataBits05 5 is per window, not a number of charges.
    Enum.reduce(0..11, auras, fn i, auras ->
      assert {auras, [], [{7, %{spell4_id: @atomize_fluff}}]} = Procs.fire(auras, :dealt_multi_hit, 7, 9, i * 250)
      auras
    end)
  end
end
