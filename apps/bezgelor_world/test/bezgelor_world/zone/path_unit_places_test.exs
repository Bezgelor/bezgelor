defmodule BezgelorWorld.Zone.PathUnitPlacesTest do
  @moduledoc """
  The units of path missions the spawn generator stands in a ring round the client's marker: where the client's map has
  the ground at another height, or a rock, a wall or a tree on the spot, `CORRECTED_PLACES` of
  `tools/designed_spawns/generate.py` stands them on free ground. The heights are those of the client's map
  (`tools/placement_check`).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  defp places(world, creature_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

    for d <- defs, d.creature_id == creature_id do
      case d.position do
        [x, y, z] -> {x, y, z}
        {_, _, _} = p -> p
      end
    end
  end

  defp near(places, {cx, cz}, r),
    do: Enum.filter(places, fn {x, _, z} -> :math.sqrt((x - cx) ** 2 + (z - cz) ** 2) <= r end)

  defp apart?(places) do
    for {{ax, _, az}, i} <- Enum.with_index(places),
        {{bx, _, bz}, j} <- Enum.with_index(places),
        i < j,
        reduce: true do
      ok -> ok and :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2) > 5.0
    end
  end

  test "Watching the Sisters (2347): the twelve Stealthed Base Stations stand on the ground" do
    all = places(22, 39_876)
    assert length(all) == 12

    # The marker itself lies 5 to 8 m under the hill.
    hill = near(all, {1734.3, -4197.2}, 30.0)
    assert length(hill) == 6
    for {_, y, _} = at <- hill, do: assert(y > -762.5 and y < -760.0, inspect(at))
    assert apart?(all)
  end

  test "Eyes on the Osun (3205): the two at the fort stand on its ground, not in the air or in the gate" do
    all = places(51, 53_771)
    assert length(all) == 6

    fort = near(all, {5890.9, -1811.5}, 30.0)
    assert length(fort) == 2
    for {_, y, _} = at <- fort, do: assert(y < -883.0, inspect(at))
    assert apart?(all)
  end

  test "each stays inside a circle the client's map marks for its mission" do
    for {world, creature_id, ids} <- [
          {22, 39_876, [32_015, 32_018]},
          {51, 53_771, [42_266, 42_267, 42_268, 42_269]},
          {22, 29_633, [38_507]},
          {1061, 47_886, [32_714]},
          {1061, 47_888, [32_714]},
          {1061, 50_505, [31_403]}
        ] do
      circles =
        for id <- ids do
          {:ok, w} = Store.get_world_location(id)
          w
        end

      assert [_ | _] = units = places(world, creature_id)

      for {x, _, z} = at <- units do
        assert Enum.any?(circles, fn w ->
                 :math.sqrt((x - w.position0) ** 2 + (z - w.position2) ** 2) <= w.radius
               end),
               "#{creature_id} at #{inspect(at)}"
      end
    end
  end
end
