defmodule BezgelorWorld.Spell.TriageT8Test do
  @moduledoc """
  GitHub #2588: the Medic's Triage at its eighth tier "applies no reduced Focus cost buff". Its tier text
  (Spell4 60002's LAS tier) is "Gain an Efficiency for 4s", the one row (204080: UnitPropertyModifier 135, 4 s,
  aimed at the primary target) of "Triage - T8 Efficiency" (70662). No row of 60002 casts it; the one Proxy
  that does belongs to the deprecated "Triage - T4" (76734), which nothing casts.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Spell.{Caster, PlayerProperties}

  @triage_t8 60_002
  @triage_t7 60_001
  @efficiency 70_662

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
      # Focus for Triage's cost.
      vitals: %{15 => 1_000.0},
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

  defp run(c, [action | rest], unit, world, acc), do: run(c, rest, unit, world, acc ++ [action])

  defp auras_on_medic(spell4_id) do
    unit = medic()
    {c, actions} = Caster.cast(Caster.new(), %{spell4_id: spell4_id, user_initiated: true, target_id: unit.guid}, unit, 0)

    all = run(c, actions, unit, world(unit), [])
    for {:apply_aura, guid, %{spell4_id: id} = aura} <- all,
        guid == unit.guid,
        do: {id, aura}
  end

  test "at its eighth tier Triage gives the Medic the Efficiency" do
    efficiencies = for {@efficiency, aura} <- auras_on_medic(@triage_t8), do: aura
    assert efficiencies != []
    assert Enum.all?(efficiencies, &match?(%{type: 11, duration: 4_000, modifier: %{property: 135}}, &1))
  end

  test "below that tier it does not" do
    assert for({@efficiency, aura} <- auras_on_medic(@triage_t7), do: aura) == []
  end
end
