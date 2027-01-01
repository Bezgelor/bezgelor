defmodule BezgelorWorld.Spell.PersonalSpellModifiers do
  @moduledoc false

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  # Build 16042 class tooltips distinguish damage from the aura owner, damage to
  # the aura owner, and healing from the aura owner. Scope these rules to those rows:
  # the selector and direction bits alone do not identify all three cases.
  @miasma_weaken [229_625, 229_626, 229_627] ++ Enum.to_list(229_639..229_662)
  @miasma_boost [229_683, 229_685, 229_686, 229_687, 229_688]
  @cheap_shot [209_687, 230_152, 230_153]
  @nano_spike_outgoing [
    231_324,
    231_325,
    231_326,
    231_330,
    231_331,
    231_332,
    231_336,
    231_337,
    231_338,
    231_342,
    231_343,
    231_344,
    231_348,
    231_349,
    231_350
  ]
  @sigil Enum.to_list(231_262..231_266) ++ [231_315, 231_317, 231_319, 231_321, 231_323]

  # Nerve Induction checks live field occupancy (tooltips 767285/767421),
  # unlike these target-bound auras. The initial target snapshot cannot drive it.
  def rule(%{id: id, dataBits00: school, dataBits02: bits} = effect)
      when is_integer(school) and is_integer(bits) do
    kind =
      cond do
        id in @miasma_weaken ->
          {:take, school - 2}

        id in @miasma_boost or id in 229_858..229_862 ->
          {:deal, school - 2}

        id in @cheap_shot or id in @nano_spike_outgoing ->
          {:deal, school - 5}

        id in 231_324..231_353 ->
          {:take, school - 2}

        id in @sigil and school == 12 ->
          {:heal, :health}

        true ->
          nil
      end

    case {kind, <<bits::unsigned-32>>} do
      {{direction, channel}, <<factor::float-32>>}
      when (channel in 1..3 or channel == :health) and factor > 0 ->
        {direction, channel, Map.get(effect, :dataBits05, 0), factor}

      _ ->
        nil
    end
  end

  def rule(_effect), do: nil

  def damage_factor(attacker, victim, school, spell4_ids, now) do
    factor(victim, attacker, :deal, school, spell4_ids, now) *
      factor(attacker, victim, :take, school, spell4_ids, now)
  end

  def heal_factor(caster, target, now), do: factor(target, caster, :heal, :health, [], now)

  defp factor(
         %{personal_damage_modifiers: [_ | _] = auras},
         %{guid: owner},
         kind,
         school,
         spells,
         now
       ) do
    auras
    |> Enum.reduce(%{}, fn
      %{caster_guid: ^owner, spell4_id: spell, personal_modifier: {^kind, ^school, group, factor}} =
          aura,
      acc ->
        if not Auras.expired?(aura, now) and group_matches?(group, spells),
          do: Map.put(acc, spell, factor),
          else: acc

      _, acc ->
        acc
    end)
    |> Map.values()
    |> Enum.reduce(1.0, &Kernel.*/2)
  end

  defp factor(_holder, _owner, _kind, _school, _spells, _now), do: 1.0

  # These rows name a group, not a Spell4GroupList row. Match the damage spell
  # and its root so a group's eligible proxy hits follow the same selector.
  # An NPC can gain or lose these marks while the attack is in flight. For the
  # Warrior, also account for a mark which outlived the equipped Cheap Shot AMP.
  @cheap_shot_augment 59_054
  @particle_ejector_group 759

  def live_npc_hit?(%{class: 5}, _target, _spells), do: true

  def live_npc_hit?(%{class: 2}, _target, spells),
    do: group_matches?(@particle_ejector_group, spells)

  def live_npc_hit?(%{class: 1, guid: owner} = caster, target, _spells) do
    @cheap_shot_augment in Map.get(caster, :auras, []) or
      Enum.any?(target.personal_damage_modifiers, &(&1.caster_guid == owner))
  end

  def live_npc_hit?(_caster, _target, _spells), do: false

  @doc "Is one of `spells` (the hit's Spell4 and its root) in the spell group? Group 0 names none and takes every hit."
  def group_matches?(0, _spells), do: true

  def group_matches?(group, spells) do
    Enum.any?(spells, &(is_integer(&1) and &1 > 0 and group in Store.get_spell4_groups(&1)))
  end
end
