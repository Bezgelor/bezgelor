defmodule BezgelorWorld.Spell.CooldownModifier do
  @moduledoc """
  ModifySpellCooldown (Spell4Effects effectType 73), as the client applies it
  (WildStar64.exe 1.7.8.16042; `docs/design/designed-values.md`, "ModifySpellCooldown").

  The effect's class (built by the effect factory 0x140718120, case 0x49, init
  0x1405d9850) copies dataBits00-03 into a modifier; its apply (0x1405d9930 ->
  0x14046b7f0 -> 0x14046b920) walks the unit's running cooldowns and changes each
  one the selector matches:

    * dataBits00, the selector, against the cooldown's spell (Lua `Spell:GetId` /
      `GetBaseSpellId` read the same fields): 0 its Spell4Base (dataBits01 a
      Spell4Base id, every tier), 1 its Spell4 id, 2 a spell group it belongs to
      (Spell4GroupList), 3 one of its shared cooldown ids (spellCoolDownId00-02).
      Any other value matches every cooldown (no row has one).
    * dataBits02, the mode, with dataBits03 a float `value` and `remaining` the
      cooldown's remaining ms: 0 `remaining x value`, never more (a negative
      product leaves it); 1 `remaining x value`; 2 `remaining + value` (at least 0);
      3 `value`. Other modes leave it unchanged.

  The immediate pass changes only running cooldowns on the unit the row lands
  on. For a row on another unit (such as Spellslinger's Affinity shortening a
  healed ally's group 8 cooldowns), see Spell.Caster.modify_cooldown/3. The
  developers' test spells say the same in
  their tooltips: "Reduces 29212 by 30 seconds" (29214: selector 1, mode 2,
  -30000), "Sets 29212 to 5s" (29215: 1, 3, 5000), "Reduces Spell Group by 50%"
  (29213: 2, 1, 0.5).

  A row with a duration (or Spell4Effects flags 0x2) is also kept on the unit
  while it lasts and applied to cooldowns as they start (0x14046a890, used by
  `Spell:GetCooldownTime`). The server reads these auras when starting personal
  and shared cooldowns. Finite shared-group resets to zero keep their separate
  deadline so a tap window or stack replacement cannot end the reset early; a
  SpellForceRemove that names the spell ends it (surged Rapid Fire's, by the
  first tap of a normal chain).
  Only reductions that pass `AuraEffects.shortens_cooldown?/1` are kept
  as auras. The global cooldown has its own evaluator.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.Auras

  @type modifier ::
          {:modify_cooldown, selector :: integer(), id :: integer(), mode :: integer(),
           value :: float()}

  @doc "Decode the fields used both for the immediate update and for cooldown starts."
  @spec from_effect(map()) :: modifier()
  def from_effect(effect) do
    bits = Map.get(effect, :dataBits03) || 0

    value =
      case is_integer(bits) && <<bits::unsigned-32>> do
        <<value::float-32>> -> value
        _ -> 0.0
      end

    {:modify_cooldown, Map.get(effect, :dataBits00) || 0, Map.get(effect, :dataBits01) || 0,
     Map.get(effect, :dataBits02) || 0, value}
  end

  @doc false
  def timed_shared_reset?(%{dataBits00: 3, dataBits02: 3, durationTime: duration} = effect)
      when is_integer(duration) and duration > 0,
      do: (Map.get(effect, :dataBits03) || 0) == 0

  def timed_shared_reset?(_effect), do: false

  @doc "The cooldown-modifier records to include in a unit view."
  def auras(auras), do: for(%{cooldown_mod: _} = aura <- auras, do: aura)

  # Regenerative Pulse uses the Fluff row of 78082 to test its second cast.
  # Carry only that timer. Casting 78082 again would also reset shared cooldown 217.
  @doc "The player's active second-cast windows, with their original expiry times."
  def windows(auras, guid, now) do
    for {id,
         %{spell4_id: 78_082, effect_id: 204_584, caster_guid: ^guid, expires_at: deadline} = row} <-
          auras,
        is_integer(deadline) and deadline > now,
        into: %{},
        do: {id, row}
  end

  @doc "Rebind live windows to the player's new unit before the first cast."
  def restore_windows(info, windows, now) do
    for {id, row} <- windows, row.expires_at > now, reduce: info do
      acc ->
        row = %{row | caster_guid: info.guid, cast_key: {info.guid, row.cast_id}}
        Map.update(acc, :auras, %{id => row}, &Map.put(&1, id, row))
    end
  end

  @doc "The self-applied modifier effects already running when a player transfers."
  def active_effects(container, guid, now) do
    for {_, %{cooldown_mod: _, caster_guid: ^guid} = aura} <- container,
        not Auras.expired?(aura, now),
        into: %{},
        do: {{aura.spell4_id, aura.effect_id}, aura.expires_at}
  end

  @doc "Modifiers on the caster that still apply to this source Spell4 at cooldown start."
  @spec active_for(map() | nil, non_neg_integer(), integer()) :: [modifier()]
  def active_for(unit, spell4_id, now), do: matching_modifiers(unit, spell4_id, now)

  defp matching_modifiers(%{cooldown_modifier_auras: auras}, spell4_id, now) do
    for %{cooldown_mod: {:modify_cooldown, selector, id, _, _}} = aura <- auras,
        not Auras.expired?(aura, now),
        matches?(selector, id, spell4_id) do
      aura
    end
    |> Enum.sort_by(&{&1.applied_at, &1.effect_unique_id})
    |> Enum.map(& &1.cooldown_mod)
  end

  # Older unit views expose the modifier tuples without their aura records.
  defp matching_modifiers(%{cooldown_mods: mods}, spell4_id, _now) when is_list(mods) do
    for {:modify_cooldown, selector, id, _, _} = mod <- mods,
        matches?(selector, id, spell4_id),
        do: mod
  end

  defp matching_modifiers(_unit, _spell4_id, _now), do: []

  @doc "Modify the duration of a timer that would otherwise start."
  @spec starting_time(integer(), [modifier()]) :: integer()
  def starting_time(original, modifiers) when original > 0 do
    Enum.reduce(modifiers, original, fn
      # The start-time evaluator walks in application order. Mode 0 replaces the
      # result with a capped fraction of the original duration, not the running result.
      {:modify_cooldown, _, _, 0, value}, _ms ->
        case scaled_ms(original, value) do
          ms when ms >= 0 and ms < original -> ms
          _ -> original
        end

      {:modify_cooldown, _, _, 1, value}, ms ->
        clamp(scaled_ms(ms, value))

      {:modify_cooldown, _, _, mode, value}, ms ->
        remaining(mode, ms, value)
    end)
  end

  def starting_time(ms, _modifiers), do: ms

  @doc "Does the modifier's selector (dataBits00, dataBits01) match the cooldown of `spell4_id`?"
  @spec matches?(integer(), integer(), non_neg_integer()) :: boolean()
  def matches?(0, base_id, spell4_id), do: base_spell(spell4_id) == base_id
  def matches?(1, id, spell4_id), do: spell4_id == id
  def matches?(2, group, spell4_id), do: group in Store.get_spell4_groups(spell4_id)

  def matches?(3, cooldown_id, spell4_id),
    do: cooldown_id in Store.get_spell4_cooldown_ids(spell4_id)

  def matches?(_selector, _id, _spell4_id), do: true

  @doc "The remaining ms after a mode (dataBits02) with `value` (dataBits03) acts on `remaining` ms."
  @spec remaining(integer(), non_neg_integer(), float()) :: non_neg_integer()
  def remaining(0, remaining, value) do
    case trunc(remaining * value) do
      ms when ms >= 0 and ms < remaining -> ms
      _ -> remaining
    end
  end

  def remaining(1, remaining, value), do: clamp(remaining * value)
  def remaining(2, remaining, value), do: clamp(remaining + trunc(value))
  def remaining(3, _remaining, value), do: clamp(value)
  def remaining(_mode, remaining, _value), do: remaining

  @doc """
  A cooldown of `base` ms of `spell4_id` after the unit's lasting modifiers
  (`mods`, `{:modify_cooldown, selector, id, mode, value}` in the order they landed), as the client
  folds them (0x14046a890): mode 0 takes `base x value` when that is shorter than `base` (from the
  original, so two do not compound), mode 1 multiplies the running value, 2 adds, 3 sets.
  """
  @spec fold(non_neg_integer(), non_neg_integer(), [modifier()]) :: non_neg_integer()
  def fold(base, spell4_id, mods) do
    Enum.reduce(mods, base, fn {:modify_cooldown, selector, id, mode, value}, acc ->
      cond do
        not matches?(selector, id, spell4_id) -> acc
        mode == 0 -> min(clamp(base * value), base)
        true -> remaining(mode, acc, value)
      end
    end)
  end

  @max_ms 0x7FFF_FFFF

  @doc "An input that keeps a restored timer live when the client reapplies a reduction."
  def restoration_input(mode, ms, value) when mode in [0, 1] and value > 0 and value < 1,
    do: clamp(ceil(ms / value))

  def restoration_input(2, ms, value) when value < 0, do: clamp(ceil(ms - value))
  def restoration_input(_mode, ms, _value), do: ms

  defp scaled_ms(ms, value), do: trunc(float32(float32(ms) * value))

  defp float32(value) do
    case <<value::float-32>> do
      <<rounded::float-32>> -> rounded
      _ -> value
    end
  end

  defp clamp(ms), do: ms |> trunc() |> max(0) |> min(@max_ms)

  defp base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, spell4} -> spell4.base_spell_id
      :error -> nil
    end
  end
end
