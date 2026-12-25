defmodule BezgelorWorld.QuestUnitsOnGroundTest do
  @moduledoc """
  Designed quest units that a player can reach stand on the ground (#960, #1082, #1607, #1271).

  The generator (tools/designed_spawns/generate.py) put some units on their objective's marker
  ring at the marker's height. Where the marker is below the terrain (WorldLocation2 23696 of
  The Storm's Power, 6576: 24 m under the ground the players stand on) or above it (WorldLocation2
  30951 of Burn the Vermin Out, 5360: 2.5 m over it; WorldLocation2 12815 of Skywatch Must Hold,
  4733: 10.6 m under the ground at Skywatch; WorldLocation2 13034 of The Justice Assembly, 4784:
  2.5 m under the ground at Kain's Camp, #1267), the ring units stood underground or in the air.
  Each unit of these creatures must stand within `@tolerance` of the terrain under it
  (`BezgelorData.Terrain`, the client's heightmap; buildings and props are not in it).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Terrain
  alias BezgelorWorld.DesignedSpawns

  @moduletag :terrain

  @tolerance 0.5

  # {world_id, creature ids, what the units are}
  @cases [
    {22, [30_817, 30_818, 30_819, 30_820, 30_821], "The Storm's Power (6576): storm emitters"},
    {51, [22_696, 22_697, 22_698, 22_699], "Burn the Vermin Out (5360): Alpha and Bravo turrets"},
    {51, [17_359, 17_361, 22_312, 22_313, 22_318],
     "Skywatch Must Hold (4733): the Skywatch foes"},
    {1061, [38_720], "Radiant Beta Down (7668): the Big Bored Barrel"},
    {1061, [58_758], "Yatish's Ultimatum (7404): the dead Falkrin at the bridge"},
    {51, [17_558, 17_559, 17_560], "The Justice Assembly (4784): the Cartel thugs at Kain's Camp"}
  ]

  for {world, creatures, what} <- @cases do
    test "#{what} stand on the ground (world #{world})" do
      spawns =
        for s <- DesignedSpawns.for_world(unquote(world)),
            s.creature_id in unquote(creatures),
            do: s

      assert spawns != [],
             "no designed spawns for #{inspect(unquote(creatures))} in world " <>
               "#{unquote(world)}"

      off =
        Enum.flat_map(spawns, fn %{creature_id: id, position: [x, y, z]} ->
          ground = Terrain.height_at(unquote(world), x, z)

          if ground == nil or abs(y - ground) > @tolerance,
            do: [{id, Float.round(y, 2), ground && Float.round(ground, 2), {x, z}}],
            else: []
        end)

      assert off == [],
             "units off the ground (creature, y, terrain, {x, z}): #{inspect(off)}"
    end
  end
end
