defmodule BezgelorWorld.CapturedUnitsOnGroundTest do
  @moduledoc """
  Captured units that hung in the air stand on the ground (#3812, #2274). The capture has some units
  2 to 10 m over the terrain with nothing under them in the client's map (a Colossal Gronyx 7.3 m up,
  a Snowswept Yeti 4.3 m); `designed_spawn_moves.json` lowers them. The client lowers a unit onto the
  terrain by 2 m at most, so it drew them in the air.

  `BezgelorData.Terrain` is the ground alone. The units lowered onto a floor or a prop are checked
  against the height `tools/placement_check` found for it in the client's map.
  The ruins of Elderoot Refuge (`designed_scenery.json`) are checked against the terrain.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{IdleWander, Terrain, Water}
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.Creatures

  @moduletag :terrain

  @tolerance 0.1
  # One of the ruins that were not moved is 0.77 m over the terrain; the client lowers that much itself.
  @ruins_tolerance 1.0

  # {world_id, creature_id, {x, z}}
  @lowered [
    {22, 31_931, {-1520.695, -484.448}},
    {22, 27_505, {1281.349, -2109.656}},
    {51, 26_003, {2242.85, 1025.566}},
    {51, 26_861, {3554.268, 1230.724}},
    {51, 16_665, {5508.713, -2823.598}},
    {51, 71_965, {6886.38, -2503.11}},
    {426, 13_118, {4566.415, -5544.462}},
    {990, 27_449, {-588.265, -3604.237}},
    {990, 29_870, {-2.894, -3540.993}},
    {1061, 52_840, {412.816, -4478.085}},
    {1061, 52_840, {420.623, -4472.542}},
    {1061, 46_459, {-738.9, -3853.84}},
    {1061, 46_459, {-397.913, -3776.512}},
    {1061, 49_369, {2146.517, -1150.655}},
    {1061, 48_145, {1908.304, -1197.228}},
    {1061, 49_369, {1827.265, -1166.724}},
    {1061, 55_000, {3878.966, -3868.751}},
    {1061, 54_997, {3479.547, -3936.493}},
    {1061, 47_186, {3055.649, 2977.203}},
    {1061, 54_857, {4364.972, -4641.479}}
  ]

  # {world_id, creature_id, {x, z}, the floor's height}
  @on_floors [
    {22, 23_977, {-4582.715, -2041.042}, -858.316},
    {22, 48_935, {2727.826, -2773.265}, -684.79},
    {22, 61_957, {2612.921, -4544.222}, -772.121},
    {51, 23_523, {2264.325, -322.152}, -995.059},
    {1061, 47_457, {1209.817, 287.423}, -954.403},
    {1061, 47_775, {1576.426, 1864.841}, -698.655},
    {1061, 38_079, {2699.715, -1182.956}, -1014.224}
  ]

  for {world, units} <- Enum.group_by(@lowered, &elem(&1, 0)) do
    test "the lowered units of world #{world} stand on the ground, not in water" do
      world = unquote(world)

      heights =
        for {_, creature, {x, z} = place} <- unquote(Macro.escape(units)) do
          ground = Terrain.height_at(world, x, z)

          {creature, place,
           for(y <- heights_of(world, creature, place), do: Float.round(y - ground, 2))}
        end

      missing = for {creature, place, []} <- heights, do: {creature, place}
      assert missing == [], "no such unit there (creature, {x, z}): #{inspect(missing)}"

      off = Enum.filter(heights, fn {_, _, at} -> Enum.any?(at, &(abs(&1) > @tolerance)) end)
      assert off == [], "metres over the terrain (creature, {x, z}): #{inspect(off)}"

      wet =
        for {_, creature, {x, z}} <- unquote(Macro.escape(units)),
            {:ok, depth} <- [Water.depth(world, {x, Terrain.height_at(world, x, z), z})],
            depth > 0.0,
            do: {creature, {x, z}, Float.round(depth, 2)}

      assert wet == [], "lowered under water (creature, {x, z}, metres): #{inspect(wet)}"
    end
  end

  test "the units lowered onto a floor or a prop stand at its height" do
    off =
      for {world, creature, place, floor} <- @on_floors,
          heights = heights_of(world, creature, place),
          not match?([y] when abs(y - floor) < 0.01, heights),
          do: {creature, place, heights, floor}

    assert off == [], "not on the floor (creature, {x, z}, heights, floor): #{inspect(off)}"
  end

  # A unit in the air had no walk. One on the ground is chosen as others of its kind are (`tools/idle_wander`).
  test "those of them who walk about do so from where they stand now" do
    places =
      for({world, creature, place} <- @lowered, do: {world, creature, place}) ++
        for {world, creature, place, _floor} <- @on_floors, do: {world, creature, place}

    walks =
      for {world, creature, {x, z} = place} <- places,
          {{^creature, wx, wy, wz}, _walk} <- Map.get(IdleWander.all(), world, %{}),
          abs(wx - x) < 0.01 and abs(wz - z) < 0.01,
          do: {creature, place, wy, heights_of(world, creature, place)}

    assert length(walks) >= 10, "who walks: #{inspect(walks)}"
    off = Enum.reject(walks, fn {_, _, y, heights} -> y in heights end)

    assert off == [],
           "a walk nobody finds (creature, {x, z}, its height, the unit's): #{inspect(off)}"
  end

  test "the Strawgrazer Calf captured twice in one place is there once, the lower one" do
    assert [y] = heights_of(22, 36_127, {-2275.959, -1604.985})
    assert y < -928.0, "the calf that hangs in the air is left, at #{y}"
  end

  # Lowered 2 m under its marker, the unit is no longer found on it, which is what gives a unit its facing.
  test "the unit of quest 9052 lowered under its marker (WorldLocation2 41431) faces as the marker does" do
    assert [%{rotation: [yaw | _]}] =
             for(
               %{creature_id: 52_555, quest_id: 9052} = s <- DesignedSpawns.for_world(1061),
               do: s
             )

    assert_in_delta yaw, 0.538339, 0.0001
  end

  test "the fallen, the settlers, the scorched keepers and the fires of Elderoot Refuge are not in the air (#2274)" do
    # The crown of Elderoot burns and the ships fly; two units stand on the refuge's platform.
    platform = [{-516.4637, -3316.1042}, {-511.5, -3321.5}]

    creatures =
      [28_826, 46_049, 51_365] ++
        Enum.to_list(46_016..46_022) ++
        Enum.to_list(46_054..46_056) ++ Enum.to_list(46_754..46_757)

    ruins =
      for %{creature_id: id, position: [x, y, z]} <- DesignedSpawns.for_world(990),
          id in creatures,
          {x, z} not in platform,
          do: {id, {x, z}, Float.round(y - Terrain.height_at(990, x, z), 2)}

    assert length(ruins) > 30
    off = Enum.filter(ruins, fn {_, _, height} -> height > @ruins_tolerance end)
    assert off == [], "metres over the terrain (creature, {x, z}): #{inspect(off)}"
  end

  # The heights of the units of `creature` in `world` at `{x, z}`.
  defp heights_of(world, creature, {x, z}) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

    for %{creature_id: ^creature, position: [px, py, pz]} <- defs,
        abs(px - x) < 0.01 and abs(pz - z) < 0.01,
        do: py
  end
end
