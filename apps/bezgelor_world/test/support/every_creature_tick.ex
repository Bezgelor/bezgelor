defmodule BezgelorWorld.EveryCreatureTick do
  @moduledoc """
  The reference `Zone.Creatures.tick/4` is held against: one tick that looks at every creature of the zone, and lets
  every one of them look at the players, where the server's looks only at those that can act.

  It is the server's own tick, told that every creature may act by itself (`autonomous`) and may stand anywhere
  (`grid_mobile`, the units each look round a player takes in), so nothing is left out. Both indexes are made anew
  afterwards, so the set handed back is an ordinary one.
  """

  alias BezgelorWorld.Zone.Creatures

  @doc "`Zone.Creatures.tick/4` over every creature: the same arguments, the same answer."
  @spec tick(Creatures.t(), map(), integer(), keyword()) ::
          {Creatures.t(), [{non_neg_integer(), map()}]}
  def tick(%Creatures{grid: grid, active: active} = cs, players, now, opts \\ [])
      when is_map(grid) and is_map(active) do
    everyone = Map.new(cs.creatures, fn {guid, _} -> {guid, true} end)

    {cs, casts} =
      Creatures.tick(%{cs | autonomous: everyone, grid_mobile: everyone}, players, now, opts)

    {Creatures.reindex(cs), casts}
  end
end
