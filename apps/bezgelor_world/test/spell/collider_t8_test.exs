defmodule BezgelorWorld.Spell.ColliderT8Test do
  @moduledoc """
  GitHub #2588: the Medic's Collider at its eighth tier puts the Ionized debuff on foes, "but it is never
  consumed by Gamma Rays or Quantum Cascade".

  Client data: the Medic's "On Start" passive (52081) has a Proc row (Spell4Effects 210174) on trigger 27,
  the holder's spell hit a target, filtered to spell group 82 (dataBits07 2, dataBits08 82: the Medic's abilities, Gamma Rays and Quantum Cascade among them), on the unit
  hit (target 12) when it holds the Ionized stacks (target condition 37342) and Collider is at that tier
  (holder condition 31689). It casts "Collider - T8 - Ionized - Stacks/Damage" (69440): 25% to 100% of
  Assault Power by the stack count, then the stacks' removal. The server read no trigger 27.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Procs}

  @medic_start 52_081
  @t8_row 210_174
  @ionized_damage 69_440
  @group 82
  # Gamma Rays' left line at its ninth rank (UI tier 8), one of the spells of group 82.
  @gamma_rays_line 52_437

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

  defp world do
    counter = :counters.new(1, [])

    %{
      units_near: fn _position, _radius -> [] end,
      unit: fn _guid -> nil end,
      random: fn _low, high -> high end,
      effect_id: fn ->
        :counters.add(counter, 1, 1)
        :counters.get(counter, 1)
      end
    }
  end

  defp run(c, [], _unit, acc), do: {c, acc}

  defp run(c, [{:schedule, delay, id} | rest], unit, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world())
    run(c, rest ++ more, unit, acc ++ more)
  end

  defp run(c, [_ | rest], unit, acc), do: run(c, rest, unit, acc)

  # The passive's lasting rows, as the zone keeps them.
  defp passive_auras(unit) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @medic_start, user_initiated: false}, unit, 0)

    {_c, actions} = run(c, actions, unit, actions)

    Enum.reduce(
      for({:apply_aura, guid, aura} <- actions, guid == unit.guid, do: aura),
      %{},
      fn aura, acc ->
        {acc, _events} = Auras.add(acc, aura, 0)
        acc
      end
    )
  end

  test "a hit of Gamma Rays casts Collider's tier 8 Ionized damage at the unit hit" do
    unit = medic()
    auras = passive_auras(unit)
    assert Enum.any?(Map.values(auras), &(Map.get(&1, :effect_id) == @t8_row)), "the passive has no row 210174"

    source = @gamma_rays_line
    assert BezgelorWorld.Spell.CooldownModifier.matches?(2, @group, source)
    foe = 0x4000_0001

    {_auras, _events, casts} =
      Procs.fire(auras, :spell_landed, unit.guid, foe, 0, source: %{spell4_id: source, root_spell4_id: source})

    assert [%{spell4_id: @ionized_damage, target_id: ^foe}] =
             for({_, %{spell4_id: @ionized_damage} = request} <- casts, do: request)
  end

  test "a hit of a spell outside group 82 does not" do
    unit = medic()
    auras = passive_auras(unit)

    {_auras, _events, casts} =
      Procs.fire(auras, :spell_landed, unit.guid, 0x4000_0001, 0, source: %{spell4_id: 60_115, root_spell4_id: 60_115})

    assert for({_, %{spell4_id: @ionized_damage}} = c <- casts, do: c) == []
  end

  test "the row's holder condition holds at Collider's eighth tier (rank 9) only" do
    alias BezgelorWorld.Spell.Prerequisite

    # Collider as the Medic slots it: Spell4Base 47793 ("Collider - Base", ranks 70953-70963).
    assert Prerequisite.met?(31_689, %{ability_tiers: %{47_793 => 9}})
    refute Prerequisite.met?(31_689, %{ability_tiers: %{47_793 => 8}})
  end
end
