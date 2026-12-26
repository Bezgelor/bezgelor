defmodule BezgelorWorld.Spell.UnitEffectsPureTest do
  @moduledoc """
  RavelSignal (0x51), SetBusy (0x6B), DespawnUnit (0x61), Disguise (0x1F) and
  FullScreenEffect (0x5F) on the real level 1-15 spells, through the effect
  dispatch (no zone): `Spell.UnitEffects`, `Spell.SupportEffects`, `Spell.AuraEffects`.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{Caster, EffectCoverage}

  @alchemist_spell 49_908
  @survivor_spell 46_773
  @terminal_spell 37_270
  @explosive_spell 7_782
  @ability_spell 34_448

  defp creature(guid), do: %{guid: guid, type: :creature, health: 100, max_health: 100, faction: 219}
  defp player, do: %{guid: 1, type: :player, health: 100, max_health: 100, faction: 167}

  # Run every row of `spell4_id` on a primary target (flag 2) and the caster (flag 1).
  defp run(spell4_id, target) do
    {:ok, spell4} = Store.get(:spells, spell4_id)
    caster = player()
    targets = [%{flags: 1, unit: caster, effects: []}, %{flags: 2, unit: target, effects: []}]

    spell4_id
    |> Store.get_spell4_effects()
    |> Enum.reduce({targets, [], []}, &Caster.run_effect(&1, spell4, caster, &2, %{}, %{}))
  end

  test "the Infected Alchemist's activate spell marks it busy and despawns it 900 ms later" do
    {targets, actions, _} = run(@alchemist_spell, creature(77))

    assert {:unit_activated, 1, 77} in actions
    assert {:set_busy, 77, true, 0} in actions
    assert {:despawn_unit, 77, 900} in actions
    # (nothing about the caster)
    refute Enum.any?(actions, &match?({:despawn_unit, 1, _}, &1))
    # (the row that takes the unit away is listed on it in the Go, SetBusy is not)
    assert [%{effects: []}, %{effects: [%{entry: %{effectType: 0x61}}]}] = targets
  end

  test "the Imprisoned Survivor's activate spell marks it busy and advances the quest" do
    {_, actions, _} = run(@survivor_spell, creature(88))

    assert {:set_busy, 88, true, 0} in actions
    assert {:quest_advance_step, 1, 3668, 1, 1} in actions
    refute Enum.any?(actions, &match?({:despawn_unit, _, _}, &1))
  end

  test "a player is never busy-marked or despawned" do
    {_, actions, _} = run(@alchemist_spell, player())
    refute Enum.any?(actions, &(elem(&1, 0) in [:set_busy, :despawn_unit]))
  end

  test "SetBusy with dataBits00 0 clears and a duration is passed on" do
    {:ok, spell4} = Store.get(:spells, @alchemist_spell)
    caster = player()
    targets = [%{flags: 2, unit: creature(5), effects: []}]

    {_, clear, _} =
      Caster.run_effect(
        %{effectType: 0x6B, targetFlags: 2, dataBits00: 0},
        spell4,
        caster,
        {targets, [], []}
      )

    assert clear == [{:set_busy, 5, false, 0}]

    {_, timed, _} =
      Caster.run_effect(
        %{effectType: 0x6B, targetFlags: 2, dataBits00: 1, durationTime: 10_000},
        spell4,
        caster,
        {targets, [], []}
      )

    assert timed == [{:set_busy, 5, true, 10_000}]
  end

  test "RavelSignal is listed in ServerSpellGo for the client and does nothing else (Mine Kit's spell, a Departures Terminal)" do
    # Mine Kit 6081 casts 7782 on the caster; its only row is a RavelSignal.
    assert [%{effectType: 81, targetFlags: 1}] = Store.get_spell4_effects(@explosive_spell)
    {targets, actions, proxies} = run(@explosive_spell, creature(9))

    assert [%{effects: [%{entry: %{effectType: 81}}]}, %{effects: []}] = targets
    assert actions == []
    assert proxies == []

    {[_caster, terminal], actions, _} = run(@terminal_spell, creature(10))
    assert {:unit_activated, 1, 10} in actions
    # (the Fluff row is on the caster, the signal on the terminal)
    assert Enum.any?(terminal.effects, &(&1.entry.effectType == 81))
  end

  test "the quest ability spell 34448 (Releasing Critters) lists its three signals and nothing is left unhandled" do
    for effect <- Store.get_spell4_effects(@ability_spell), do: assert(EffectCoverage.outcome(effect) != :unhandled)
  end

  test "no row of the five types is unhandled, and RavelSignal counts as client-only" do
    for type <- [0x51, 0x6B, 0x61, 0x1F, 0x5F] do
      rows = :spell4_effects |> Store.list() |> Enum.filter(&(Map.get(&1, :effectType) == type))
      assert rows != [], "no rows of type #{type}"

      for row <- rows do
        assert EffectCoverage.outcome(row) != :unhandled, "#{type} row #{inspect(row)} unhandled"
      end
    end

    assert EffectCoverage.outcome(%{effectType: 0x51}) == :visual
    assert EffectCoverage.outcome(%{effectType: 0x6B}) == :handled
    assert EffectCoverage.outcome(%{effectType: 0x61}) == :handled
    assert EffectCoverage.outcome(%{effectType: 0x5F, durationTime: 5000}) == :visual
    assert EffectCoverage.outcome(%{effectType: 0x1F, flags: 2}) == :visual
  end
end
