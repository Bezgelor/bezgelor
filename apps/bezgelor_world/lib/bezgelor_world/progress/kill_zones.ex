defmodule BezgelorWorld.Progress.KillZones do
  @moduledoc """
  Which reputations a kill can raise, by the place it happens in.

  A kill pays the reputation of the zone it happens in and no other. The match of places to
  factions is data (`priv/data/kill_reputation_zones.json`, each record with its source): the open
  world from the client's Nemesis Regions, the areas the zone map marks as a settlement's enemies.

  An instance, and a world that is one zone, is looked up by its world. Anywhere else the kill's
  WorldZone is looked up, then its parents, so a sub-zone pays what its zone pays. A place in no
  record pays nothing.
  """

  alias BezgelorData.Store

  @max_depth 12

  @doc "The Faction2 ids a kill in `world_zone_id` of `world_id` can pay."
  @spec factions(non_neg_integer() | nil, non_neg_integer() | nil) :: [non_neg_integer()]
  def factions(world_id, world_zone_id) do
    case place(world_id, world_zone_id) do
      %{factions: factions} -> factions
      nil -> []
    end
  end

  @doc "The record a kill in `world_zone_id` of `world_id` falls under, or nil."
  @spec place(non_neg_integer() | nil, non_neg_integer() | nil) :: map() | nil
  def place(world_id, world_zone_id) do
    case Store.get_kill_reputation_place({:world, world_id}) do
      {:ok, place} -> place
      :error -> zone_place(world_zone_id, 0)
    end
  end

  defp zone_place(id, depth) when is_integer(id) and id > 0 and depth < @max_depth do
    case Store.get_kill_reputation_place({:zone, id}) do
      {:ok, place} ->
        place

      :error ->
        case Store.get(:zones, id) do
          {:ok, row} -> zone_place(Map.get(row, :parent_zone_id), depth + 1)
          :error -> nil
        end
    end
  end

  defp zone_place(_id, _depth), do: nil
end
