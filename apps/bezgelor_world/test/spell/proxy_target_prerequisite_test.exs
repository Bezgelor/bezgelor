defmodule BezgelorWorld.Spell.ProxyTargetPrerequisiteTest do
  @moduledoc """
  A Proxy row's target prerequisite (`dataBits07`), checked with the caster as the other unit:
  Medic Fissure's row 180568 proxies the Devastator Probes detonation holder 70754 only onto a
  target carrying a Devastator Probe (Spell4Group 510) of the casting Medic (prerequisite 29942,
  type 130).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Caster

  @fissure 41_844
  @row 180_568
  @holder 70_754
  @probe 52_310

  @medic %{guid: 2, position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}

  defp proxied(target_auras) do
    {:ok, spell4} = BezgelorData.get_spell(@fissure)
    row = Enum.find(Store.get_spell4_effects(@fissure), &(&1.id == @row))

    target = %{
      guid: 1,
      position: {0.0, 0.0, 5.0},
      rotation: {0.0, 0.0, 0.0},
      aura_casters: target_auras
    }

    targets = [%{flags: row.targetFlags, unit: target, effects: []}]

    {_targets, _actions, proxies} = Caster.run_effect(row, spell4, @medic, {targets, [], []}, %{})
    for p <- proxies, do: p[:spell4_id]
  end

  test "the holder selects and consumes only the casting Medic's probe rank" do
    for {own, other, child} <- [{52_310, 52_313, 52_332}, {52_313, 52_310, 52_335}] do
      probes = [{own, @medic.guid}, {other, 99}]
      assert proxied(probes) == [@holder]
      target = %{@medic | guid: 1} |> Map.merge(%{auras: [own, other], aura_casters: probes})
      targets = [%{flags: 2, unit: target, effects: []}]
      {:ok, holder} = BezgelorData.get_spell(@holder)

      {_, _, proxies} =
        Enum.reduce(Store.get_spell4_effects(@holder), {targets, [], []}, fn row, acc ->
          Caster.run_effect(row, holder, @medic, acc)
        end)

      assert Enum.map(proxies, & &1.spell4_id) == [child]
      {:ok, spell} = BezgelorData.get_spell(child)
      remove = Enum.find(Store.get_spell4_effects(child), &(&1.effectType == 80))
      {_, actions, _} = Caster.run_effect(remove, spell, @medic, {targets, [], []})
      assert [{:remove_auras, 1, {:spell4_base, 25_667}, :removed, opts}] = actions
      assert opts[:caster_guid] == @medic.guid
    end
  end

  test "the row and its prerequisite are as the tables have them" do
    row = Enum.find(Store.get_spell4_effects(@fissure), &(&1.id == @row))
    assert %{effectType: 26, dataBits00: @holder, dataBits07: 29_942} = row
    assert 510 in Store.get_spell4_groups(@probe)
  end

  test "a target with a probe of this Medic gets the detonation holder" do
    assert proxied([{@probe, @medic.guid}]) == [@holder]
  end

  test "a target with no probe, or another Medic's, does not" do
    assert proxied([]) == []
    assert proxied([{@probe, 99}]) == []
  end
end
