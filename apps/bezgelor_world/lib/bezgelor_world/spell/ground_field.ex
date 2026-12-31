defmodule BezgelorWorld.Spell.GroundField do
  @moduledoc """
  A creature's field that hurts whoever stands in it (Bilge Bile, Ancient Spores, Noxious Fumes): which spells lay one, and
  where the client draws it (GitHub #2304). `BezgelorWorld.Spell.Caster` (`stand_field/10`) looks who is in it.

  Designed (docs/design/designed-values.md, Combat: creatures).
  """

  import Bitwise

  alias BezgelorCore.Telegraph
  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{AoeTargets, TelegraphRows}

  # Spell4Base castMethod Aura.
  @cast_method_aura 10
  # Spell4Effects types that hurt: Transference and Damage at their ticks, and Proxy (a spell cast on who comes in,
  # dataBits00, or at each tick, dataBits01).
  @harm_effects [0x05, 0x08, 0x1A]
  @target_telegraph 0x4
  @until_removed 0x2
  @endless 0xFFFF_FFFF
  # Spell4TargetMechanics targetType of a spell cast at a point (7) or at the unit that stands for one (8).
  @at_a_place [7, 8]
  @at_its_unit 8
  # TelegraphDamage targetTypeFlags: the row lies at the caster.
  @at_caster 0x1
  # ... or at the unit the spell is cast at.
  @at_target 0x2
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
      Enum.any?(Store.get_spell4_effects(id), &harm_row?/1) and
      case Store.get_spell4_telegraphs(id) do
        [] -> false
        rows -> Enum.all?(rows, &(stays?(&1) or at_caster?(&1)))
      end
  end

  def field?(_spell4), do: false

  @doc """
  Whom `spell4` is for, `:allies` or `:foes`, when it is a field of a class whose rows only last: Energy Auger's speed ("Allies
  in the field gain ..."), Nerve Induction ("foes inside the field"). nil for any other spell. An Aura spell
  of a class (classIdPlayer) with a duration and telegraphs, cast at a place (target mechanic 7 or 8), a row of which
  stays on the units in them until removed. Not one that also ticks on them (Unsteady Miasma), nor one whose mechanic
  names neither side (Locus of Power and Mental Prowess, for their Esper alone). Nor one the client draws on the unit it is
  cast at (`moves_with_unit?/1`), unless that is the field's own unit, which stands still (`placed?`): Mind Over Body's at the
  Esper (71011), for which none is placed, and Defense Grid, which has its unit and stands by its own rule (`Spell.Caster`).
  """
  @spec lasting_field(map(), boolean()) :: :allies | :foes | nil
  def lasting_field(spell4, placed? \\ false)

  def lasting_field(%{id: id, duration: duration} = spell4, placed?)
      when is_integer(duration) and duration > 0 and duration < @endless do
    with {:ok, %{castMethod: @cast_method_aura, classIdPlayer: class}}
         when is_integer(class) and class > 0 <-
           Store.get_spell4_base(Map.get(spell4, :base_spell_id)),
         true <- Store.spell4_target_type(spell4) in @at_a_place,
         rows =
           for(
             row <- Store.get_spell4_effects(id),
             band(Map.get(row, :targetFlags) || 0, @target_telegraph) != 0,
             do: row
           ),
         true <-
           Enum.any?(rows, &lasts?/1) and
             not Enum.any?(rows, &((Map.get(&1, :tickTime) || 0) > 0)),
         [_ | _] = telegraphs <- Store.get_spell4_telegraphs(id),
         true <- placed? or not Enum.any?(telegraphs, &moves_with_unit?/1),
         side when side in [:allies, :foes] <- AoeTargets.disposition(spell4) do
      side
    else
      _ -> nil
    end
  end

  def lasting_field(_spell4, _placed?), do: nil

  @doc """
  Does `spell4`, cast at a unit by an ability, set down a unit of its own where that one stands, with its field round it? A
  lasting field whose target mechanic is the unit that stands for a place (targetType 8), whose base names that unit, and whose
  circle the client draws on it: the Spectral Lantern of the Esper's tier 8 Mind Over Body (54912, unit 33854). In retail logs it
  stayed where the ally was healed for 6 s, however far they went.
  """
  @spec placed_at_target?(map()) :: boolean()
  def placed_at_target?(spell4) do
    Store.spell4_target_type(spell4) == @at_its_unit and
      Store.spell4_positional_unit(spell4) != nil and
      lasting_field(spell4) == nil and lasting_field(spell4, true) != nil
  end

  defp lasts?(row),
    do:
      band(Map.get(row, :flags) || 0, @until_removed) != 0 and
        (Map.get(row, :durationTime) || 0) == 0

  defp harm_row?(row) do
    Map.get(row, :effectType) in @harm_effects and (Map.get(row, :tickTime) || 0) > 0 and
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

  # A row laid at the unit the spell is cast at, with no flag that keeps it where it was laid.
  defp moves_with_unit?(td), do: Map.get(td, :targetTypeFlags) == @at_target and not stays?(td)
  defp at_caster?(td), do: Map.get(td, :targetTypeFlags) == @at_caster
  defp stays?(td), do: band(Map.get(td, :telegraphDamageFlags) || 0, @stays) != 0
end
