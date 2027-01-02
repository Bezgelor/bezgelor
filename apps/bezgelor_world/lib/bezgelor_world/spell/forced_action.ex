defmodule BezgelorWorld.Spell.ForcedAction do
  @moduledoc """
  The verified rows of ForcedAction (24).

    * Nano Skin: Lethal gives attacks from stealth in spell group 333 a guaranteed crit
      (row 146910, client tooltip 562203).
    * The two rows of the Stalker's one Preparation buff ("Preparation - Proxy Buff", 32954,
      cast by `BezgelorWorld.Spell.DesignedLinks`). Its tooltips (463323 and one per tier) read
      "Gain an additional Critical Hit opportunity with a `$(eff=119526.data03pct)` chance to
      Critically Hit" and "an additional Deflect opportunity with a `$(eff=180762.data03pct)`
      chance to Deflect": a roll of its own beside the usual one, dataBits03 (a float) its chance.
      dataBits00 is 1 and dataBits02 0 on the critical hit's row, 0 and 1 on the deflect's.
    * Dirty Tricks' Blunder "adds 15% chance to be Deflected" to its holder's attacks (row 137183,
      the tooltip of 57446).
    * A certain deflect for a number of attacks: the Guard of the Warrior's Sentinel, from its
      fifth rank ("Your party member will automatically Deflect the next incoming attack", text
      518317, row 205420; "Increases the amount of attacks Deflected to
      `$(eff=205424.data01rawInt)`", text 518328). dataBits02 is 1 (a deflect, as in
      Preparation's row), dataBits03 a chance of 1.0 and dataBits01 the number of attacks.
    * Rive's follow-up (row 230421 of "Rive - Reduce Cooldown", 88014, which Menacing Strike
      sets off, `Spell.Procs` trigger 6): "Your next Rive is a guaranteed critical hit" (text
      767111), "your next Rive within 5s" (767115). dataBits04 and 05 name the spells as a proc's
      do (`Spell.CooldownModifier.matches?/3`): selector 0, the Spell4Base 63050. dataBits01 is
      10: a Rive of the fifth tier and up has two damage rows and up to 5 foes. The whole of the
      next Rive crits and the buff goes with it (`next_crits/2`).
    * The Empower of the Medic's Surgical (rows 212457 and 212458 of 79275): "Gamma Rays and Triage have
      a 100% chance to Critically hit" (text 533151) for its 2 s. dataBits04 is 2 and dataBits05 a spell
      group: 745 (Gamma Rays and its side beams), 746 (Triage). No cast uses the buff up; dataBits01
      (100, more hits than 2 s can hold) is not counted (`group_crits/2`).
    * The marker of the Medic's Fusion Probe (rows 231975 and 231980 of 88570), at its last tier
      (Prerequisite 44547): Crisis Wave and Flash "have a `$(eff=231975.data03pct)` chance to critically
      heal while you have an active" probe (text 769874). As Surgical's: the groups are 780 (Crisis Wave)
      and 781 (Flash), and dataBits01 is 999, no limit.
    * The Empower of the Spellslinger's Shock & Awe (row 149361 of 61345): "Your next attack has a 100%
      chance to critically hit" (texts 525723 and 531698), for 5 s. dataBits04 and 05 name group 333, the
      direct hits, and dataBits01 is 1. That one is a hit, not a cast: in recorded fights the identical row
      of the gadget Savagery (161556) made the first direct hit crit, and not its Multi-Hit. The buff's
      second row (207455, a Proc on trigger 145 for group 333) casts its removal (79067) as a critical hit
      lands, so a hit that does not crit (a deflected one) leaves it on (`hit_crits/2`).

  Other rows are not enabled here.
  """

  alias BezgelorWorld.Spell.{Auras, CooldownModifier}

  @certainty 1_065_353_216

  # Stalker - Preparation - Proxy Buff, tiers 1-9 (in game T0-T8). Their dataBits01 is 999 where
  # other rows hold a small number of hits: no limit within the buff's few seconds.
  @preparation_buffs [50_237 | Enum.to_list(60_148..60_155)]
  @unlimited 999

  # Medic - Surgical - Empower (79275): Gamma Rays' group and Triage's.
  @surgical_rows [212_457, 212_458]

  # Medic - Fusion Probe - Active Probe Fluff (88570): Crisis Wave's group and Flash's.
  @fusion_probe_rows [231_975, 231_980]

  # Spellslinger - Shock & Awe - Crit Buff (61345).
  @shock_and_awe_row 149_361

  @doc "The rule carried by a supported effect row, or nil."
  def rule(%{
        id: 146_910,
        effectType: 24,
        dataBits00: 1,
        dataBits01: 4_294_967_295,
        dataBits03: @certainty,
        dataBits04: 2,
        dataBits05: 333
      }),
      do: {:lethal_stealth_crit, 333}

  def rule(%{
        id: 137_183,
        effectType: 24,
        dataBits01: 1,
        dataBits03: chance
      }) do
    <<chance::float-32>> = <<chance::unsigned-32>>
    {:attacks_deflected, chance}
  end

  def rule(
        %{effectType: 24, spellId: spell4_id, dataBits01: @unlimited, dataBits03: chance} = effect
      )
      when spell4_id in @preparation_buffs and is_integer(chance) do
    group = {Map.get(effect, :dataBits04) || 0, Map.get(effect, :dataBits05) || 0}

    case {Map.get(effect, :dataBits00) || 0, Map.get(effect, :dataBits02) || 0, group} do
      {1, 0, {0, 0}} -> {:extra_roll, :crit, to_float(chance)}
      {0, 1, {0, 0}} -> {:extra_roll, :deflect, to_float(chance)}
      _ -> nil
    end
  end

  # `{:deflect_attacks, count, spent}`: `spent` holds the attacks it has deflected (`spend_deflect/3`).
  def rule(%{effectType: 24, dataBits01: count, dataBits02: 1, dataBits03: @certainty} = effect)
      when is_integer(count) and count > 0 and count < @unlimited do
    if Enum.all?([:dataBits00, :dataBits04, :dataBits05], &((Map.get(effect, &1) || 0) == 0)),
      do: {:deflect_attacks, count, []}
  end

  def rule(
        %{
          id: 230_421,
          effectType: 24,
          dataBits00: 1,
          dataBits01: 10,
          dataBits03: @certainty,
          dataBits05: 63_050
        } = effect
      ) do
    if (Map.get(effect, :dataBits02) || 0) == 0 and (Map.get(effect, :dataBits04) || 0) == 0,
      do: {:next_cast_crit, {0, 63_050}}
  end

  def rule(
        %{
          id: id,
          effectType: 24,
          dataBits00: 1,
          dataBits01: 100,
          dataBits03: @certainty,
          dataBits04: 2,
          dataBits05: group
        } = effect
      )
      when id in @surgical_rows do
    if (Map.get(effect, :dataBits02) || 0) == 0, do: {:group_crit, group}
  end

  def rule(
        %{
          id: id,
          effectType: 24,
          dataBits00: 1,
          dataBits01: @unlimited,
          dataBits03: @certainty,
          dataBits04: 2,
          dataBits05: group
        } = effect
      )
      when id in @fusion_probe_rows do
    if (Map.get(effect, :dataBits02) || 0) == 0, do: {:group_crit, group}
  end

  def rule(
        %{
          id: @shock_and_awe_row,
          effectType: 24,
          dataBits00: 1,
          dataBits01: 1,
          dataBits03: @certainty,
          dataBits04: 2,
          dataBits05: group
        } = effect
      ) do
    if (Map.get(effect, :dataBits02) || 0) == 0, do: {:next_hit_crit, group}
  end

  def rule(_effect), do: nil

  @doc """
  The certain deflects of the live auras, as a unit map carries them (`:forced_deflects`):
  `{count, spent}` for each.
  """
  @spec deflects(map(), integer()) :: [{pos_integer(), [term()]}]
  def deflects(auras, now) do
    for {_id, %{forced_action: {:deflect_attacks, count, spent}} = aura} <- auras,
        not Auras.expired?(aura, now),
        do: {count, spent}
  end

  @doc """
  Is `attack` (`Spell.Caster` `attack/4`) on the unit certainly deflected: one of its deflects is
  left, or was spent on an earlier damage row of the same attack?
  """
  @spec deflects_attack?(map(), term()) :: boolean()
  def deflects_attack?(unit, attack) do
    Enum.any?(Map.get(unit, :forced_deflects, []), fn {count, spent} ->
      length(spent) < count or attack in spent
    end)
  end

  @doc """
  The auras after a certain deflect of `attack`: one deflect of one aura is spent, the one that
  ends first. An attack that has spent one spends no other. The aura itself stays.
  """
  @spec spend_deflect(map(), term(), integer()) :: map()
  def spend_deflect(auras, attack, now) do
    live =
      for {id, %{forced_action: {:deflect_attacks, count, spent}} = aura} <- auras,
          not Auras.expired?(aura, now),
          do: {id, aura, count, spent}

    left = Enum.filter(live, fn {_id, _aura, count, spent} -> length(spent) < count end)

    if left == [] or Enum.any?(live, fn {_id, _aura, _count, spent} -> attack in spent end) do
      auras
    else
      # (an aura without an end sorts last: an atom is greater than any number)
      {id, aura, count, spent} =
        Enum.min_by(left, fn {id, aura, _, _} -> {aura.expires_at, id} end)

      Map.put(auras, id, %{aura | forced_action: {:deflect_attacks, count, [attack | spent]}})
    end
  end

  @doc "The live buffs that make their holder's next cast of a spell crit: `{buff Spell4, spell filter}`."
  @spec next_crits(map(), integer()) :: [
          {non_neg_integer(), {non_neg_integer(), non_neg_integer()}}
        ]
  def next_crits(auras, now) do
    for {_id, %{forced_action: {:next_cast_crit, filter}} = aura} <- auras,
        not Auras.expired?(aura, now),
        do: {aura.spell4_id, filter}
  end

  @doc "The buffs (Spell4 ids) of `next_crits/2` on `unit` that a cast of `spell4_id` uses."
  @spec used_next_crits(map(), non_neg_integer()) :: [non_neg_integer()]
  def used_next_crits(unit, spell4_id) do
    for {buff, {selector, id}} <- Map.get(unit, :next_crits, []),
        CooldownModifier.matches?(selector, id, spell4_id),
        uniq: true,
        do: buff
  end

  @doc "The live buffs that make their holder's next direct hit crit: `{buff Spell4, spell group}`."
  @spec hit_crits(map(), integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def hit_crits(auras, now) do
    for {_id, %{forced_action: {:next_hit_crit, group}} = aura} <- auras,
        not Auras.expired?(aura, now),
        do: {aura.spell4_id, group}
  end

  @doc """
  The buffs (Spell4 ids) of `hit_crits/2` on `unit` that a direct hit of one of `spells` (its own
  Spell4 and the one its cast began with) uses.
  """
  @spec used_hit_crits(map(), [non_neg_integer()]) :: [non_neg_integer()]
  def used_hit_crits(unit, spells) do
    for {buff, group} <- Map.get(unit, :hit_crits, []),
        Enum.any?(spells, &CooldownModifier.matches?(2, group, &1)),
        uniq: true,
        do: buff
  end

  @doc "The spell groups whose every cast crits while the live auras last (Surgical's Empower, Fusion Probe's marker)."
  @spec group_crits(map(), integer()) :: [non_neg_integer()]
  def group_crits(auras, now) do
    for {_id, %{forced_action: {:group_crit, group}} = aura} <- auras,
        not Auras.expired?(aura, now),
        uniq: true,
        do: group
  end

  @doc "Is `spell4_id` in one of `groups` (`group_crits/2`)?"
  @spec group_crit?([non_neg_integer()], non_neg_integer()) :: boolean()
  def group_crit?(groups, spell4_id),
    do: Enum.any?(groups, &CooldownModifier.matches?(2, &1, spell4_id))

  @doc "The chance (0.0 to 1.0) that an attack of a unit with `auras` is deflected, on top of its victim's own."
  @spec deflected_chance(map()) :: float()
  def deflected_chance(auras) do
    for({_id, %{forced_action: {:attacks_deflected, chance}}} <- auras, do: chance)
    |> Enum.max(fn -> 0.0 end)
  end

  defp to_float(bits) do
    <<float::float-32>> = <<bits::32>>
    float
  end

  @doc """
  The additional rolls the live auras give their holder: `:crit` on the hits it lands,
  `:deflect` on those it takes, each with its chance (`Spell.DamageCalculator`).
  """
  @spec extra_rolls(map(), integer()) :: %{optional(:crit | :deflect) => float()}
  def extra_rolls(auras, now) do
    for {_id, %{forced_action: {:extra_roll, kind, chance}} = aura} <- auras,
        not Auras.expired?(aura, now),
        reduce: %{} do
      rolls -> Map.update(rolls, kind, chance, &max(&1, chance))
    end
  end

  @doc "Project only ForcedAction auras onto a combat unit."
  def auras(auras),
    do: Map.filter(auras, fn {_id, aura} -> Map.has_key?(aura, :forced_action) end)

  @doc "The spell group empowered by Lethal's live stealth buff."
  def lethal_crit_group(auras, now) do
    Enum.find_value(auras, fn
      {_id, %{forced_action: {:lethal_stealth_crit, group}} = aura} ->
        unless Auras.expired?(aura, now), do: group

      _ ->
        nil
    end)
  end
end
