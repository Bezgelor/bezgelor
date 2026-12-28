defmodule BezgelorWorld.Zone.KillClusters do
  @moduledoc """
  The kill clusters of quest steps (`BezgelorWorld.Quest.KillClusters`) in a zone: which of a cluster's units live when
  one of them dies, and their common return.

  A cluster comes back as one: in a recording of the retail quest "Kill the Double Agent" both units return at the same
  moment. So a dead unit waits for one whose own return is later, and all come back with the last of them. Designed: it
  waits as well while another of its cluster still fights; when the others live and do not fight, it comes back by
  itself, since nobody finished that fight.
  """

  alias BezgelorWorld.Quest.KillClusters
  alias BezgelorWorld.Zone.Creatures

  # How soon a unit held by a fight looks again.
  @fight_recheck_ms 1_000
  # Two units due within this time come back together: their timers' messages are on the way.
  @same_moment_ms 50

  @doc "The creature ids of the cluster of `creature_id` that live in the zone (the unit `guid` itself not counted)."
  @spec standing(map(), non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  def standing(state, guid, creature_id) do
    for c <- mates(state, guid, creature_id), alive?(c), uniq: true, do: c.entity.creature_id
  end

  @doc """
  The zone with the return of unit `guid` put off, or nil when it is due: called as its respawn timer runs out.
  """
  @spec hold_respawn(map(), non_neg_integer()) :: map() | nil
  def hold_respawn(state, guid) do
    with %{entity: %{creature_id: creature_id}} = c <-
           Map.get(state.zone_creatures.creatures, guid),
         false <- alive?(c),
         wait when wait > 0 <- wait_ms(mates(state, guid, creature_id)) do
      timer = Process.send_after(self(), {:respawn_creature, guid}, wait)

      %{
        state
        | zone_creatures:
            Creatures.update(state.zone_creatures, guid, &%{&1 | respawn_timer: timer})
      }
    else
      _ -> nil
    end
  end

  defp wait_ms(mates), do: mates |> Enum.map(&left_ms/1) |> Enum.max(fn -> 0 end)

  defp left_ms(%{ai: %{state: :combat}}), do: @fight_recheck_ms

  defp left_ms(%{ai: %{state: :dead}, respawn_timer: timer}) when is_reference(timer) do
    case Process.read_timer(timer) do
      left when is_integer(left) and left > @same_moment_ms -> left
      _ -> 0
    end
  end

  defp left_ms(_living), do: 0

  defp mates(state, guid, creature_id) do
    case KillClusters.mates(creature_id) do
      [] ->
        []

      ids ->
        units = Creatures.units_by_creature(state.zone_creatures)

        for id <- ids,
            {other, _} <- Map.get(units, id, %{}),
            other != guid,
            %{} = c <- [state.zone_creatures.creatures[other]],
            do: c
    end
  end

  defp alive?(%{ai: %{state: :dead}}), do: false
  defp alive?(c), do: not Map.get(c, :despawned, false)
end
