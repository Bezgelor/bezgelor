defmodule BezgelorWorld.ZoneBorder do
  @moduledoc """
  Where a starting zone ends (GitHub #1676).

  Each starting zone is a world of its own on the map of a whole continent: Northern Wilds (world 426) and Everstar
  Grove (990) on "Eastern", Crimson Isle (870) and Levian Bay (1387) on "Western". Who climbs or swims out of it gets
  into the ground of Algoroc or Olyssia, where this world has no units and no way on.

  A player is outside when both hold:

    * the WorldZone they are in is not the starting zone or a part of it (`parent_zone_id`);
    * no WorldLocation2 of this world that lies in the starting zone is within `reach/0` of them. Some of its own
      places are under the ground of a neighbour: Security Hub Sigma and Engineering Sublevel Theta of Levian Bay are
      under Olyssia's.

  What happens then is `BezgelorWorld.Zone.BorderHooks`.
  """

  alias BezgelorData.Store

  # World => the top WorldZone of its starting zone.
  @homes %{426 => 35, 990 => 1414, 870 => 622, 1387 => 1304}

  # Ours (docs/design/designed-values.md). All units of the four worlds are within 54 m of such a place, or in the zone.
  @reach 150.0

  @doc "The starting zone (WorldZone) of `world_id`; nil for every other world."
  @spec home(non_neg_integer()) :: pos_integer() | nil
  def home(world_id), do: Map.get(@homes, world_id)

  @doc "How far from the starting zone's own places a player still counts as in it (m)."
  @spec reach() :: float()
  def reach, do: @reach

  @doc "Is a player at `position` of `world_id`, in WorldZone `zone_id`, outside its starting zone?"
  @spec outside?(non_neg_integer(), non_neg_integer() | nil, {number(), number(), number()}) ::
          boolean()
  def outside?(world_id, zone_id, position) do
    case home(world_id) do
      home when is_integer(home) and is_integer(zone_id) and zone_id > 0 ->
        not in_zone?(zone_id, home) and not near_own_place?(world_id, home, position)

      _ ->
        false
    end
  end

  defp near_own_place?(world_id, home, {x, _y, z}) do
    world_id
    |> Store.get_world_locations_for_world()
    |> Enum.any?(fn place ->
      dx = place.position0 - x
      dz = place.position2 - z
      dx * dx + dz * dz <= @reach * @reach and in_zone?(place.worldZoneId, home)
    end)
  end

  defp in_zone?(zone_id, home, depth \\ 0)
  defp in_zone?(home, home, _depth), do: true

  defp in_zone?(zone_id, home, depth) when is_integer(zone_id) and zone_id > 0 and depth < 12 do
    case Store.get(:zones, zone_id) do
      {:ok, zone} -> in_zone?(Map.get(zone, :parent_zone_id), home, depth + 1)
      :error -> false
    end
  end

  defp in_zone?(_zone_id, _home, _depth), do: false
end
