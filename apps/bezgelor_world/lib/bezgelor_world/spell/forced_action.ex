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

  Other rows are not enabled here.
  """

  alias BezgelorWorld.Spell.Auras

  @certainty 1_065_353_216

  # Stalker - Preparation - Proxy Buff, tiers 1-9 (in game T0-T8). Their dataBits01 is 999 where
  # other rows hold a small number of hits: no limit within the buff's few seconds.
  @preparation_buffs [50_237 | Enum.to_list(60_148..60_155)]
  @unlimited 999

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

  def rule(_effect), do: nil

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
