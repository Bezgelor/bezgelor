defmodule BezgelorWorld.Spell.GroundField do
  @moduledoc """
  A creature's field that hurts whoever stands in it (Bilge Bile, Ancient Spores, Noxious Fumes): which spells lay one, and
  where the client draws it (GitHub #2304). `BezgelorWorld.Spell.Caster` (`stand_field/10`) looks who is in it. The fields of
  the classes that hurt or heal at their ticks are told by the same rows (`class_field?/1`).

  Designed (docs/design/designed-values.md, Combat: creatures, and "Class fields tick on who stands in them").
  """

  import Bitwise

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.TelegraphRows

  # Spell4Base castMethod Aura.
  @cast_method_aura 10
  # Spell4Effects types that hurt: Transference and Damage at their ticks, and Proxy (a spell cast on who comes in,
  # dataBits00, or at each tick, dataBits01).
  @harm_effects [0x05, 0x08, 0x1A]
  # ... and of a player's field the Heal too.
  @tick_effects [0x0A | @harm_effects]
  @target_telegraph 0x4
  @until_removed 0x2
  @endless 0xFFFF_FFFF
  # TelegraphDamage targetTypeFlags: the row lies at the caster, or at the cast's target.
  @at_caster 0x1
  @at_target 0x2
  # Spell4TargetMechanics targetType of a spell cast at a unit (a field cast at a point or a positional unit has 7 or 8).
  @target_type_unit 3
  @target_type_positional_unit 8
  # Spell4Effects types whose tick is the field's own hit, not a spell it casts.
  @hit_effects [0x05, 0x08, 0x0A]
  # telegraphDamageFlags of a row that stays where the cast put it; without one the client draws it on its unit, moving
  # with it (0x1000 at the InitialPositions, 0x4000 at the TelegraphPositions).
  @stays 0x5000

  @doc """
  Is `spell4` a field of a creature that hurts who stands in it? An Aura spell with a duration and telegraphs, one of whose
  rows ticks damage (or casts a spell) on the units in them until removed. Not one a row of which goes with the unit it was
  cast at (Autonomous Support, 56509): nobody steps out of that.
  """
  @spec field?(map()) :: boolean()
  def field?(%{id: id, duration: duration} = spell4)
      when is_integer(duration) and duration > 0 and duration < @endless do
    match?(
      {:ok, %{castMethod: @cast_method_aura}},
      Store.get_spell4_base(Map.get(spell4, :base_spell_id))
    ) and
      Enum.any?(Store.get_spell4_effects(id), &tick_row?(&1, @harm_effects)) and
      case Store.get_spell4_telegraphs(id) do
        [] -> false
        rows -> Enum.all?(rows, &(stays?(&1) or at_caster?(&1)))
      end
  end

  def field?(_spell4), do: false

  @doc """
  Is `spell4` a field of one of the classes that hurts or heals who stands in it (Telekinetic Storm, Rejuvenator, Radiate)?
  The same Aura spells as `field?/1`, of a base that belongs to a class (classIdPlayer); one that goes with the foe it was
  cast at is one too (`goes_with_target?/2`). Not those of endless duration (Danger Zone), whose rows are another matter,
  and not those whose rows only last (Defense Grid, Nerve Induction, Energy Auger) or cast a spell once, on who comes in
  (the Stun in the middle of a tier 8 Portable Black Hole, 88383).
  """
  @spec class_field?(map()) :: boolean()
  def class_field?(%{id: id, duration: duration} = spell4)
      when is_integer(duration) and duration > 0 and duration < @endless do
    case Store.get_spell4_base(Map.get(spell4, :base_spell_id)) do
      {:ok, %{castMethod: @cast_method_aura, classIdPlayer: class}}
      when is_integer(class) and class > 0 ->
        Enum.any?(
          Store.get_spell4_effects(id),
          &(tick_row?(&1, @tick_effects) and casts_each_tick?(&1))
        ) and
          Store.get_spell4_telegraphs(id) != []

      _ ->
        false
    end
  end

  def class_field?(_spell4), do: false

  @doc """
  When the ticks of a field's row `effect_id` come on a unit it takes: `{first, at_end?}`, or nil for a row that does not
  tick until the field is over. `first` is the wait after the unit is taken, which is the row's own delayTime (0 for most:
  it ticks at once), less what the spell's execution waited for its earliest row. `at_end?`: does a tick fall due as the
  field ends? Not one of a hit of a field that lies at a positional unit (Unsteady Miasma: 3 ticks in 3 s, not 4).
  Retail logs: docs/design/designed-values.md, "Fields tick as they land".
  """
  @spec ticks(map(), pos_integer()) :: {non_neg_integer(), boolean()} | nil
  def ticks(%{id: id} = spell4, effect_id) do
    rows = Store.get_spell4_effects(id)
    delay = &(Map.get(&1, :delayTime) || 0)

    case Enum.find(rows, &(&1.id == effect_id)) do
      %{tickTime: tick} = row when is_integer(tick) and tick > 0 ->
        if (Map.get(row, :durationTime) || 0) == 0 and
             band(Map.get(row, :flags) || 0, @until_removed) != 0,
           do:
             {delay.(row) - (rows |> Enum.map(delay) |> Enum.min()),
              row.effectType not in @hit_effects or
                Store.spell4_target_type(spell4) != @target_type_positional_unit}

      _ ->
        nil
    end
  end

  # A Proxy row casts dataBits01 at its ticks, dataBits00 once.
  defp casts_each_tick?(%{effectType: 0x1A} = row), do: (Map.get(row, :dataBits01) || 0) > 0
  defp casts_each_tick?(_row), do: true

  defp tick_row?(row, effects) do
    Map.get(row, :effectType) in effects and (Map.get(row, :tickTime) || 0) > 0 and
      band(Map.get(row, :targetFlags) || 0, @target_telegraph) != 0 and
      band(Map.get(row, :flags) || 0, @until_removed) != 0 and
      (Map.get(row, :durationTime) || 0) == 0
  end

  @doc "Does the field go with its caster (Contamination Cloud, 57396)?"
  @spec goes_with_caster?([Telegraph.t()]) :: boolean()
  def goes_with_caster?(telegraphs),
    do:
      telegraphs != [] and
        Enum.all?(
          telegraphs,
          &(at_caster?(&1.telegraph_damage) and not stays?(&1.telegraph_damage))
        )

  @doc """
  Does the field go with the unit it was cast at (Telekinetic Storm, Pyrokinetic Flame, Polarity Field)? A spell for a unit,
  all of whose rows lie at the target without a flag that fixes them.
  """
  @spec goes_with_target?(map(), [Telegraph.t()]) :: boolean()
  def goes_with_target?(spell4, telegraphs),
    do:
      telegraphs != [] and Store.spell4_target_type(spell4) == @target_type_unit and
        Enum.all?(
          telegraphs,
          &(at_target?(&1.telegraph_damage) and not stays?(&1.telegraph_damage))
        )

  @doc """
  The telegraphs the client draws `age` ms after the cast began: not those it never draws, nor those whose time
  (telegraphTimeStartMs to telegraphTimeEndMs, 0 for as long as the spell lasts) has not come or is over.
  """
  @spec drawn([Telegraph.t()], integer()) :: [Telegraph.t()]
  def drawn(telegraphs, age) do
    Enum.filter(telegraphs, fn %{telegraph_damage: td} ->
      ends = Map.get(td, :telegraphTimeEndMs) || 0

      not TelegraphRows.hidden?(td) and age >= (Map.get(td, :telegraphTimeStartMs) || 0) and
        (ends == 0 or age < ends)
    end)
  end

  defp at_caster?(td), do: Map.get(td, :targetTypeFlags) == @at_caster
  defp at_target?(td), do: Map.get(td, :targetTypeFlags) == @at_target
  defp stays?(td), do: band(Map.get(td, :telegraphDamageFlags) || 0, @stays) != 0
end
