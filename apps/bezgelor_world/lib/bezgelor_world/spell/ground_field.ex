defmodule BezgelorWorld.Spell.GroundField do
  @moduledoc """
  A creature's field that hurts whoever stands in it (Bilge Bile, Ancient Spores, Noxious Fumes): which spells lay one, and
  where the client draws it (GitHub #2304). `BezgelorWorld.Spell.Caster` (`stand_field/10`) looks who is in it.

  Designed (docs/design/designed-values.md, Combat: creatures).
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
  @target_telegraph 0x4
  @until_removed 0x2
  @proxy 0x1A
  @endless 0xFFFF_FFFF
  # How long a field of an endless spell stands when nothing ends it: longer than any creature lives.
  @stands_on 7 * 86_400_000
  # TelegraphDamage targetTypeFlags: the row lies at the caster, or at the target.
  @at_caster 0x1
  @at_target 0x2
  # telegraphDamageFlags of a row that stays where the cast put it; without one the client draws it on its unit, moving
  # with it (0x1000 at the InitialPositions, 0x4000 at the TelegraphPositions).
  @stays 0x5000

  # For a spell of these the client keeps the cast's field position as the place of its target's rows (0x140541130,
  # docs/research/2026-10-21-ground-targeted-casts.md).
  @target_types_at_point [4, 7, 8]

  @doc """
  Is `spell4` a field of a creature that hurts who stands in it? An Aura spell with a duration and telegraphs, one of whose
  rows ticks damage (or casts a spell) on the units in them until removed. Not one a row of which goes with the unit it was
  cast at (Autonomous Support, 56509): nobody steps out of that. A spell aimed at a point (Spell4TargetMechanics targetType
  4, 7 or 8) has the rows of its target at that point, also without a flag that fixes them (Toxic Web 43846, the pool of
  Warrior's Charge 63702, Manifest Cyclone 39984). `at_self?`: it was cast at its own caster, so the rows of its target lie at
  the caster (Inferno Wave 73185, the beam of Disintegrate 81694).

  A spell without an end (`endless?/1`: Rayna's Smoldering Pool 42323, Noxious Ink 86791) is one by a row that casts a spell
  at each tick; its periodic damage rows strike once (`Spell.Caster.bound_periodic_damage/2`).
  """
  @spec field?(map(), boolean()) :: boolean()
  def field?(spell4, at_self? \\ false)

  def field?(%{id: id, duration: duration} = spell4, at_self?)
      when is_integer(duration) and duration > 0 and duration <= @endless do
    match?(
      {:ok, %{castMethod: @cast_method_aura}},
      Store.get_spell4_base(Map.get(spell4, :base_spell_id))
    ) and
      Enum.any?(Store.get_spell4_effects(id), &(harm_row?(&1) and (duration < @endless or casts_at_ticks?(&1)))) and
      case Store.get_spell4_telegraphs(id) do
        [] -> false
        rows -> at_point?(spell4) or Enum.all?(rows, &(stays?(&1) or at_caster?(&1, at_self?)))
      end
  end

  def field?(_spell4, _at_self?), do: false

  defp harm_row?(row) do
    Map.get(row, :effectType) in @harm_effects and (Map.get(row, :tickTime) || 0) > 0 and
      band(Map.get(row, :targetFlags) || 0, @target_telegraph) != 0 and
      band(Map.get(row, :flags) || 0, @until_removed) != 0 and
      (Map.get(row, :durationTime) || 0) == 0
  end

  defp casts_at_ticks?(row), do: Map.get(row, :effectType) == @proxy and (Map.get(row, :dataBits01) || 0) > 0

  @doc "Has the spell no end of its own? Its field lies until its creature is gone, dies or gives up the fight, or lays the next."
  @spec endless?(map()) :: boolean()
  def endless?(spell4), do: Map.get(spell4, :duration) == @endless

  @doc "How long the field stands, in ms, when nothing ends it before."
  @spec stands_ms(map()) :: non_neg_integer()
  def stands_ms(spell4), do: if(endless?(spell4), do: @stands_on, else: Map.get(spell4, :duration) || 0)

  @doc "Does the field go with its caster (Contamination Cloud, 57396)? `at_self?` as for `field?/2`."
  @spec goes_with_caster?([Telegraph.t()], boolean()) :: boolean()
  def goes_with_caster?(telegraphs, at_self? \\ false),
    do:
      telegraphs != [] and
        Enum.all?(
          telegraphs,
          &(at_caster?(&1.telegraph_damage, at_self?) and not stays?(&1.telegraph_damage))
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

  @doc """
  Has the client stopped drawing the field `age` ms after the cast began? One that has only rows the client never draws is not over.
  """
  @spec over?([Telegraph.t()], integer()) :: boolean()
  def over?(telegraphs, age) do
    ends = for %{telegraph_damage: td} <- telegraphs, not TelegraphRows.hidden?(td), do: Map.get(td, :telegraphTimeEndMs) || 0
    ends != [] and Enum.all?(ends, &(&1 > 0 and age >= &1))
  end

  defp at_point?(spell4), do: Store.spell4_target_type(spell4) in @target_types_at_point

  defp at_caster?(td, at_self?) do
    flags = Map.get(td, :targetTypeFlags)
    flags == @at_caster or (at_self? and flags == @at_target)
  end

  defp stays?(td), do: band(Map.get(td, :telegraphDamageFlags) || 0, @stays) != 0
end
