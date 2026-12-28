defmodule BezgelorWorld.Spell.RiveResetTest do
  @moduledoc """
  The Warrior's Rive (Spell4 88012's tooltip): "Menacing Strike has a 30% chance of reseting the cooldown of
  Rive". The Warrior's On Start passive (Spell4 46707) carries it as the Proc row 230417: trigger 6 (the holder
  cast a spell), spell group 730 (Menacing Strike), chance 0.3, held by condition 44229 (Rive on the action
  set, in combat). It casts "Rive - Reduce Cooldown" (88014): a ModifySpellCooldown on Spell4Base 63050
  (Rive), mode 3, and a 5 s buff. The server fired no trigger 6, so the reset never happened.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Prerequisite, Procs}

  @warrior_start 46_707
  @row 230_417
  @reset 88_014
  @rive 63_050
  @menacing_strike 61_053

  defp warrior(opts \\ []) do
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
      properties: PlayerProperties.base(1, 50),
      alive?: true,
      class: 1,
      vitals: %{},
      abilities: [],
      action_set: Keyword.get(opts, :action_set, [@rive]),
      in_combat?: Keyword.get(opts, :in_combat?, true),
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

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world(unit))
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  defp passive_auras(unit) do
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: @warrior_start, user_initiated: false}, unit, 0)
    {_c, actions} = run(c, actions, unit, actions)

    Enum.reduce(for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura), %{}, fn aura, acc ->
      {acc, _events} = Auras.add(acc, aura, 0)
      acc
    end)
  end

  defp resets(unit, source, roll) do
    auras = passive_auras(unit)
    assert Enum.any?(Map.values(auras), &(Map.get(&1, :effect_id) == @row)), "the passive has no row 230417"
    met? = fn prerequisite, _unit, _other -> Prerequisite.met?(prerequisite, unit) end

    {_auras, _events, casts} =
      Procs.fire(auras, :spell_used, unit.guid, unit.guid, 0,
        source: %{spell4_id: source, root_spell4_id: source},
        met?: met?,
        random: fn -> roll end
      )

    for {_, %{spell4_id: @reset}} = c <- casts, do: c
  end

  test "casting Menacing Strike can reset Rive" do
    assert [_] = resets(warrior(), @menacing_strike, 0.1)
  end

  test "with its 30% chance" do
    assert resets(warrior(), @menacing_strike, 0.5) == []
  end

  test "another spell does not" do
    assert resets(warrior(), 88_012, 0.1) == []
  end

  test "only with Rive on the action set, in combat" do
    assert resets(warrior(action_set: []), @menacing_strike, 0.1) == []
    assert resets(warrior(in_combat?: false), @menacing_strike, 0.1) == []
  end

  test "the reset clears Rive's running cooldown" do
    unit = warrior()
    caster = %{Caster.new() | cooldowns: %{88_012 => 8_000}}
    {c, actions} = Caster.cast(caster, %{spell4_id: @reset, user_initiated: false, target_id: unit.guid}, unit, 0)
    {c, _actions} = run(c, actions, unit, actions)
    assert Map.get(c.cooldowns, 88_012, 0) == 0
  end
end
