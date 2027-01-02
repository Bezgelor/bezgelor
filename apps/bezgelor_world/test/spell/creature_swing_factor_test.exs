defmodule BezgelorWorld.Spell.CreatureSwingFactorTest do
  @moduledoc """
  An ordinary creature of the open world swings harder from level 6 on (`DamageCalculator.swing_scaled/4`): only its
  auto-attack, only at a player.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.DamageCalculator
  alias BezgelorWorld.Zone.CreatureCombat

  # Risen Darkspur Raider of Algoroc, an ordinary creature; the world 51 and Stormtalon's Lair.
  @creature_id 37_316
  @open 51
  @dungeon 382

  # (The first test runs without the client's tables too, so it doesn't read the creature.)
  setup context do
    if context[:no_client_data], do: :ok, else: {:ok, swing: swing()}
  end

  defp swing do
    [swing | _] = CreatureCombat.auto_attacks(@creature_id, nil)
    {:ok, row} = Store.get_creature_full(@creature_id)
    assert row.creature2DifficultyId in 1..5
    %{id: 1, spellId: swing, effectType: 8}
  end

  defp creature(level, more \\ %{}), do: Map.merge(%{type: :creature, entity_type: 0, creature_id: @creature_id, level: level}, more)
  defp player(world), do: %{type: :player, entity_type: 20, level: 10, world_id: world}

  @tag :no_client_data
  test "none up to level 5, the whole of it from 10 on" do
    factors = for level <- [1, 5, 6, 7, 8, 9, 10, 50], do: Float.round(DamageCalculator.swing_factor(level), 2)
    assert factors == [1.0, 1.0, 1.1, 1.2, 1.3, 1.4, 1.5, 1.5]
  end

  test "its swing at a player in the open world", %{swing: swing} do
    assert DamageCalculator.swing_scaled(100, creature(10), player(@open), swing) == 150
    assert DamageCalculator.swing_scaled(100, creature(6), player(@open), swing) == 110
    assert DamageCalculator.swing_scaled(100, creature(5), player(@open), swing) == 100
  end

  # The Monolith Mauler of Gates of Fire (7664, 8054) as it is placed: its Creature2 row names no model info, so its swing
  # is that of the model it is drawn with.
  @no_model 48_892

  test "the swing of a creature without a model info, by the model it is drawn with" do
    {:ok, %{model_info_id: 0} = row} = Store.get(:creatures, @no_model)
    display = Store.display_info_for_group(row.display_group_id)
    swing = fought_with(@no_model, display)
    mauler = &creature(&1, %{creature_id: @no_model, display_info: display})
    effect = %{id: 1, spellId: swing, effectType: 8}

    assert DamageCalculator.swing_scaled(100, mauler.(45), player(@open), effect) == 150
    assert DamageCalculator.swing_scaled(100, mauler.(8), player(@open), effect) == 130

    # Not its abilities (Gorge), nor below level 6, nor in an instance.
    assert DamageCalculator.swing_scaled(100, mauler.(45), player(@open), %{effect | spellId: 57_675}) == 100
    assert DamageCalculator.swing_scaled(100, mauler.(5), player(@open), effect) == 100
    assert DamageCalculator.swing_scaled(100, mauler.(45), player(@dungeon), effect) == 100
  end

  # The swing it enters a fight with, hostile to both sides (faction 978), whatever the rule under test reads.
  defp fought_with(id, display) do
    entity = %Entity{guid: 1, type: :creature, creature_id: id, display_info: display, level: 45, position: {0.0, 0.0, 0.0}}

    c = %{
      entity: entity,
      ai: AI.enter_combat(AI.new({0.0, 0.0, 0.0}, wander_enabled: false), 10),
      spawn_def: %{faction1: 978, faction2: 978, entity_type: 0}
    }

    [swing | _] = CreatureCombat.entered_combat(c, {0.0, 0.0, 0.0}).profile.attacks
    swing
  end

  test "not its abilities, a pet's swing, one at another creature, a group creature's, or in an instance", %{swing: swing} do
    same = fn attacker, victim, effect -> DamageCalculator.swing_scaled(100, attacker, victim, effect) == 100 end

    assert same.(creature(50), player(@open), %{swing | spellId: 1})
    assert same.(creature(50, %{owner_guid: 0x2000_0001}), player(@open), swing)
    assert same.(creature(50), creature(50), swing)
    assert same.(creature(50), player(@dungeon), swing)

    # Stormtalon, a dungeon's boss, wherever it is met.
    [boss_swing | _] = CreatureCombat.auto_attacks(17_163, nil)
    assert same.(creature(50, %{creature_id: 17_163}), player(@open), %{swing | spellId: boss_swing})
  end
end
