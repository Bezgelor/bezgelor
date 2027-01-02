defmodule BezgelorWorld.Harvest.Flask do
  @moduledoc """
  The Flask of the Harvest (Item2 84960, 77654 to 77656 and 90162): "Adds a 10% chance to get extra materials when
  harvesting" for 1, 3, 6 or 10 hours.

  The chance is the client's own text. The client says no more: the buff of the four spells is a Fluff row without a
  value, and their names say "Loot Table Driven": retail's loot tables knew the flask, and they are lost. What the
  extra materials are is ours (docs/design/designed-values.md, "Flask of the Harvest"): the node gives its yield a
  second time.
  """

  # "MTX Store - Potion T0 to T3 - Harvest Boost": 1, 3, 6 and 10 hours.
  @spells [87_213, 81_829, 81_831, 81_832]
  @chance 0.1

  @doc "The Spell4 ids of the flasks."
  @spec spells() :: [pos_integer()]
  def spells, do: @spells

  @doc "Is the spell a Flask of the Harvest's?"
  @spec flask?(pos_integer() | nil) :: boolean()
  def flask?(spell4_id), do: spell4_id in @spells

  @doc """
  The extra materials of one gathered node for the player with `auras`: what `yield` rolls, one time in ten under a
  flask, else none.
  """
  @spec extra(map() | nil, (-> [map()]), (-> float())) :: [map()]
  def extra(auras, yield, rand \\ &:rand.uniform/0) do
    if Enum.any?(auras || %{}, fn {_key, aura} -> flask?(aura[:spell4_id]) end) and
         rand.() < @chance,
       do: yield.(),
       else: []
  end
end
