defmodule BezgelorWorld.Spell.AtomizeT4Test do
  @moduledoc """
  GitHub #2588: the Medic's Atomize at its fourth tier gets "no cooldown reduction from Multi-Hits". The tier
  text (Spell4 59809's LAS tier) is "While Atomize is on cooldown, Multi-Hits reduce its cooldown by
  $(eff=210247.data03msfAbs)s". 210247 is a row of "Atomize - Fluff" (54913), which the Medic's On Start casts
  on each Multi-Hit (row 130893): a ModifySpellCooldown on Spell4Base 25692 (Atomize), mode 2, -500 ms, held
  by the caster prerequisite 37363 (Spell233: Atomize's rank against Spell4 59809, rank 5). The server read
  that rank check for one other prerequisite only, so the row never applied.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @fluff 54_913
  @atomize 25_692

  defp medic do
    %{
      guid: 0x2000_0001,
      type: :player,
      entity_type: 20,
      position: {100.0, 0.0, 100.0},
      rotation: {0.0, 0.0, 0.0},
      hit_radius: 1.0,
      faction: 166,
      level: 50,
      health: 10_000,
      max_health: 10_000,
      shield: 0,
      max_shield: 0,
      properties: PlayerProperties.base(4, 50),
      alive?: true,
      class: 4,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: %{}
    }
  end

  defp world(unit) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn low, _high -> low end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(c, [], _unit, _world), do: c

  defp run(c, [{:schedule, delay, id} | rest], unit, world) do
    {c, more} = Caster.execute(c, id, unit, delay, world)
    run(c, rest ++ more, unit, world)
  end

  defp run(c, [_ | rest], unit, world), do: run(c, rest, unit, world)

  # Atomize's running cooldown (its rank 5, Spell4 59809) after one Multi-Hit's Fluff.
  defp after_multi_hit(rank) do
    unit = Map.put(medic(), :ability_tiers, %{@atomize => rank})
    caster = %{Caster.new() | cooldowns: %{59_809 => 8_000}}
    {c, actions} = Caster.cast(caster, %{spell4_id: @fluff, user_initiated: false, target_id: unit.guid}, unit, 0)
    run(c, actions, unit, world(unit)).cooldowns[59_809]
  end

  test "at its fourth tier a Multi-Hit takes half a second off Atomize's cooldown" do
    assert after_multi_hit(5) == 7_500
  end

  test "below that tier it does not" do
    assert after_multi_hit(4) == 8_000
  end
end
