defmodule BezgelorWorld.Spell.MentalBoon do
  @moduledoc """
  Mental Boon's area spells ("Esper - Mental Boon - AoE Heal/Buff - 1..5 Point Proxy", 36562, 36618 to 36621 and
  their tiers 55930 to 55969), which the press's periodic Proxy casts on the Esper every 0.5 s.

  Each holds one Proxy row with no tickTime, dataBits00 empty and in dataBits01 the spell that heals and grants
  Nimble (row 76609 -> 33258, "Heal/Buff - 1 Point Proxy"). Read from dataBits00 it was spell 0, and nobody was
  healed (GitHub #2911). For whoever casts it; the other Proxy rows of this shape cast theirs for a player
  (`Spell.ProxyRow`).

  None places a telegraph. The tooltip says whom they are for, "yourself and $(spell=36562.aoeTc) hurt allies": the
  count of the spell's own AoE target constraints (450: 4 units within 15 m, those missing the most health first),
  taken round the Esper (`Spell.Caster` `round_caster/2`).
  """

  alias BezgelorData.Store

  @area_rows [76_609] ++ Enum.to_list(76_778..76_781) ++ Enum.to_list(133_538..133_577)

  @doc "The spell an area spell's Proxy row casts; nil for any other row."
  @spec proxied_spell4_id(map()) :: pos_integer() | nil
  def proxied_spell4_id(%{id: id, dataBits01: spell4_id}) when id in @area_rows, do: spell4_id
  def proxied_spell4_id(_effect), do: nil

  @doc "Is `spell4` one of the area spells?"
  @spec area_spell?(map()) :: boolean()
  def area_spell?(%{id: id}),
    do: id |> Store.get_spell4_effects() |> Enum.any?(&(proxied_spell4_id(&1) != nil))
end
