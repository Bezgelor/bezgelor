defmodule BezgelorWorld.Spell.LevelDifferenceTest do
  @moduledoc """
  A hit between a player's side and a creature is worth 5 % more or less for each level between them, 25 % at most
  (`DamageCalculator.level_factor/2`), counted once.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Scripts.BossKit
  alias BezgelorWorld.Spell.{Caster, DamageCalculator}
  alias BezgelorWorld.Zone.{Mounts, Pets}

  # A Damage row (type 8) of 1,000 whatever the caster's level (dataBits01, multiplier 1.0), aimed at one unit.
  @hit %{
    id: 1,
    spellId: 1,
    targetFlags: 4,
    effectType: 8,
    damageType: 0,
    dataBits00: 0x3F80_0000,
    dataBits01: 1_000
  }
  # Half the target's maximum health.
  @share %{@hit | dataBits01: 0} |> Map.merge(%{parameterType00: 7, parameterValue00: 0.5})

  @unit %{health: 10_000, max_health: 10_000, shield: 0, max_shield: 0, properties: %{}}

  defp player(level, extra \\ %{}),
    do:
      Map.merge(@unit, Map.merge(%{guid: 1, type: :player, entity_type: 20, level: level}, extra))

  defp creature(level, extra \\ %{}),
    do:
      Map.merge(
        @unit,
        Map.merge(%{guid: 2, type: :creature, entity_type: 0, level: level}, extra)
      )

  defp pet(level, extra \\ %{}), do: creature(level, Map.merge(%{guid: 3, owner_guid: 1}, extra))

  # The spread at 100 %, every chance roll failed.
  defp fixed do
    fn
      95, 103 -> 100
      1, 10_000 -> 9_999
    end
  end

  defp raw(attacker, victim, effect \\ @hit, opts \\ []) do
    {:hit, d} = DamageCalculator.calculate(attacker, victim, effect, [random: fixed()] ++ opts)
    d.raw_damage
  end

  describe "level_factor/2" do
    @describetag :no_client_data

    test "5 % a level for a player's hit on a creature, 25 % at most" do
      for {gap, factor} <- [
            {-20, 0.75},
            {-6, 0.75},
            {-5, 0.75},
            {-2, 0.9},
            {-1, 0.95},
            {0, 1.0},
            {1, 1.05},
            {3, 1.15},
            {5, 1.25},
            {6, 1.25},
            {40, 1.25}
          ] do
        assert_in_delta DamageCalculator.level_factor(player(45), creature(45 - gap)),
                        factor,
                        1.0e-9
      end
    end

    test "the same for a creature's hit on a player" do
      for {gap, factor} <- [{-10, 0.75}, {-2, 0.9}, {0, 1.0}, {2, 1.1}, {10, 1.25}] do
        assert_in_delta DamageCalculator.level_factor(creature(20 + gap), player(20)),
                        factor,
                        1.0e-9
      end
    end

    test "a scaled player counts at its effective level" do
      assert DamageCalculator.level_factor(player(50, %{combat_level: 20}), creature(20)) == 1.0
      assert DamageCalculator.level_factor(creature(20), player(50, %{combat_level: 20})) == 1.0
      assert DamageCalculator.level_factor(player(20, %{combat_level: nil}), creature(20)) == 1.0
    end

    test "a player's pet is on its owner's side, at its owner's level when it carries one" do
      assert_in_delta DamageCalculator.level_factor(pet(20), creature(22)), 0.9, 1.0e-9
      assert_in_delta DamageCalculator.level_factor(creature(22), pet(20)), 1.1, 1.0e-9
      assert DamageCalculator.level_factor(pet(50, %{owner_level: 20}), creature(20)) == 1.0
    end

    test "the pilot of a fighting vehicle counts at the vehicle's level" do
      tank = %{health: 1, max_health: 1, level: 46, creature_id: 0}
      pilot = Mounts.as_fighter(player(50, %{combat_level: 20}), tank)
      assert_in_delta DamageCalculator.level_factor(pilot, creature(47)), 0.95, 1.0e-9
    end

    test "none between players and their pets, between creatures, or with a level unknown" do
      assert DamageCalculator.level_factor(player(50), player(40)) == 1.0
      assert DamageCalculator.level_factor(pet(50), player(40)) == 1.0
      assert DamageCalculator.level_factor(player(50), pet(40)) == 1.0
      assert DamageCalculator.level_factor(creature(50), creature(40)) == 1.0
      assert DamageCalculator.level_factor(Map.delete(player(50), :level), creature(40)) == 1.0
      assert DamageCalculator.level_factor(player(50), %{creature(40) | level: nil}) == 1.0
    end
  end

  describe "calculate/4" do
    test "counts it once, on the base, so the whole hit follows" do
      assert raw(player(20), creature(20)) == 1_000
      assert raw(player(20), creature(22)) == 900
      assert raw(player(20), creature(18)) == 1_100
      assert raw(creature(22), player(20)) == 1_100
      assert raw(creature(22), creature(20)) == 1_000

      hit = fn level ->
        {:hit, d} = DamageCalculator.calculate(player(20), creature(level), @hit, random: fixed())
        d.adjusted_damage
      end

      assert_in_delta hit.(22) / hit.(20), 0.9, 0.002
    end

    test "a Multi-Hit is a share of the hit and carries it once" do
      always = player(20, %{properties: %{154 => 1.0, 112 => 0.5}})

      # (the deflect roll is out of the way, so that every chance roll left may succeed)
      random = fn
        95, 103 -> 100
        1, 10_000 -> 1
      end

      multi = fn level ->
        {:hit, d} =
          DamageCalculator.calculate(always, creature(level), @hit,
            random: random,
            no_deflect: true
          )

        d.multi_hit.raw_damage
      end

      assert_in_delta multi.(22) / multi.(20), 0.9, 0.002
    end

    test "a missile has it from launch: the impact adds none" do
      # The Stalker's Razor Disk (Spell4 39269), launched and landed as the zone does it.
      {:ok, missile} = Store.get(:spell4_effects, 85_696)
      {:ok, spell} = Store.get(:spells, 39_269)

      stalker =
        player(20, %{
          class: 5,
          faction: 166,
          alive?: true,
          position: {0.0, 0.0, 0.0},
          properties: %{35 => 10_000.0}
        })

      landed = fn level ->
        victim =
          creature(level, %{
            faction: 171,
            alive?: true,
            position: {15.0, 0.0, 0.0},
            personal_damage_modifiers: []
          })

        target = %{unit: victim, flags: missile.targetFlags, effects: []}
        world = %{effect_id: fn -> 1 end, random: fixed()}

        assert {_, [{:impact, _travel, 2, [{:resolve_hit, 2, hit}], _}], []} =
                 Caster.run_effect(missile, spell, stalker, {[target], [], []}, world)

        assert [amount] =
                 for(
                   {:damage, 2, amount, _} <- Caster.resolve_hit(victim, hit, now: 0),
                   do: amount
                 )

        amount
      end

      assert_in_delta landed.(22) / landed.(20), 0.9, 0.003
    end

    test "a share of the target's health: from a player's side, not from a creature" do
      assert raw(player(46), creature(46), @share) == 5_000
      assert raw(player(46), creature(47), @share) == 4_750
      assert raw(creature(25), player(20), @share) == 5_000
      assert raw(creature(20), player(25), @share) == 5_000
    end

    test "a share of the target's health and shield is one of its health; one beside a stat is an ordinary hit" do
      shielded = %{shield: 4_000, max_shield: 4_000}
      both = Map.merge(@share, %{parameterType01: 15, parameterValue01: 0.5})
      assert raw(creature(25), player(20, shielded), both) == 7_000
      assert raw(player(46), creature(47, shielded), both) == 6_650

      # (Assault Power, a player's: 0.25 of the rating)
      mixed = Map.merge(@share, %{parameterType01: 12, parameterValue01: 1.0})
      at = &raw(creature(&1, %{properties: %{35 => 4_000.0}}), player(20), mixed)
      assert_in_delta at.(25) / at.(20), 1.25, 0.2
      assert at.(25) > 1.2 * at.(20)

      # (a share of the shield alone follows the levels)
      shield = %{@share | parameterType00: 15}
      assert raw(creature(22), player(20, shielded), shield) == 2_200
    end

    test "not for a gathering tool's pulse, nor for a heal" do
      assert raw(player(50), creature(10), @hit, exact: true) == 1_000
      heal = %{@hit | effectType: 10}

      assert DamageCalculator.heal(player(50), player(10), heal, random: fixed(), crit: false).raw_damage ==
               1_000

      assert DamageCalculator.heal(pet(50), creature(10), heal, random: fixed(), crit: false).raw_damage ==
               1_000
    end
  end

  test "each tick of damage over time counts it once, at the caster's level of the cast" do
    tick = fn level ->
      victim =
        creature(level, %{
          alive?: true,
          position: {0.0, 0.0, 0.0},
          faction: 281,
          cc_states: [],
          properties: %{101 => 0.0}
        })

      effect = Map.merge(@hit, %{tickTime: 1_000, durationTime: 5_000})

      aura = %{
        effect_unique_id: 1,
        caster_guid: 1,
        periodic: %{effect: effect, spell4: %{id: 1}, caster: player(20)}
      }

      actions = Caster.periodic_tick(aura, victim, random: fixed())

      Enum.find_value(actions, fn
        {:damage, 2, amount, _} -> amount
        _ -> nil
      end)
    end

    assert_in_delta tick.(22) / tick.(20), 0.9, 0.002
  end

  describe "a pet's owner's level (Zone.Pets.with_owner_side/2)" do
    @describetag :no_client_data

    defp side(pet, info),
      do: Pets.with_owner_side(pet, %{1 => Map.merge(%{pets: %{3 => %{owner: 1}}}, info)})

    test "a class pet fights at its owner's effective level" do
      assert side(pet(50), %{character: %{level: 50}, effective_level: 20}).owner_level == 20
      assert side(pet(49), %{character: %{level: 50}}).owner_level == 50
    end

    test "a quest's companion and an unknown owner's level leave the pet its own" do
      companion = %{character: %{level: 50}, pets: %{3 => %{owner: 1, companion: 7}}}
      assert side(pet(20), companion)[:owner_level] == nil
      assert side(pet(20), %{character: %{}})[:owner_level] == nil
    end
  end

  describe "a boss script's own hit (BossKit.hurt_list/4)" do
    defp hurt(player_level, info \\ %{}) do
      boss = %{entity: %{creature_id: 0, level: 50, properties: %{35 => 4_000.0}}}
      info = Map.merge(%{properties: %{}, character: %{level: player_level}}, info)

      ctx =
        struct(BezgelorWorld.Script.Context,
          owner: 2,
          z: %{zone_creatures: %{creatures: %{2 => boss}}, player_info: %{1 => info}}
        )

      [{:hurt, 1, amount, :self}] = BossKit.hurt_list(ctx, [%{guid: 1, level: player_level}], 1.0)
      amount
    end

    test "counts the levels as an ordinary hit does" do
      assert_in_delta hurt(48) / hurt(50), 1.1, 0.002
      assert_in_delta hurt(40) / hurt(50), 1.25, 0.002
      assert hurt(20, %{boost: true}) == hurt(50)
    end
  end
end
