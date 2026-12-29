defmodule BezgelorWorld.Spell.MendingProbesT8Test do
  @moduledoc """
  GitHub #2588: Mending Probes at its eighth tier "does prevent death, but doesn't explode the probes". The tier
  text (Spell4 60169): "Detonate triggers upon taking damage that would normally cause death". The HoT's death
  row (180618) casts "Mending Probes - T8 Proxy" (79535) at its holder; 79535's two Proxy rows (209364,
  209365), aimed at its primary target, cast "Recently Saved" (77637) and the detonation 60225 (a heal and the
  HoT's removal). Saved on the Medic who cast the probes, the primary target was the caster, and the proxies
  went out with no target: the detonation healed no one.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @t8_proxy 79_535
  @detonate 60_225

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

  defp run(_c, [], _unit, _world, acc), do: acc

  defp run(c, [{:schedule, delay, id} | rest], unit, world, acc) do
    {c, more} = Caster.execute(c, id, unit, delay, world)
    run(c, rest ++ more, unit, world, acc ++ more)
  end

  defp run(c, [{:delayed_cast, _delay, request} | rest], unit, world, acc) do
    {c, more} = Caster.cast(c, Map.put(request, :user_initiated, false), unit, 0)
    run(c, rest ++ more, unit, world, acc ++ more)
  end

  defp run(c, [action | rest], unit, world, acc), do: run(c, rest, unit, world, acc ++ [action])

  test "saved on the Medic, the tier 8 proxy detonates the probes on the Medic" do
    unit = %{medic() | health: 3_000}
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: @t8_proxy, user_initiated: false, target_id: unit.guid}, unit, 0)
    all = run(c, actions, unit, world(unit), actions)

    assert @detonate in for({:spell_success, id, _hit} <- all, do: id)
    assert Enum.any?(all, &match?({:heal, guid, _} when guid == unit.guid, &1))
  end
end
