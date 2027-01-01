defmodule BezgelorWorld.Loot.PrimeCopy do
  @moduledoc """
  The level, quality and Prime tier of a Prime item given in a veteran instance (`BezgelorData.ScaledItems`).

  For now it is the instance's base level at every Prime level. docs/design/designed-values.md, "Loot".
  """

  alias BezgelorData.ScaledItems

  # The chance of Eldan Prime, the purple quality (5).
  @eldan_chance 0.25
  @eldan_prime 5

  # TEMPORARY, until the Prime system is fully released: nobody gets more than the base level, so the Prime level an
  # instance was entered at changes nothing here and the copy's Prime tier stays 0.
  # For now, at every Prime level, a copy has ONE chance of Eldan Prime, which adds no item level, and none of Ancient
  # Eldan Prime.
  #
  # The full rule, to be turned on with the Prime system:
  #
  #     item level = base level + 5 x Prime level + 5 x upgrades
  #
  # - Prime tier = Prime level (the client shows "Tier 4"). The highest level before upgrades is 125 at Prime 12 (patch
  #   1.7.3 Alfa), and at Prime 15 130 for an expedition and 145 for a dungeon (1.7.4): 5 for each Prime level gives an
  #   expedition 140 there, so it needs a limit.
  # - Upgrades ("procs") repeat: 25% for the first, and after each success another 25%, with no limit to their number,
  #   so n in a row have a chance of 0.25^n. They stop at the highest item level (170 in patch 1.7.4).
  # - The quality goes by the number of upgrades: none is Prime (the item's own, blue), 1 or 2 Eldan Prime (purple, 5),
  #   3 or more Ancient Eldan Prime (orange, 6). GameFormula 2382 (25, 1, 5, 3, 3) may hold these numbers.
  @doc "The stored fields of a copy of `item_id` at the instance's base level: a quarter of the copies are Eldan Prime."
  @spec attrs(pos_integer(), pos_integer(), (-> float())) ::
          {:ok, ScaledItems.saved()} | {:error, atom()}
  def attrs(item_id, base, rand) do
    quality = if rand.() < @eldan_chance, do: @eldan_prime
    ScaledItems.at_level(item_id, base, quality)
  end
end
