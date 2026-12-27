defmodule BezgelorWorld.Spell.LaunchLanding do
  @moduledoc """
  Where a player's launch lands: a ForcedMove row of kind 0 or 3 only says "so many metres along
  the facing", and the zone turns that into a point on the ground.

  A launch is `%{from: {x, y, z}, yaw: yaw, distance: metres, unit: creature_id}`: where the flight
  starts, the facing of the unit that launches (the activated cannon's, not the player's: client test
  of 2026-12-10), the row's distance (`dataBits01`) and the Creature2 of that unit.

    * Some launchers have a landing unit of their own (`@landings`): the XAS Retrofitted Cannon
      (Creature2 37346, "xas retrofitted cannon - q7618") and "xas warp pipe pond - q7618" (Creature2
      37651), which stands 158.7 m ahead of the cannon on its facing, in a basin of the terrain (the
      lowest ground within 300 m ahead, 9 to 13 m below the rest). The flight lands there when one of
      its spawns in the world lies ahead (within #{15} degrees of the facing, no farther than 1.5 times
      the distance).
    * Otherwise it lands `distance` along the facing.
    * The height is the terrain's at the point (`ground`, a function of x and z), else the landing
      unit's own, else the take-off's. A flight that ended at the take-off's height landed the
      player 33 m inside the hill, and the client let it fall through the world (`[Fall]` 113 m).

  The terrain has no water (`BezgelorData.Terrain`): the pond is the unit's place, not a water lookup.
  Designed values: docs/design/designed-values.md ("A player's launch lands").
  """

  alias BezgelorData.Store

  # (the activated unit's Creature2 => the Creature2 it lands at)
  @landings %{37_346 => 37_651}
  @cone_cos :math.cos(15 * :math.pi() / 180)
  @reach 1.5

  @type point :: {number(), number(), number()}

  @spec resolve(non_neg_integer() | nil, map(), (number(), number() -> number() | nil)) :: point()
  def resolve(world_id, %{from: {fx, fy, fz}, yaw: yaw, distance: distance} = launch, ground) do
    {dx, dz} = {-:math.sin(yaw), -:math.cos(yaw)}

    {x, y, z} =
      case landing_unit(world_id, launch, {fx, fz}, {dx, dz}) do
        {x, y, z} -> {x, y, z}
        nil -> {fx + dx * distance, fy, fz + dz * distance}
      end

    {x, ground.(x, z) || y, z}
  end

  # The nearest spawn of the landing unit ahead of the launcher.
  defp landing_unit(world_id, %{unit: unit, distance: distance}, {fx, fz}, {dx, dz}) do
    with creature when is_integer(creature) <- Map.get(@landings, unit),
         {:ok, %{creature_spawns: spawns}} <- Store.get_creature_spawns(world_id) do
      spawns
      |> Enum.filter(&(Map.get(&1, :creature_id) == creature))
      |> Enum.flat_map(fn spawn ->
        case Map.get(spawn, :position) do
          [x, y, z] -> ahead({x, y, z}, {fx, fz}, {dx, dz}, distance * @reach)
          _ -> []
        end
      end)
      |> Enum.min_by(&elem(&1, 0), fn -> nil end)
      |> case do
        nil -> nil
        {_dist, point} -> point
      end
    else
      _ -> nil
    end
  end

  defp ahead({x, _y, z} = point, {fx, fz}, {dx, dz}, reach) do
    {ox, oz} = {x - fx, z - fz}
    dist = :math.sqrt(ox * ox + oz * oz)

    if dist > 0.0 and dist <= reach and (ox * dx + oz * dz) / dist >= @cone_cos,
      do: [{dist, point}],
      else: []
  end
end
