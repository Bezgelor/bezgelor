defmodule BezgelorWorld.Spell.Transfusion do
  @moduledoc """
  The Medic AMP Transfusion (60901): "While you have more than 30% health, you will automatically grant a
  Transfusion to a party member within 15m who has less than 80% health. Can only occur every 2s. Transfusion:
  Sacrifice 155 health to restore 426 health to your ally every 1s" (GitHub #2911, #2783).

  Its tick casts the area spell 77769 at no unit; that spell's Proxy row 203516 casts the transfer 60902 at the
  unit it takes. What the client data says and the general rules do not read, kept to these rows:

    * 77769 has no telegraph, and the angle of its AoE target constraints (466: 1 unit, 0 to 15 m, the one missing
      the most health) is 0. Read as an arc it holds nobody; the tooltip gives a radius, so it is the circle round
      the Medic (`Spell.Caster` `round_caster/2`, `Spell.AoeTargets.select/4`).
    * Its one place is for a party member who meets the row's target prerequisite (dataBits07 11587, 80% health).
      Checked only after the choice, a healthier ally missing more health would take the place and get nothing.
    * The transfer's Heal row 147773 and VitalModifier row 147780 last while the caster has 30% health
      (prerequisiteIdCasterPersistence 24396). The heal is on the ally, whose own health is not asked.
    * Row 147780 has its amount in its parameters alone (-0.25 Support Power), not in dataBits01 or 05.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Spell.{DamageCalculator, Prerequisite}

  @area_spell 77_769
  @area_row 203_516
  @heal_row 147_773
  @cost_row 147_780

  @doc "Is `spell4` the AMP's area spell?"
  @spec area_spell?(map()) :: boolean()
  def area_spell?(%{id: id}), do: id == @area_spell

  @doc """
  The units of the area the grant is for: players of the caster's group who meet the area row's target
  prerequisite. Any other spell's units are unchanged. `world` tells who is in a group (`same_group?`).
  """
  @spec eligible([map()], map(), map(), map()) :: [map()]
  def eligible(units, %{id: @area_spell}, caster, world) do
    same_group? = Map.get(world, :same_group?, fn _one, _other -> false end)
    prerequisite = target_prerequisite()

    Enum.filter(
      units,
      &(Map.get(&1, :type) == :player and same_group?.(caster.guid, &1.guid) and
          Prerequisite.met?(prerequisite, &1, caster))
    )
  end

  def eligible(units, _spell4, _caster, _world), do: units

  defp target_prerequisite do
    @area_spell
    |> Store.get_spell4_effects()
    |> Enum.find_value(0, &if(&1.id == @area_row, do: Map.get(&1, :dataBits07)))
  end

  @doc "Is the row's caster persistence prerequisite the Medic's alone, not its holder's?"
  @spec caster_condition?(map()) :: boolean()
  def caster_condition?(effect), do: Map.get(effect, :id) == @heal_row

  @doc "Does a tick of `effect` go off, with its caster as it is now (nil: gone)? Always, but for the transfer's heal."
  @spec heals?(map(), map() | nil) :: boolean()
  def heals?(%{id: @heal_row}, nil), do: false

  def heals?(%{id: @heal_row} = effect, caster),
    do: Prerequisite.met?(Map.get(effect, :prerequisiteIdCasterPersistence, 0), caster)

  def heals?(_effect, _caster), do: true

  @doc "The health a tick of the transfer's cost row takes from the Medic; nil for any other row."
  @spec health_cost(map(), map()) :: non_neg_integer() | nil
  def health_cost(%{id: @cost_row} = effect, caster),
    do: max(-trunc(DamageCalculator.stat_part(caster, effect)), 0)

  def health_cost(_effect, _caster), do: nil
end
