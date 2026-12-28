defmodule BezgelorWorld.Spell.EmpoweringProbesT8Test do
  @moduledoc """
  GitHub #2588: Empowering Probes at its eighth tier, "additional damage from multi-hit works, but additional
  healing does not". Its tier text (Spell4 60427): "When your direct heal Multi-Hits, restore an additional ...
  health to the targeted ally". The buff it gives the Medic, "T4/T8 Buff" (83178), holds two Proc rows: 219620
  on a Multi-Hit (trigger 251) casting the extra damage 83180, and 219621 on a Multi-Heal (trigger 253, group
  248: the Medic's heals) casting the extra heal 83181 at the healed unit. The server lets only a list of rows
  listen to the Multi-Heal event, and 219621 was not on it.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Auras, Caster, PlayerProperties, Procs}

  @buff 83_178
  @heal_row 219_621
  @extra_heal 83_181
  # Flash (rank 1), one of the heals of group 248.
  @flash 41_926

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

  # The buff's lasting rows on the Medic, as the zone keeps them.
  defp passive_auras(unit) do
    {c, actions} =
      Caster.cast(Caster.new(), %{spell4_id: @buff, user_initiated: false, target_id: unit.guid}, unit, 0)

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

  test "a Multi-Heal of the Medic's heal casts the tier 8 extra heal at the ally healed" do
    unit = medic()
    auras = passive_auras(unit)
    assert Enum.any?(Map.values(auras), &(Map.get(&1, :effect_id) == @heal_row)), "the buff has no row 219621"
    ally = 0x2000_0002

    {_auras, _events, casts} =
      Procs.fire(auras, :dealt_multi_heal, unit.guid, ally, 0, source: %{spell4_id: @flash, root_spell4_id: @flash})

    assert [%{spell4_id: @extra_heal, target_id: ^ally}] =
             for({_, %{spell4_id: @extra_heal} = request} <- casts, do: request)
  end
end
