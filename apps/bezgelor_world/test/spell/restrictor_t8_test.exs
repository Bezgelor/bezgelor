defmodule BezgelorWorld.Spell.RestrictorT8Test do
  @moduledoc """
  GitHub #2588: the Medic's Restrictor at its eighth tier "grants no deflection buff". Its tier text (Spell4
  60010's LAS tier) is "Grants a Defense for 4s. Defense: Increases Deflect Chance by ...". 60010's row
  179953, aimed at the caster, proxies "Restrictor - T8" (70663), whose one row (179829, UnitPropertyModifier
  101, 4 s) is aimed at the proxied cast's primary target. Cast with no target, it landed on no one.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @restrictor_t8 60_010
  @restrictor_t7 60_009
  @defense 70_663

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
      auras: []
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

  defp run(_c, [], _unit, _world, acc), do: acc

  # (a queued timer holds the moment it fires, not its delay: the field Restrictor leaves behind ends by the clock)
  defp run(c, [{:schedule, at, id} | rest], unit, world, acc) do
    {c, more} = Caster.execute(c, id, unit, at, world)

    timers =
      Enum.map(more, fn
        {:schedule, delay, id} -> {:schedule, at + delay, id}
        action -> action
      end)

    run(c, rest ++ timers, unit, world, acc ++ more)
  end

  defp run(c, [action | rest], unit, world, acc), do: run(c, rest, unit, world, acc ++ [action])

  defp auras_on_medic(spell4_id) do
    unit = medic()
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: true}, unit, 0)

    for {:apply_aura, guid, %{spell4_id: id} = aura} <- run(c, actions, unit, world(unit), []),
        guid == unit.guid,
        do: {id, aura}
  end

  test "at its eighth tier Restrictor gives the Medic the Deflect Defense" do
    defenses = for {@defense, aura} <- auras_on_medic(@restrictor_t8), do: aura
    assert defenses != []
    assert Enum.all?(defenses, &match?(%{type: 11, duration: 4_000, modifier: %{property: 101}}, &1))
  end

  test "below that tier it does not" do
    assert for({@defense, aura} <- auras_on_medic(@restrictor_t7), do: aura) == []
  end
end
