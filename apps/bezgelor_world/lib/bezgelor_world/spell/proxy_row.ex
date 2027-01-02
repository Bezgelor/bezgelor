defmodule BezgelorWorld.Spell.ProxyRow do
  @moduledoc """
  The spell a Proxy (26) row casts.

  A Proxy row names its spell in `dataBits00` and casts it once, at the row's `delayTime`. The
  client's tables also hold 181 rows (151 spells: Esper Mental Boon's AoE proxies, Spellslinger
  Voidspring's tier 7, Medic Annihilation's tier 9, Mount Circle Burst 77691, creature and quest
  spells) with `dataBits00` 0 and the spell in `dataBits01`, and no `tickTime`. Their sibling tiers
  (Voidspring 39265 to 53497 and 53499 to 53500) name the same kind of spell in `dataBits00`, so the
  rule is that the row casts `dataBits01` once. This is read from the tables; no code in the client
  that reads `dataBits01` so was found. A row with a `tickTime` and `dataBits00` 0 is the
  periodic proxy (`dataBits01` each tick, `Spell.AuraEffects`), whose `dataBits00` stays 0.
  """

  # The surge of Spellslinger Voidspring at the game's Tier 6 (53498) casts nothing by these two rows, as before: its
  # heal changes how strong the class is (docs/design/designed-values.md).
  @left_as_it_was [127_037, 181_160]

  @doc "The spell (or, with `dataBits08` 1, the Spell4Base) the row casts once; 0 for none."
  @spec spell(map()) :: non_neg_integer()
  def spell(%{id: id}) when id in @left_as_it_was, do: 0

  def spell(effect), do: if(second_column?(effect), do: field(effect, :dataBits01), else: field(effect, :dataBits00))

  @doc """
  Does the row name its spell in `dataBits01`? The extracted tables leave a field of 0 out, so a row is asked for its
  fields here and never matched against a `dataBits00` of 0.
  """
  @spec second_column?(map()) :: boolean()
  def second_column?(effect) do
    field(effect, :dataBits00) == 0 and field(effect, :tickTime) == 0 and field(effect, :dataBits01) != 0
  end

  defp field(effect, name), do: Map.get(effect, name) || 0
end
