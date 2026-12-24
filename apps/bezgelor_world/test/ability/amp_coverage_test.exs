defmodule BezgelorWorld.Ability.AmpCoverageTest do
  @moduledoc """
  How much of what the AMPs do the spell system can run: every Spell4Effects
  row of every AMP's augment spell, by the effect framework's own verdict
  (`Spell.EffectCoverage.outcome/1`).

  That verdict counts a Proc row (effectType 14) as handled once its aura is put on the player,
  whether or not anything ever sets the proc off. The last test checks that too: an AMP whose every
  Proc row listens to a trigger `Spell.Procs` never fires does nothing (#2590).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Amps, Store}
  alias BezgelorWorld.Spell.{EffectCoverage, Procs}

  # ModifySpell (0x37) and ModifySpellEffect (0x38) change numbers in other
  # spells' effect rows through Spell4Modification / Spell4EffectModification,
  # whose parameter enums nothing documents. 21 AMP rows use them.
  @modify [0x37, 0x38]

  defp rows do
    for class <- [1, 2, 3, 4, 5, 7],
        amp <- Amps.catalog(class),
        amp.spell4IdAugment > 0,
        row <- Store.get_spell4_effects(amp.spell4IdAugment),
        do: {amp, row}
  end

  test "most AMP effect rows are handled; the unhandled ones are named" do
    rows = rows()
    by_outcome = Enum.frequencies_by(rows, fn {_amp, row} -> EffectCoverage.outcome(row) end)
    total = length(rows)
    handled = Map.get(by_outcome, :handled, 0) + Map.get(by_outcome, :visual, 0)

    unhandled =
      for {_amp, row} <- rows, EffectCoverage.outcome(row) == :unhandled, reduce: %{} do
        acc -> Map.update(acc, Map.get(row, :effectType, 0), 1, &(&1 + 1))
      end

    IO.puts("AMP effect rows: #{total}, handled/visual #{handled}, unhandled by type #{inspect(unhandled)}")

    assert handled / total > 0.9
    # what is left: the modification effects, and little else
    modify = unhandled |> Map.take(@modify) |> Map.values() |> Enum.sum()
    assert modify >= 0
    assert (total - handled - modify) / total < 0.05
  end

  test "every class has AMPs that apply a lasting property modifier" do
    for class <- [1, 2, 3, 4, 5, 7] do
      assert Enum.any?(Amps.catalog(class), fn amp ->
               amp.spell4IdAugment > 0 and
                 Enum.any?(Store.get_spell4_effects(amp.spell4IdAugment), &(Map.get(&1, :effectType) == 0x0B))
             end)
    end
  end

  # AMPs whose augment spell has Proc rows and none of them can fire (`Procs.listens?/1`): their
  # trigger is not one the zone reports (Kill 1, CC Break 153, the shield state 154, ...) or a
  # listener gate leaves them out. By the AMP's own classId; 0 is the shared AMPs every class sees.
  # Build 16042. A fix that makes one fire takes it off this list; a change that silences one fails.
  @dead_procs %{
    0 => [173, 174, 181, 207, 261, 446, 513, 514, 530, 535, 913, 914, 915],
    4 => [654]
  }

  defp dead_procs do
    for class <- [1, 2, 3, 4, 5, 7],
        amp <- Amps.catalog(class),
        amp.spell4IdAugment > 0,
        procs = Enum.filter(Store.get_spell4_effects(amp.spell4IdAugment), &(Map.get(&1, :effectType) == 0x0E)),
        procs != [],
        not Enum.any?(procs, &Procs.listens?(listener(amp.spell4IdAugment, &1))),
        uniq: true,
        do: amp
  end

  # The proc aura as `Spell.AuraEffects` puts it on the unit, as far as the listener gates read it.
  defp listener(spell4_id, row),
    do: %{spell4_id: spell4_id, effect_id: row.id, proc: %{trigger: Map.get(row, :dataBits00, 0)}}

  # TankThreatTest checks the absorb and Blunder on both Taunt and Intimidate.
  test "both Engineer AMPs listen for a landed Taunt or Intimidate" do
    for id <- [515, 553] do
      {:ok, %{spell4IdAugment: spell}} = Amps.get(id)

      assert Enum.any?(Store.get_spell4_effects(spell), fn row ->
               row.effectType == 0x0E and Map.get(row, :dataBits00) == 182 and Procs.listens?(listener(spell, row))
             end)
    end
  end

  test "AMPs whose procs nothing sets off are exactly the known ones" do
    dead = dead_procs()
    found = dead |> Enum.group_by(& &1.classId, & &1.id) |> Map.new(fn {c, ids} -> {c, Enum.sort(ids)} end)

    for {class, amps} <- Enum.group_by(dead, & &1.classId) |> Enum.sort() do
      triggers =
        for amp <- amps,
            row <- Store.get_spell4_effects(amp.spell4IdAugment),
            Map.get(row, :effectType) == 0x0E,
            do: Map.get(row, :dataBits00, 0)

      IO.puts(
        "AMPs with dead procs, class #{class}: #{length(amps)} " <>
          "(triggers #{inspect(Enum.frequencies(triggers) |> Enum.sort())})"
      )
    end

    known = Map.new(@dead_procs, fn {c, ids} -> {c, Enum.sort(ids)} end)
    now_fire = for {c, ids} <- known, id <- ids, id not in Map.get(found, c, []), do: id
    newly_dead = for {c, ids} <- found, id <- ids, id not in Map.get(known, c, []), do: id

    assert newly_dead == [], "these AMPs' procs no longer fire: #{inspect(newly_dead)}"

    assert now_fire == [],
           "these AMPs' procs fire now, take them off @dead_procs: #{inspect(Enum.sort(now_fire))}; " <>
             "the list is now #{inspect(found)}"
  end
end
