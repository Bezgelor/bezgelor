defmodule BezgelorWorld.Spell.ParameterlessDamageTest do
  @moduledoc """
  A creature's damage row with nothing to compute from hits as its auto-attack times 1.5.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.PlayerProperties

  @pos {100.0, 0.0, 100.0}
  @yaw 1.5
  @warrior 1

  defp player(level, extra) do
    Map.merge(
      %{
        guid: 0x2000_0001,
        type: :player,
        entity_type: 20,
        class: @warrior,
        race: 1,
        sex: 0,
        position: @pos,
        rotation: {@yaw, 0.0, 0.0},
        hit_radius: 1.0,
        faction: 166,
        level: level,
        health: 1_000,
        max_health: 5_000,
        shield: 0,
        max_shield: 0,
        properties: PlayerProperties.base(@warrior, level) |> Map.put(35, 300.0),
        alive?: true,
        vitals: %{},
        auras: [],
        abilities: [],
        action_set: []
      },
      extra
    )
  end

  defp creature(n, position) do
    %{
      guid: 0x4000_0000 + n,
      type: :creature,
      entity_type: 0,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 171,
      level: 24,
      health: 1_000_000,
      max_health: 1_000_000,
      shield: 0,
      max_shield: 0,
      properties: %{},
      alive?: true
    }
  end

  describe "a creature's damage row with nothing to compute from" do
    alias BezgelorWorld.Spell.DamageCalculator

    # No parameter, a zero multiplier and base: 0 whatever the caster's stats.
    @parameterless %{effectType: 8, damageType: 0, dataBits00: 0, dataBits01: 0}

    test "hits as hard as the creature's auto-attack times 1.5; a player's still deals 0" do
      yeti =
        Map.merge(creature(1, @pos), %{
          creature_id: 51_126,
          level: 3,
          properties: BezgelorWorld.CreatureProperties.properties(51_126, 3)
        })

      me = player(24, %{})
      fixed = fn _low, high -> high - 1 end

      attack = DamageCalculator.auto_attack_damage(yeti, me)
      assert attack > 0
      # (from far below the player's level: `DamageCalculator.level_factor/2`)
      expected = round(attack * 0.75)

      assert {:hit, %{raw_damage: ^expected}} =
               DamageCalculator.calculate(yeti, me, @parameterless, random: fixed)

      assert {:hit, %{raw_damage: 0}} =
               DamageCalculator.calculate(me, yeti, @parameterless, random: fixed)
    end
  end
end
