defmodule BezgelorWorld.ClassKit do
  @moduledoc """
  What a level 50 character of each class can have: its abilities (SpellLevel, at tier index 1 and at the highest) and
  the AMPs of its class, and how much of it the spell system runs.

  The verdict is `Spell.EffectCoverage.outcome/1` on every effect row the spell leads to (`closure/1`: its proxies,
  procs, thresholds and designed links). A spell **acts** when at least one of these rows does something itself; rows
  that only start another spell do not count, the started spell's rows do. It is **complete** when no row is left out.
  A handled row is not a promise that its number is right: the tooltips are checked elsewhere.

  `report/0` is the figure published as `docs/community/test-reports/class-kits.json`
  (`test/ability/class_kit_coverage_test.exs` writes and checks it); `test/combat/class_kits_50_test.exs` casts the same
  kit in a zone.
  """

  alias BezgelorData.{Abilities, Amps, Store}
  alias BezgelorWorld.Spell.EffectCoverage

  @classes [
    {1, "Warrior"},
    {2, "Engineer"},
    {3, "Esper"},
    {4, "Medic"},
    {5, "Stalker"},
    {7, "Spellslinger"}
  ]
  @level 50

  # Prerequisite type 227 (EldanAugmentation): the ability comes with an AMP.
  @amp_gate_type 227

  # Rows that only start another spell: Proc, ProxyLinearAE, ProxyChannel, Proxy, ProxyChannelVariableTime,
  # ProxyRandomExclusive and PetCastSpell.
  @carriers [0x0E, 0x13, 0x19, 0x1A, 0x5E, 0x60, 0x6F]

  @type ability :: %{
          base: pos_integer(),
          level: pos_integer(),
          gate: :none | :matrix | {:amp, pos_integer()},
          tiers: [pos_integer()]
        }

  @doc "`{class id, name}` of the six classes."
  @spec classes() :: [{pos_integer(), String.t()}]
  def classes, do: @classes

  @doc """
  The class's abilities in the order of their level. `gate` says what gives one besides the level: nothing, an AMP, or
  the Primal Matrix (the two of level 50). `tiers` are tier index 1 and the highest.
  """
  @spec abilities(pos_integer()) :: [ability()]
  def abilities(class) do
    for entry <- Store.get_class_spell_levels(class),
        entry.characterLevel <= @level,
        {:ok, spell4} <- [Store.get(:spells, entry.spell4Id)],
        uniq: true do
      {spell4.base_spell_id, entry}
    end
    |> Enum.uniq_by(&elem(&1, 0))
    |> Enum.map(fn {base, entry} ->
      %{
        base: base,
        level: entry.characterLevel,
        gate: gate(entry.prerequisiteId),
        tiers: Enum.uniq([1, Abilities.max_tier(base)])
      }
    end)
  end

  defp gate(id) when id in [0, nil], do: :none

  defp gate(id) do
    case Store.get_prerequisite(id) do
      {:ok, %{prerequisiteTypeId0: @amp_gate_type, objectId0: amp}} -> {:amp, amp}
      _ -> :matrix
    end
  end

  @doc "The AMPs of the class itself, without those every class shares."
  @spec amps(pos_integer()) :: [map()]
  def amps(class), do: class |> Amps.catalog() |> Enum.filter(&(&1.classId == class))

  @doc "Does the spell, or one it leads to, do something?"
  @spec acts?(non_neg_integer()) :: boolean()
  def acts?(spell4_id) do
    Enum.any?(
      rows(spell4_id),
      &(&1.effectType not in @carriers and EffectCoverage.outcome(&1) == :handled)
    )
  end

  @doc "The rows of the spell, and of those it leads to, that nothing runs: `[[effect type, row id]]`."
  @spec left_out(non_neg_integer()) :: [[non_neg_integer()]]
  def left_out(spell4_id) do
    for(
      row <- rows(spell4_id),
      EffectCoverage.outcome(row) == :unhandled,
      do: [row.effectType, row.id]
    )
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp rows(spell4_id),
    do: [spell4_id] |> EffectCoverage.closure() |> Enum.flat_map(&Store.get_spell4_effects/1)

  @doc "The coverage of every class's kit."
  @spec report() :: map()
  def report do
    %{
      schema: "bezgelor.class_kits.v1",
      level: @level,
      classes: for({class, name} <- @classes, do: class_report(class, name)),
      shared_amps: shared_report()
    }
  end

  defp class_report(class, name) do
    abilities = abilities(class)

    casts =
      for ability <- abilities, tier <- ability.tiers do
        id = Abilities.tier_spell4(ability.base, tier)
        item("ability", id, id)
      end

    amps = for amp <- amps(class), do: item("amp", amp.id, amp.spell4IdAugment)
    all = casts ++ amps

    %{
      class: class,
      name: name,
      abilities: length(abilities),
      ability_casts: length(casts),
      amps: length(amps),
      acting: Enum.count(all, & &1.acts),
      complete: Enum.count(all, &(&1.rows == [])),
      coverage_percent:
        Float.round(100 * Enum.count(all, &(&1.acts and &1.rows == [])) / length(all), 1),
      does_nothing: for(i <- all, not i.acts, do: Map.take(i, [:kind, :id, :name])),
      left_out: for(i <- all, i.rows != [], do: Map.take(i, [:kind, :id, :name, :rows])),
      not_granted:
        for(
          %{gate: :matrix, base: base} <- abilities,
          id = Abilities.tier_spell4(base, 1),
          do: %{id: id, name: name(id)}
        )
    }
  end

  # The client's table also has AMPs of no class. Nearly all have an empty title, and a third have no spell.
  defp shared_report do
    {with_spell, without} = 0 |> Amps.catalog() |> Enum.split_with(&(&1.spell4IdAugment > 0))

    %{
      amps: length(with_spell) + length(without),
      without_spell: length(without),
      does_nothing: for(amp <- with_spell, not acts?(amp.spell4IdAugment), do: amp.id)
    }
  end

  defp item(kind, id, spell4_id) do
    %{
      kind: kind,
      id: id,
      name: name(spell4_id),
      acts: acts?(spell4_id),
      rows: left_out(spell4_id)
    }
  end

  @doc "The client's own description of a Spell4, or nil."
  @spec name(non_neg_integer()) :: String.t() | nil
  def name(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4.description
      :error -> nil
    end
  end
end
