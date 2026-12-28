defmodule BezgelorWorld.LevelScalingTest do
  @moduledoc """
  Level scaling (rally, mentoring): a player scaled down to an effective level
  gets that level's base properties, its items count at most at that level, and
  the damage formulas use it (`BezgelorWorld.LevelScaling`).
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.ItemProperties
  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.Spell.{DamageCalculator, PlayerProperties}

  # The level-2 Warrior starter chest of item_properties_test.exs.
  @chest 81359

  describe "LevelScaling.level/1" do
    test "a scaled player plays at its effective level" do
      assert LevelScaling.level(%{character: %{level: 50}, effective_level: 10}) == 10
      assert LevelScaling.effective_level(%{character: %{level: 50}, effective_level: 10}) == 10
    end

    test "without one, or with one at or above its own level, it plays at its own level" do
      for info <- [
            %{character: %{level: 50}},
            %{character: %{level: 50}, effective_level: nil},
            %{character: %{level: 20}, effective_level: 20},
            %{character: %{level: 20}, effective_level: 35}
          ] do
        assert LevelScaling.level(info) == info.character.level
        assert LevelScaling.effective_level(info) == nil
      end
    end

    test "normalize keeps only a level below the player's own" do
      assert LevelScaling.normalize(10, 50) == 10
      assert LevelScaling.normalize(0, 50) == nil
      assert LevelScaling.normalize(50, 50) == nil
      assert LevelScaling.normalize(60, 50) == nil
    end
  end

  describe "properties" do
    test "a level 50 player scaled to 10 has the base properties of level 10" do
      for class <- [1, 2, 3, 4, 5, 7] do
        assert PlayerProperties.for_character(%{class: class, level: 50}, [], 10) ==
                 PlayerProperties.base(class, 10)
      end
    end

    test "without a level the character's own level counts, as before" do
      assert PlayerProperties.for_character(%{class: 1, level: 50}, []) ==
               PlayerProperties.base(1, 50)
    end

    test "items count at most at the effective level" do
      uncapped = ItemProperties.properties(@chest)
      assert map_size(uncapped) > 0

      # At or above its own power level an item is unchanged.
      assert ItemProperties.properties(@chest, nil, 50) == uncapped
      assert ItemProperties.sum([@chest], 50) == ItemProperties.sum([@chest])

      # Below it the item counts less (its max health, property 7).
      capped = ItemProperties.properties(@chest, nil, 1)
      assert capped[7] < uncapped[7]
    end
  end

  describe "shield" do
    test "the shield keeps its fraction of the new maximum and the client is told" do
      alias BezgelorWorld.Zone.PlayerResources

      # Scaled down: 1000 of 2000 before, maximum now 400 (ShieldCapacityMax, property 41).
      info = %{properties: %{41 => 400.0}, shield: 1000}
      {info, [{:to_all, :server_entity_stat_update_integer, _}]} =
        PlayerResources.rescale_shield(info, 7, 1000, 2000)

      assert info.shield == 200
      assert PlayerResources.shield(info) == 200

      # Back up: full stays full.
      info = %{properties: %{41 => 2000.0}, shield: 400}
      {info, _} = PlayerResources.rescale_shield(info, 7, 400, 400)
      assert info.shield == 2000
    end
  end

  describe "damage" do
    # A Damage (8) effect scaled by the caster's level only (parameter type 10).
    @per_level_effect %{
      effectType: 8,
      damageType: 1,
      dataBits00: 1_065_353_216,
      dataBits01: 0,
      parameterType00: 10,
      parameterValue00: 20.0
    }

    test "a scaled attacker hits as one of its effective level" do
      victim = %{level: 10, health: 1_000, max_health: 1_000, shield: 0, properties: %{}}
      at_10 = %{level: 10, properties: %{}}
      at_50 = %{level: 50, properties: %{}}
      scaled = Map.put(at_50, :combat_level, 10)

      assert DamageCalculator.base_damage(scaled, victim, @per_level_effect) ==
               DamageCalculator.base_damage(at_10, victim, @per_level_effect)

      assert DamageCalculator.base_damage(at_50, victim, @per_level_effect) >
               DamageCalculator.base_damage(at_10, victim, @per_level_effect)
    end
  end
  describe "rally" do
    # Stormtalon's Lair (world 382), a level 20 dungeon.
    @stormtalon 382

    test "a rallied normal run scales to the instance's level" do
      assert LevelScaling.rally_level(%{rally: true, difficulty: 0}, @stormtalon) == 20
    end

    test "no rally, veteran or the open world: no scaling" do
      assert LevelScaling.rally_level(%{rally: false, difficulty: 0}, @stormtalon) == nil
      assert LevelScaling.rally_level(%{rally: true, difficulty: 1}, @stormtalon) == nil
      assert LevelScaling.rally_level(nil, @stormtalon) == nil
    end

    test "the Group Finder rallies normal dungeons and adventures only" do
      assert LevelScaling.group_finder_rally?(:dungeon, 0)
      assert LevelScaling.group_finder_rally?(:adventure, 0)
      refute LevelScaling.group_finder_rally?(:dungeon, 1)
      refute LevelScaling.group_finder_rally?(:expedition, 0)
      refute LevelScaling.group_finder_rally?(:raid, 0)
    end

    test "every normal expedition is rallied, at its own level; veteran, other kinds and one without a level are not" do
      for {world, level} <- [{3180, 6}, {1319, 14}, {1232, 20}, {3404, 23}, {1627, 28}, {2149, 32}, {2188, 34}, {2183, 42}] do
        assert LevelScaling.expedition_rally?(:expedition, 0, world)
        refute LevelScaling.expedition_rally?(:expedition, 1, world)
        assert LevelScaling.rally_level(%{rally: true, difficulty: 0}, world) == level
      end

      refute LevelScaling.expedition_rally?(:dungeon, 0, @stormtalon)
      # The Protostar SuperMall, an expedition by kind: it boosts to 50 instead (`boost_level/2`).
      refute LevelScaling.expedition_rally?(:expedition, 0, 3094)
    end
  end
end
