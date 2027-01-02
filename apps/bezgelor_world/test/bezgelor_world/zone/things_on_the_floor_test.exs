defmodule BezgelorWorld.Zone.ThingsOnTheFloorTest do
  @moduledoc """
  Small things of Farside that players use (GitHub #4484): the Skeech Remains of "Strange Skeech" (7720), the
  Expedition Datapads of "Secondhand Research" (6152) and the pages of the journals. The archive of sightings has
  whole metres, so some stood up to half a metre in the ground, deeper than they are high: a player could use them
  and did not see them. The client does not raise a unit out of the terrain.

  The heights below are the floors of the client's own map (`tools/spawn_importer/floor_heights.py`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @farside 1421

  # {creature, its place on the floor, the height of its model}
  @things [
    {38_413, {1100.0, -963.38, -1486.0}, 0.15},
    {38_413, {1104.0, -960.0, -1595.0}, 0.15},
    {38_413, {1031.0, -951.0, -1633.0}, 0.13},
    {38_413, {1184.0, -964.0, -1702.0}, 0.13},
    {38_413, {1186.0, -960.38, -1394.0}, 0.13},
    {27_393, {5146.0, -459.25, -11_634.0}, 0.07},
    {27_393, {5229.0, -459.25, -11_650.0}, 0.07},
    {43_848, {1152.0, -963.06, -1623.0}, 0.06}
  ]

  test "what a player comes to use lies on the floor, not in it" do
    zone =
      start_zone(
        world_id: @farside,
        instance_id: 884_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 60_000
      )

    for {creature, {_x, floor, _z} = place, height} <- @things do
      found = eventually(fn -> zone |> creatures_of(creature, place, 2.0) |> List.first() end, 10_000)
      assert found, "no #{creature} at #{inspect(place)}"
      {_, y, _} = found.entity.position

      assert y > floor - height / 2,
             "#{creature} at #{inspect(place)} is #{Float.round(floor - y, 2)} m in the floor"
    end
  end
end
