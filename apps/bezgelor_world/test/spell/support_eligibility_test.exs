defmodule BezgelorWorld.Spell.SupportEligibilityTest do
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, SupportEffects}
  alias BezgelorWorld.Zone.Pets

  @heal %{id: 10, effectType: 10, targetFlags: 2, dataBits00: 0x3F80_0000, dataBits01: 100}
  @shield %{@heal | id: 118, effectType: 118}
  @periodic_shield Map.merge(@shield, %{tickTime: 1_000, durationTime: 3_000})
  @absorb %{id: 29, effectType: 29, targetFlags: 2, dataBits01: 0x42C8_0000, durationTime: 3_000}

  defp fixed_roll(_, _), do: 100

  defp player(guid, faction \\ 167),
    do: %{guid: guid, type: :player, faction: faction, alive?: true, health: 80, max_health: 100}

  defp run(effect, caster, target) do
    targets = [%{unit: target, flags: 2, effects: []}]
    world = %{effect_id: fn -> 1 end, random: &fixed_roll/2}

    {[%{effects: effects}], actions, []} =
      Caster.run_effect(effect, %{id: 200_000}, caster, {targets, [], []}, world)

    {effects, actions}
  end

  test "friendly creatures receive health heals but not player shield restores or absorb auras" do
    caster = player(1)
    creature = %{player(2) | type: :creature}

    assert {[%{damage: %{adjusted_damage: 20, overkill_amount: 80}}], actions} =
             run(@heal, caster, creature)

    assert {:heal, 2, 20} in actions
    assert {:heal_threat, 1, 2, 20} in actions

    for effect <- [@shield, @periodic_shield, @absorb] do
      assert {[], []} = run(effect, caster, creature)
    end

    enemy = %{creature | faction: 166}
    assert {[], []} = run(@heal, caster, enemy)
  end

  test "eligible players keep health, shield and absorb support across factions" do
    caster = player(1)

    for faction <- [167, 166] do
      target = Map.merge(player(2, faction), %{shield: 20, max_shield: 50})

      assert {[_], heals} = run(@heal, caster, target)
      assert {:heal_threat, 1, 2, 20} in heals
      assert {[_], overheals} = run(@heal, caster, %{target | health: 100})
      refute Enum.any?(overheals, &match?({:heal_threat, _, _, _}, &1))

      assert {[_], shields} = run(@shield, caster, target)
      assert {:heal_shield, 2, 30} in shields
      assert {:heal_threat, 1, 2, 30} in shields

      assert {[_], [{:apply_aura, 2, %{periodic: %{kind: :heal_shield}} = aura}]} =
               run(@periodic_shield, caster, target)

      assert {:heal_shield, 2, 30} in Caster.periodic_tick(aura, target, random: &fixed_roll/2)

      assert {[_], absorbs} = run(@absorb, caster, target)
      assert Enum.any?(absorbs, &match?({:apply_aura, 2, %{absorb: 100}}, &1))
      assert {:heal_threat, 1, 2, 50} in absorbs
    end
  end

  @tag :no_client_data
  test "opposing teams, duel restrictions, and dead targets still reject all four effects" do
    caster = player(1)
    target = player(2, 166)

    for effect <- [@heal, @shield, @periodic_shield, @absorb] do
      assert {[], []} = run(effect, Map.put(caster, :pvp_team, 0), Map.put(target, :pvp_team, 1))
      assert {[], []} = run(effect, caster, Map.put(target, :duel_opponent, 1))
      assert {[], []} = run(effect, caster, Map.put(target, :duel_opponent, 3))
      assert {[], []} = run(effect, caster, %{target | alive?: false, health: 0})
    end
  end

  # A class pet (`:owner_guid`) as the zone hands it to its casts, of its owner's own faction.
  defp pet(guid, owner, own_faction \\ 166) do
    %{player(guid, own_faction) | type: :creature}
    |> Map.merge(%{owner_guid: owner.guid, properties: %{}})
    |> Pets.with_owner_power(Map.put(owner, :properties, %{}))
  end

  test "a pet heals whom its owner could heal" do
    owner = player(1, 166)
    pet = pet(9, owner)

    assert SupportEffects.healable?(owner, pet)
    assert SupportEffects.healable?(player(2, 166), pet)
    assert SupportEffects.healable?(player(2, 167), pet)
    assert SupportEffects.healable?(pet, pet)

    # Creatures keep the faction rule, and so does a creature with no owner.
    refute SupportEffects.healable?(%{player(3, 167) | type: :creature}, pet)
    refute SupportEffects.healable?(player(2, 167), %{player(3, 166) | type: :creature})

    # Duels: neither the owner's opponent nor somebody else's.
    refute SupportEffects.healable?(Map.put(player(2, 166), :duel_opponent, 1), pet)
    refute SupportEffects.healable?(Map.put(player(2, 166), :duel_opponent, 3), pet)
  end

  test "in a match a pet heals its owner's team, not the opponents nor their pets" do
    red = &Map.merge(player(&1, 391), %{pvp_team: 0, pvp_active: true})
    blue = &Map.merge(player(&1, 392), %{pvp_team: 1, pvp_active: true})
    pet = pet(9, red.(1))

    assert SupportEffects.healable?(red.(1), pet)
    assert SupportEffects.healable?(red.(2), pet)
    assert SupportEffects.healable?(pet, pet)
    refute SupportEffects.healable?(blue.(3), pet)
    refute SupportEffects.healable?(pet(10, blue.(3)), pet)
  end

  @tag :no_client_data
  test "creature-cast encounter auras are still listed without adding absorb pools" do
    creature = %{player(2) | type: :creature}

    assert {[_], [{:apply_aura, 2, %{periodic: %{kind: :heal_shield}}}]} =
             run(@periodic_shield, creature, creature)

    assert {[_], [{:to_all, :server_combat_log, _}, {:apply_aura, 2, aura}]} =
             run(@absorb, creature, creature)

    refute Map.has_key?(aura, :absorb)
  end
end
