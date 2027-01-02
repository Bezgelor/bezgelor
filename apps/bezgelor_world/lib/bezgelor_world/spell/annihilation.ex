defmodule BezgelorWorld.Spell.Annihilation do
  @moduledoc """
  The mark Annihilation's Tier 8 field puts on the foes it hits (GitHub #2911, #2588).

  The field ("Medic - Annihilation - Channeled Field - Tier 9", 60071) has one Proxy row, 228840, at each foe a pulse
  hits. It has no tickTime, nothing in dataBits00 and in dataBits01 the mark, 77045 ("Medic - Annihilation - Fluff",
  1 s). Tier 8's extra damage on Gamma Rays and Quantum Cascade asks for that mark (rows 221408 and 221414 of 83745,
  prerequisite 40089: under 77045), and no other row casts it. Read from dataBits00 the row cast spell 0, so no foe
  was ever marked. For whoever casts it; the other Proxy rows of this shape cast theirs for a player (`Spell.ProxyRow`).
  """

  @mark_row 228_840

  @doc "The spell the field's Proxy row casts; nil for any other row."
  @spec proxied_spell4_id(map()) :: pos_integer() | nil
  def proxied_spell4_id(%{id: @mark_row, dataBits01: spell4_id}), do: spell4_id
  def proxied_spell4_id(_effect), do: nil
end
