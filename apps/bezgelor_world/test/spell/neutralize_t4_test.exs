defmodule BezgelorWorld.Spell.NeutralizeT4Test do
  @moduledoc """
  GitHub #2588 (the cross-class tier audit): the Stalker's Neutralize at its fourth tier reads "Punish resets
  the cost increase" (Spell4 59530's LAS tier). Each Neutralize puts "Stalker - Neutralize - Debuff" (58664)
  on the Stalker, a Suit Power cost increase that stacks. Its row 218741 is a Proc on trigger 10 (the holder
  cast a spell) filtered to Spell4Base 32336 (Punish), casting "Neutralize - Force Remove Cost" (59545,
  which removes 58664), held by the caster prerequisite 38941 (Spell233: Neutralize's rank against Spell4
  59530, rank 5). The server read that rank check for one other prerequisite only, and let trigger 10 set
  off one Esper proc only, so the reset never happened.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Prerequisite, Procs}

  @debuff 58_664
  @row 218_741
  @reset 59_545
  @neutralize 23_218
  @punish 48_584

  defp stalker(rank) do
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
      properties: PlayerProperties.base(5, 50),
      alive?: true,
      class: 5,
      vitals: %{},
      abilities: [],
      action_set: [],
      auras: %{},
      ability_tiers: %{@neutralize => rank}
    }
  end

  defp world(unit) do
    %{
      units_near: fn _position, _radius -> [unit] end,
      unit: fn guid -> if guid == unit.guid, do: unit end,
      random: fn _low, high -> high end,
      effect_id: fn -> System.unique_integer([:positive]) end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world(unit))
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  # The debuff's rows the Stalker keeps, as the zone keeps them.
  defp debuff_auras(unit) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @debuff, user_initiated: false, target_id: unit.guid}, unit, 0)

    {_c, actions} = run(c, actions, unit, actions)

    Enum.reduce(for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura), %{}, fn aura, acc ->
      {acc, _events} = Auras.add(acc, aura, 0)
      acc
    end)
  end

  defp has_row?(auras), do: Enum.any?(Map.values(auras), &(Map.get(&1, :effect_id) == @row))

  defp punish_casts(unit, auras) do
    met? = fn prerequisite, _unit, _other -> Prerequisite.met?(prerequisite, unit) end

    {_auras, _events, casts} =
      Procs.fire(auras, :spell_cast, unit.guid, unit.guid, 0,
        source: %{spell4_id: @punish, root_spell4_id: @punish},
        met?: met?
      )

    for {_, %{spell4_id: @reset}} = c <- casts, do: c
  end

  test "the rank check reads Neutralize's tier" do
    assert Prerequisite.met?(38_941, stalker(5))
    assert Prerequisite.met?(38_941, stalker(9))
    refute Prerequisite.met?(38_941, stalker(4))
  end

  test "at its fourth tier casting Punish removes the cost increase" do
    unit = stalker(5)
    auras = debuff_auras(unit)
    assert has_row?(auras), "the debuff carries no row 218741"
    assert [_] = punish_casts(unit, auras)
  end

  test "below that tier the debuff carries no reset" do
    unit = stalker(4)
    auras = debuff_auras(unit)
    refute has_row?(auras) and punish_casts(unit, auras) != []
  end

  test "another spell does not remove it" do
    unit = stalker(5)
    auras = debuff_auras(unit)
    met? = fn prerequisite, _unit, _other -> Prerequisite.met?(prerequisite, unit) end

    {_auras, _events, casts} =
      Procs.fire(auras, :spell_cast, unit.guid, unit.guid, 0,
        source: %{spell4_id: 59_530, root_spell4_id: 59_530},
        met?: met?
      )

    assert casts == []
  end
end
