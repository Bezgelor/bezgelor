defmodule BezgelorWorld.Scripts.BarHooligansWayTest do
  @moduledoc "Where a Bar Hooligan runs once he has given in (`BezgelorWorld.Scripts.BarHooligans.way/2`)."
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Terrain, Water}
  alias BezgelorWorld.Scripts.BarHooligans

  @moduletag :terrain

  @sides [{1.0, 0.0}, {-1.0, 0.0}, {0.0, 1.0}, {0.0, -1.0}]
  # In the open, and at the fire, where the ground is broken.
  @open {4686.5, -937.1, -668.5}
  @fire {4626.0, -936.5, -636.0}

  test "away from the player for 32 m, where the ground is open" do
    for side <- @sides do
      way = way(@open, side)
      [{first, across}, {last, across_at_the_end}] = along([hd(way), List.last(way)], @open, side)
      assert_in_delta first, -2.0, 0.01, "from a player at #{inspect(side)}"
      assert_in_delta last, -32.0, 0.01, "from a player at #{inspect(side)}"
      assert_in_delta across, 0.0, 0.01
      assert_in_delta across_at_the_end, 0.0, 0.01
    end
  end

  test "another way of the same length, where that one is broken" do
    # The eighth step straight east drops 2.125 m. Thaw accepts at most 1.5 m per step.
    {x, _, z} = @fire
    high = Terrain.height_at(51, x + 14.0, z)
    low = Terrain.height_at(51, x + 16.0, z)
    assert is_number(high) and is_number(low) and high - low > 1.5, "the straight way needs a drop"

    side = {-1.0, 0.0}
    path = way(@fire, side)
    [{first, aside}] = along([hd(path)], @fire, side)
    assert abs(aside) > 1.0 and first > -2.0, "he runs straight on"
    assert length(path) == 16
    refute Enum.any?(path, &wet?/1)
  end

  test "every captured hooligan has a whole way from every side, and none leads into water" do
    hooligans =
      for zone <- Store.get_all_spawn_zones(),
          s <- zone.creature_spawns,
          s.creature_id in [20_444, 20_445],
          do: point(s.position)

    assert length(hooligans) == 22

    for from <- hooligans, side <- @sides do
      way = way(from, side)

      assert length(way) == 16,
             "#{length(way)} points from #{inspect(from)}, player #{inspect(side)}"

      assert Enum.filter(way, &wet?/1) == [], "through water from #{inspect(from)}"
    end
  end

  test "none from a place off the ground: he goes from where he stands" do
    {x, y, z} = @open
    assert way({x, y + 5.0, z}, {1.0, 0.0}) == []
  end

  # The way from a player 1 m to that side of him.
  defp way({x, y, z} = from, {dx, dz}), do: BarHooligans.way(from, {x + dx, y, z + dz})

  # The points as metres toward the player's side, and across it.
  defp along(points, {x, _, z}, {dx, dz}) do
    for {px, _, pz} <- points,
        do: {(px - x) * dx + (pz - z) * dz, (px - x) * dz - (pz - z) * dx}
  end

  defp wet?(at), do: match?({:ok, depth} when depth > 0.3, Water.depth(51, at))

  defp point({_, _, _} = at), do: at
  defp point([x, y, z]), do: {x, y, z}
end
