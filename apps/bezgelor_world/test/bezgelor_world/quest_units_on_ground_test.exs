defmodule BezgelorWorld.QuestUnitsOnGroundTest do
  @moduledoc """
  Designed quest units that a player can reach stand on the ground (#960, #1082, #1607, #1271).

  The generator (tools/designed_spawns/generate.py) put some units on their objective's marker
  ring at the marker's height. Where the marker is above the terrain (WorldLocation2 30951 of Burn
  the Vermin Out, 5360: 2.5 m over it) or below it (WorldLocation2 12815 of Skywatch Must Hold,
  4733: 10.6 m under the ground at Skywatch; WorldLocation2 13034 of The Justice Assembly, 4784:
  2.5 m under the ground at Kain's Camp, #1267), the ring units stood in the air or underground.
  The storm emitters of The Storm's Power (6576) stand on posts of the client's map (#3500).
  Each unit of these creatures must stand within `@tolerance` of the terrain under it
  (`BezgelorData.Terrain`, the client's heightmap; buildings and props are not in it).

  A unit added on a marker's ring to reach the step's count must stand where a player can: four stood on a rock face,
  a Splotted Splorg of "A Bad Snog" (6918) on one of 66 degrees (#4797).
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Terrain
  alias BezgelorWorld.DesignedSpawns

  @moduletag :terrain

  @tolerance 0.5

  # The steepest ground a ring unit may stand on, in degrees. Ours.
  @steepest 45

  # {world_id, creature ids, what the units are}
  @cases [
    {22, [30_817], "The Storm's Power (6576): storm emitters"},
    {51, [22_696, 22_697, 22_698, 22_699], "Burn the Vermin Out (5360): Alpha and Bravo turrets"},
    {51, [17_359, 17_361, 22_312, 22_313, 22_318],
     "Skywatch Must Hold (4733): the Skywatch foes"},
    {1061, [38_720], "Radiant Beta Down (7668): the Big Bored Barrel"},
    {1061, [58_758], "Yatish's Ultimatum (7404): the dead Falkrin at the bridge"},
    {51, [17_558, 17_559, 17_560],
     "The Justice Assembly (4784): the Cartel thugs at Kain's Camp"},
    {51,
     [17_638, 17_639, 17_640, 17_642, 17_643, 17_644, 17_659] ++
       [17_720, 17_729, 17_747, 17_760, 17_779, 17_780, 17_781],
     "The Darkspur town bullies of Gallow (4705)"},
    # (23523 stands on the floor of a house: `BezgelorWorld.CapturedUnitsOnGroundTest`)
    {51, [23_522, 23_524, 23_525, 23_526], "The Sunderstone Cowards (5359)"},
    {22, [26_232], "Delivering the Bad News (5914): the Rusthoof Corpse (#1290)"}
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

  for {world, name} <- [{22, "Olyssia"}, {51, "Alizar"}] do
    test "no unit of a marker's ring stands on a rock face (#{name})" do
      ring =
        for %{label: "top-up" <> _, position: [x, y, z]} = s <-
              DesignedSpawns.for_world(unquote(world)),
            ground = Terrain.height_at(unquote(world), x, z),
            # (in a cave or a house the terrain is not what it stands on)
            abs(y - ground) <= 1.0,
            do: {s.creature_id, slope(unquote(world), x, z), {x, z}}

      assert ring != []

      steep = for {_id, degrees, _at} = unit <- ring, degrees > @steepest, do: unit

      assert steep == [],
             "ring units on a rock face (creature, degrees, {x, z}): #{inspect(steep)}"
    end
  end

  # The ground's slope in degrees, from the heights 1 m to each side.
  defp slope(world, x, z) do
    dx = Terrain.height_at(world, x + 1, z) - Terrain.height_at(world, x - 1, z)
    dz = Terrain.height_at(world, x, z + 1) - Terrain.height_at(world, x, z - 1)
    :math.atan(:math.sqrt(dx * dx + dz * dz) / 2) * 180 / :math.pi()
  end
end
