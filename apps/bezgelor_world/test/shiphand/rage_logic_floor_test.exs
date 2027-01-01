defmodule BezgelorWorld.Shiphand.RageLogicFloorTest do
  @moduledoc """
  GitHub #3997: twenty of Rage Logic's enemies hung 1 to 5.5 m over the ground, at the height of their sightings. A
  creature that hunts a player runs straight from where it stands to the player here (world 1627 has no terrain file,
  `Zone.ChaseTerrain`), so one that starts in the air comes down only as it arrives.

  The floors are the client's collision (terrain, walkway or rock) straight below each unit, read with
  tools/placement_check; the numbers stand here so that the test needs no client files.
  """
  use BezgelorWorld.ScriptCase, async: false
  import BezgelorWorld.ShiphandHelpers

  alias BezgelorWorld.Scripts.{RageLogic, RageLogicAsteroid, RageLogicSpeeders}
  alias BezgelorWorld.Zone.{CreatureCombat, Instance}

  @swarmer 32_302
  @exterminator 32_324

  # {phase, creature, x, z, floor}
  @floors [
    {1, 32_302, -177, 38, -704.5625},
    {1, 32_302, -78, -8, -724.5},
    {1, 32_302, 0, 21, -707.5625},
    {1, 32_324, -96, -52, -718.625},
    {1, 32_324, 133, -91, -696.4375},
    {1, 32_322, -168, -149, -710.375},
    {1, 32_322, -167, -53, -708.3125},
    # (on the walkway; the ground is 4.2 m under it)
    {1, 32_322, -107, -172, -699.6929},
    {1, 32_322, -44, -146, -704.5},
    {1, 32_322, -20, -1, -715.375},
    {1, 32_322, -11, -70, -707.4375},
    {1, 32_322, 2, 137, -690.375},
    {1, 32_322, 103, -93, -702.6875},
    {1, 32_322, 159, 39, -703.75},
    {1, 32_322, 329, -41, -744.875},
    {2, 43_276, 208, -103, -761.0288},
    # (on a rock; the factory's floor is 2 m under its top)
    {2, 43_276, 72, 167, -815.12},
    {2, 43_284, -88, -139, -816.1779},
    {2, 43_273, -16, -78, -816.0224},
    {2, 32_325, -16, 2, -815.0632}
  ]

  test "the twenty enemies whose sightings hang in the air stand on the floor below them" do
    spawns = BezgelorData.Instances.for_world(1627)["spawns"]

    off =
      for {phase, creature, x, z, floor} <- @floors,
          at = Enum.filter(spawns, &match?(%{"phase" => ^phase, "position" => [^x, _, ^z]}, &1)),
          ys =
            for(
              %{"creature_id" => %{"normal" => ^creature}, "position" => [_, y, _]} <- at,
              do: y
            ),
          not match?([_], ys) or abs(hd(ys) - floor) > 0.05,
          do: {creature, {x, z}, heights: ys, floor: floor}

    assert off == [], "not on the floor: #{inspect(off, pretty: true)}"
  end

  # A line of 18 m over open ground from where the creature stands: its direction (x, z), the floor every 3 m and how far
  # it comes at the least: the Swarmer shoots from 15 m, the Exterminator strikes from 5 m.
  for {name, creature, {x, z}, {dx, dz}, least, floors} <- [
        {"Swarmer", @swarmer, {-177, 38}, {0.5, 0.8660}, 2.5,
         [-704.56, -703.88, -703.25, -702.55, -701.9, -701.25, -700.6]},
        {"Exterminator", @exterminator, {-96, -52}, {-0.8660, 0.5}, 6.0,
         [-718.62, -718.69, -718.77, -718.88, -719.05, -719.15, -719.4]}
      ] do
    test "a #{name} that hunts a player stays on the ground" do
      {x, z, floors} = {unquote(x), unquote(z), unquote(floors)}

      zone =
        start_zone(
          scripts: [
            {:map, :all, RageLogic, nil},
            {:map, :all, RageLogicAsteroid, nil},
            {:map, :all, RageLogicSpeeders, nil},
            {:public_event, [214], RageLogic.Event, nil}
          ]
        )

      player = enter_sturdy(zone, connection(), position: wl(24_958), id: 7_701)
      assert eventually(fn -> event(zone, 213) end, 30_000)
      advance(zone, 213, 781)
      assert eventually(fn -> match?(%{status: :active}, event(zone, 214)) end, 30_000)

      find = fn ->
        Enum.find(
          creatures_of(zone, unquote(creature), {x / 1, -710.0, z / 1}, 30.0),
          &match?({^x, _, ^z}, whole(&1.entity.position))
        )
      end

      assert eventually(find, 30_000), "no #{unquote(name)} at #{inspect({x, z})}"
      guid = find.().entity.guid

      # {metres run along the line, metres over the floor there}
      over = fn {cx, cy, cz} ->
        along = (cx - x) * unquote(dx) + (cz - z) * unquote(dz)
        {Float.round(along, 1), Float.round(cy - floor_at(floors, along), 2)}
      end

      standing = over.(Instance.get_creature(zone, guid).entity.position)
      move(zone, player, {x + 18 * unquote(dx), List.last(floors), z + 18 * unquote(dz)})
      damage(zone, guid, player, 1)

      run = [standing | hunt(zone, guid, over, unquote(least))]
      {farthest, _} = Enum.max(run)
      assert farthest > unquote(least), "it did not come in 30 s: #{inspect(run)}"
      off = Enum.reject(run, fn {_, over} -> abs(over) < 0.3 end)
      assert off == [], "off the ground, {metres run, metres over it}: #{inspect(off)}"
    end
  end

  # What a hunting creature runs, until it is more than `least` metres on its way. Each leg is worked out from its start to its end, whenever
  # the look at it comes: a look that is late on a busy machine changes nothing.
  defp hunt(
         zone,
         guid,
         over,
         least,
         seen \\ [],
         deadline \\ System.monotonic_time(:millisecond) + 30_000
       ) do
    creature = Instance.get_creature(zone, guid)
    now = System.monotonic_time(:millisecond)

    times =
      case Map.get(creature, :move) do
        %{started_at: started, arrives_at: arrives} ->
          Enum.to_list(started..arrives//50) ++ [arrives]

        _ ->
          [now]
      end

    seen =
      Enum.uniq(seen ++ Enum.map(times, &over.(CreatureCombat.current_position(creature, &1))))

    if now > deadline or Enum.any?(seen, fn {along, _} -> along > least end) do
      seen
    else
      Process.sleep(50)
      hunt(zone, guid, over, least, seen, deadline)
    end
  end

  defp whole({x, y, z}), do: {round(x), y, round(z)}

  defp floor_at(floors, along) do
    along = along |> max(0.0) |> min(17.99)
    i = trunc(along / 3)
    a = Enum.at(floors, i)
    a + (Enum.at(floors, i + 1) - a) * (along / 3 - i)
  end
end
