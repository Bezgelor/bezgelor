defmodule BezgelorWorld.Combat.PersonalSpellModifiersTest do
  use ExUnit.Case

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, DamageCalculator, SupportEffects, Unit}
  alias BezgelorWorld.Test.SpellPacketDecode

  @ruin_tier_three 59_501
  @ruin_tier_four 59_502
  @neutralize 38_838
  @nano_spike_tier_four 88_239
  @razor_disk_missile 39_269
  @sigil_tier_three 88_129
  @sigil_tier_four 88_130
  @now 10_000

  @damage %{id: 1, effectType: 8, damageType: 2, dataBits00: 1_065_353_216, dataBits01: 500}

  test "only the upgraded Ruin buffs the mark owner's Neutralize until the mark expires" do
    owner = unit(1)
    other = unit(2)
    target = unit(3)
    neutralize = spell(@neutralize)
    unrelated = spell(@ruin_tier_four)
    neutralize_damage = effect(84_049)
    unrelated_damage = effect(142_524)
    before = hit(owner, target, neutralize, neutralize_damage, @now)
    unrelated_before = hit(owner, target, unrelated, unrelated_damage, @now)

    assert before > 0
    assert unrelated_before > 0
    assert marks(@ruin_tier_three, owner, target, 4) == []
    assert [mark] = marks(@ruin_tier_four, owner, target, 4)
    assert mark.effect_id == 229_858
    assert mark.duration == 7_000
    marked = put_marks(target, [mark])
    deadline = @now + mark.duration

    assert hit(owner, marked, neutralize, neutralize_damage, deadline - 1) == round(before * 1.1)
    assert hit(other, marked, neutralize, neutralize_damage, deadline - 1) == before
    assert hit(owner, marked, unrelated, unrelated_damage, deadline - 1) == unrelated_before
    assert hit(owner, marked, neutralize, neutralize_damage, deadline) == before
  end

  test "Nano Spike's upgrade changes damage in both directions only for its owner" do
    owner = unit(1)
    other = unit(2)
    foe = unit(3)
    nano_spike = spell(@nano_spike_tier_four)
    auras = marks(@nano_spike_tier_four, owner, foe, 4)
    assert length(auras) == 6
    marked_foe = put_marks(foe, auras)

    for school <- 1..3 do
      effect = %{@damage | damageType: school}
      outgoing = hit(owner, foe, nano_spike, effect, @now)
      incoming = hit(foe, owner, nano_spike, effect, @now)

      assert outgoing > 0
      assert incoming > 0
      assert hit(owner, marked_foe, nano_spike, effect, @now) == round(outgoing * 1.05)
      assert hit(marked_foe, owner, nano_spike, effect, @now) == round(incoming * 0.95)
      assert hit(other, marked_foe, nano_spike, effect, @now) == outgoing
      assert hit(marked_foe, other, nano_spike, effect, @now) == incoming
    end
  end

  test "Razor Disk uses the creature's Nano Spike mark at missile impact" do
    stalker =
      Map.merge(unit(1), %{
        combat_level: 20,
        class: 5,
        faction: 166,
        position: {0.0, 0.0, 0.0},
        properties: %{25 => 5_000.0, 137 => 0.05, 132 => 2.75, 35 => 10_000.0}
      })

    victim =
      Map.merge(unit(3), %{
        type: :creature,
        entity_type: 0,
        faction: 171,
        position: {15.0, 0.0, 0.0},
        personal_damage_modifiers: []
      })

    auras = marks(@nano_spike_tier_four, stalker, victim, 4)
    assert length(auras) == 6
    marked = put_marks(victim, auras)
    deadline = @now + 4_000

    {_travel_ms, before_mark} = razor_disk_impact(stalker, victim)
    {travel_ms, in_flight} = razor_disk_impact(stalker, marked)
    assert travel_ms > 100

    # Power was used at launch. Lifesteal and threat still depend on the landed hit.
    assert before_mark.caster.combat_level == 20
    assert before_mark.caster.properties == Map.take(stalker.properties, [25, 137, 132])
    actions = Caster.resolve_hit(victim, before_mark, now: deadline - 1)
    assert actions == Caster.resolve_hit(victim, %{before_mark | caster: stalker}, now: deadline - 1)
    assert Enum.any?(actions, &match?({:heal, 1, n} when n > 0, &1))
    assert Enum.any?(actions, &match?({:threat, 3, 1, {:add, n}} when n > 0, &1))

    before = impact_damage(victim, before_mark, deadline - 1)
    assert before > 0
    assert impact_damage(marked, before_mark, deadline - 1) == round(before * 1.05)
    assert impact_damage(marked, in_flight, deadline - 100 + travel_ms) == before
  end

  # (settled at impact against `Unit.damage_impact_fields/1`, not the unit it was launched at)
  test "a hit in flight is not told as the killing one of a creature that gives up instead of dying" do
    stalker = Map.merge(unit(1), %{class: 5, position: {0.0, 0.0, 0.0}})
    launched_at = Map.merge(unit(3), %{position: {10.0, 0.0, 0.0}, type: :creature, entity_type: 0, faction: 171, personal_damage_modifiers: []})
    {_travel, hit} = razor_disk_impact(stalker, launched_at)
    hit = Map.put(hit, :announce_cast_id, 1)

    creature = fn health ->
      %{entity: %BezgelorCore.Entity{guid: 3, type: :creature, creature_id: 28_301, level: 50, health: health}}
    end

    yields = &Map.put(&1, :spawn_def, %{yields_at: 25})
    dealt = impact_damage(Unit.damage_impact_fields(creature.(1_000_000)), hit, @now)

    settle = fn creature, hit ->
      actions = Caster.resolve_hit(Unit.damage_impact_fields(creature), hit, now: @now)
      assert [announce] = for({:to_all, :server_spell_effect_result_announce, bin} <- actions, do: bin)
      assert %{results: [%{killed: killed}]} = SpellPacketDecode.effect_result_announce(announce)
      {killed, for({:to_all, :server_combat_log, log} <- actions, do: log)}
    end

    assert {true, []} = settle.(creature.(dealt), hit)
    assert {false, []} = settle.(yields.(creature.(dealt)), hit)

    # The Multi-Hit's own log entry tells the kill when it takes the last health.
    extra = %{
      raw_damage: 50,
      raw_scaled_damage: 50,
      adjusted_damage: 50,
      absorbed_amount: 0,
      shield_absorb_amount: 0,
      overkill_amount: 0,
      glance_amount: 0,
      killed_target: false
    }

    multi = %{hit | roll: Map.put(hit.roll, :multi_hit, extra)}
    assert {false, [kill]} = settle.(creature.(dealt + 1), multi)
    assert {false, [spared]} = settle.(yields.(creature.(dealt + 1)), multi)
    assert kill != spared
  end

  test "Nerve Induction gains no scoped modifier from an initial target snapshot" do
    medic = unit(1)
    foe = unit(2)

    for rank <- [88_169, 88_223, 88_227] do
      assert Enum.any?(Store.get_spell4_effects(rank), &(&1.effectType == 151))
      refute Enum.any?(marks(rank, medic, foe, 4), &is_map_key(&1, :personal_modifier))
    end
  end

  test "Sigil of Recovery's upgrade increases health healed by the mark's owner, not another healer" do
    owner = unit(1)
    other = unit(2)
    ally = %{unit(3) | health: 5_000}
    runic_healing = spell(38_507)
    heal_effect = effect(89_598)
    before = heal(owner, ally, runic_healing, heal_effect, @now)

    assert before > 0
    assert marks(@sigil_tier_three, owner, ally, 2) == []
    assert [mark] = marks(@sigil_tier_four, owner, ally, 2)
    assert mark.effect_id == 231_262
    assert mark.duration == 3_000
    marked = put_marks(ally, [mark])
    deadline = @now + mark.duration

    assert heal(owner, marked, runic_healing, heal_effect, deadline - 1) == round(before * 1.1)
    assert heal(other, marked, runic_healing, heal_effect, deadline - 1) == before
    assert heal(owner, marked, runic_healing, heal_effect, deadline) == before
  end

  defp marks(spell_id, owner, target, flags) do
    spell = spell(spell_id)
    targets = [%{unit: target, flags: flags, effects: []}]
    world = %{effect_id: fn -> System.unique_integer([:positive]) end}

    {_targets, actions, []} =
      spell_id
      |> Store.get_spell4_effects()
      |> Enum.filter(&(&1.effectType == 151))
      |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell, owner, &2, world))

    guid = target.guid
    for {:apply_aura, ^guid, aura} <- actions, do: aura
  end

  defp put_marks(unit, marks) do
    auras =
      Enum.reduce(marks, Auras.new(), fn aura, acc ->
        {acc, _events} = Auras.add(acc, aura, @now)
        acc
      end)

    Map.put(unit, :personal_damage_modifiers, Auras.personal_damage_modifiers(auras))
  end

  defp hit(attacker, victim, spell, effect, now) do
    assert {:hit, roll} =
             DamageCalculator.calculate(attacker, victim, effect,
               random: &fixed/2,
               defer_hit: true,
               defer_shield: true
             )

    hit = %{
      roll: roll,
      caster: attacker,
      effect: effect,
      spell4: spell,
      source: %{spell4_id: spell.id, root_spell4_id: 0},
      announce_cast_id: nil
    }

    actions = Caster.resolve_hit(victim, hit, now: now)
    assert [amount] = for({:damage, _, amount, _} <- actions, do: amount)
    amount
  end

  defp razor_disk_impact(stalker, victim) do
    missile = effect(85_696)
    target = %{unit: victim, flags: missile.targetFlags, effects: []}
    world = %{effect_id: fn -> 1 end, random: &fixed/2}

    assert {_, [{:impact, travel, guid, [{:resolve_hit, guid, hit}], _}], []} =
             Caster.run_effect(
               missile,
               spell(@razor_disk_missile),
               stalker,
               {[target], [], []},
               world
             )

    assert guid == victim.guid
    {travel, hit}
  end

  defp impact_damage(victim, missile, at) do
    guid = victim.guid
    actions = Caster.resolve_hit(victim, missile, now: at)
    assert [amount] = for({:damage, ^guid, amount, _} <- actions, do: amount)
    amount
  end

  defp heal(healer, target, spell, effect, now) do
    {_info, actions} =
      SupportEffects.heal_target(effect, 1, target, spell, healer, random: &fixed/2, now: now)

    assert [amount] = for({:heal, _, amount} <- actions, do: amount)
    amount
  end

  defp spell(id) do
    assert {:ok, spell} = Store.get(:spells, id)
    spell
  end

  defp effect(id) do
    assert {:ok, effect} = Store.get(:spell4_effects, id)
    effect
  end

  defp unit(guid) do
    %{
      guid: guid,
      type: :player,
      entity_type: 20,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      alive?: true,
      properties: %{}
    }
  end

  defp fixed(95, 103), do: 100
  defp fixed(1, 10_000), do: 9_999
end
