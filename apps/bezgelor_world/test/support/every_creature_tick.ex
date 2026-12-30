defmodule BezgelorWorld.EveryCreatureTick do
  @moduledoc """
  The reference `Zone.Creatures.tick/4` is held against: one tick that looks at every creature of the zone, and lets
  every one of them look at the players, where the server's looks only at those that can act.

  It goes through the creature map itself and asks none of the lists the server finds its creatures with (the
  fighters, the ones that act by themselves, the grid, the times of the next walks), so a list that goes wrong on the
  server's side cannot be wrong here in the same way. What a creature then does in its turn is the server's own code.
  The lists are made anew afterwards, so the set handed back is an ordinary one.
  """

  alias BezgelorWorld.Zone.Creatures

  # What the server says of its walkers (Zone.CreatureWander): their homes are filed in cells of 100 m, and a home is
  # looked at when its cell is within the walk range and 12 m, the widest circle, of a player. Written out here a
  # second time on purpose. Who walks a whole street is looked at at each end of it.
  @cell 100.0
  @widest 12.0

  @doc "`Zone.Creatures.tick/4` over every creature: the same arguments, the same answer."
  @spec tick(Creatures.t(), map(), integer(), keyword()) ::
          {Creatures.t(), [{non_neg_integer(), map()}]}
  def tick(%Creatures{} = cs, players, now, opts \\ []) do
    {cs, casts} = Creatures.tick(cs, players, now, Keyword.put(opts, :every, &due_walks/4))
    {Creatures.reindex(cs), casts}
  end

  # The walkers whose time has come, from the creatures themselves: `{time, guid}`, the longest waiting first.
  defp due_walks(creatures, players, range, now) do
    due =
      for {guid, %{wander: _, wander_at: at} = c} <- creatures,
          at == nil or at <= now,
          Enum.any?(players, fn p -> Enum.any?(homes(c), &near_home?(p, &1, range + @widest)) end),
          do: {at, guid}

    Enum.sort(due)
  end

  defp homes(%{wander: %{street: true, places: cm}, spawn_position: {x, y, z} = home}) do
    ends = cm |> Tuple.to_list() |> Enum.chunk_every(3)
    [home | for([dx, dy, dz] <- ends, do: {x + dx / 100, y + dy / 100, z + dz / 100})]
  end

  defp homes(c), do: [c.spawn_position]

  defp near_home?({px, _, pz}, {hx, _, hz}, reach),
    do: beside?(px, hx, reach) and beside?(pz, hz, reach)

  defp beside?(player, home, reach) do
    cell = floor(home / @cell)
    floor((player - reach) / @cell) <= cell and cell <= floor((player + reach) / @cell)
  end
end
