defmodule BezgelorWorld.CapturedUnitsOnGroundTest do
  @moduledoc """
  Captured units that hung in the air stand on the ground (#3812, #2274). The capture has some units
  2 to 10 m over the terrain with nothing under them in the client's map (a Colossal Gronyx 7.3 m up,
  a Snowswept Yeti 4.3 m); `designed_spawn_moves.json` lowers them. The client lowers a unit onto the
  terrain by 2 m at most, so it drew them in the air.

  The units checked are the lowered ones that stand on the terrain; those lowered onto a floor or a
  prop are not in it (`BezgelorData.Terrain` is the ground alone). `tools/placement_check` checks both.
  The ruins of Elderoot Refuge (`designed_scenery.json`) are checked the same way.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Terrain
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.Creatures

  @moduletag :terrain

  @tolerance 1.0

  # {world_id, creature_id, {x, z}}
  @lowered [
    {22, 30_266, {-2265.792, -3203.842}},
    {22, 31_931, {-1520.695, -484.448}},
    {22, 27_505, {1281.349, -2109.656}},
    {22, 61_957, {2612.921, -4544.222}},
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
    {1061, 47_457, {1209.817, 287.423}},
    {1061, 49_369, {2146.517, -1150.655}},
    {1061, 48_145, {1908.304, -1197.228}},
    {1061, 49_369, {1827.265, -1166.724}},
    {1061, 55_000, {3878.966, -3868.751}},
    {1061, 54_997, {3479.547, -3936.493}},
    {1061, 47_186, {3055.649, 2977.203}},
    {1061, 54_857, {4364.972, -4641.479}}
  ]

  for {world, units} <- Enum.group_by(@lowered, &elem(&1, 0)) do
    test "the lowered units of world #{world} stand on the ground" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(unquote(world))

      heights =
        for {_, creature, {x, z}} <- unquote(Macro.escape(units)) do
          at =
            for %{creature_id: ^creature, position: [px, py, pz]} <- defs,
                abs(px - x) < 0.01 and abs(pz - z) < 0.01,
                do: Float.round(py - Terrain.height_at(unquote(world), x, z), 2)

          {creature, {x, z}, at}
        end

      assert Enum.reject(heights, &match?({_, _, [_ | _]}, &1)) == [], "units that are not there"

      off = Enum.filter(heights, fn {_, _, at} -> Enum.any?(at, &(abs(&1) > @tolerance)) end)
      assert off == [], "metres over the terrain (creature, {x, z}): #{inspect(off)}"
    end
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
    off = Enum.filter(ruins, fn {_, _, height} -> height > @tolerance end)
    assert off == [], "metres over the terrain (creature, {x, z}): #{inspect(off)}"
  end
end
