defmodule BezgelorWorld.Shiphand.DeepSpaceFloorTest do
  @moduledoc """
  Deep Space Exploration: what a step asks for stands where a player can stand. Half of the Life Support Systems hung over no
  floor at all and the rest 5 m up or higher, the Engine Valves hung 8 to 10 m over the Engine Room, and eleven of the
  hall's 25 Steelfin stood outside its walls, so the mission could not be finished on foot.

  The floors are the client's collision below each unit, read with tools/placement_check; the numbers stand here so that
  the test needs no client files. On the ship on end each is a ledge that, by the floors, a player can reach from where the group lands.
  """
  use ExUnit.Case, async: true

  # {phase, creature, x, z, floor}
  @floors [
    # The ship on end: eight Life Support Systems, two Terramaws and two parasites.
    {1, 48_994, 1043.0, 1081.5, 27.26},
    {1, 49_799, 1028.0, 1131.0, 25.17},
    {1, 48_994, 1023.5, 1144.5, 32.84},
    {1, 49_799, 1022.0, 1120.0, 35.75},
    {1, 48_994, 1022.0, 1097.5, 35.54},
    {1, 49_799, 1022.0, 1080.0, 33.86},
    {1, 48_994, 1032.5, 1059.0, 22.87},
    {1, 49_799, 1043.0, 1059.0, 25.9},
    {1, 50_024, 1032.5, 1106.5, 17.15},
    {1, 50_024, 1028.0, 1121.5, 25.56},
    {1, 48_750, 1023.5, 1103.5, 32.84},
    {1, 48_750, 1029.5, 1080.0, 19.61},
    # The Steel Serpent: the Steelfin by the Security Interface, the parts of Engineer Clamp.
    {2, 48_738, -492.28, -483.81, -88.13},
    {2, 48_702, -492.28, -479.81, -88.13},
    {2, 48_702, -502.28, -471.81, -88.41},
    {2, 48_705, -506.28, -481.81, -88.41},
    {2, 48_705, -502.28, -491.81, -88.03},
    {2, 48_708, -492.28, -491.81, -88.41},
    {2, 49_073, -654.0, -604.0, -88.4},
    {2, 49_074, -672.0, -586.0, -88.13},
    {2, 49_075, -706.0, -588.0, -88.5},
    {2, 49_076, -714.0, -616.0, -88.5},
    {2, 49_073, -688.0, -630.0, -88.41},
    {2, 49_074, -666.0, -632.0, -88.41},
    # The hall: six packs of four, the Goliath, the eight guns.
    {4, 48_713, -461.38, -592.94, -88.41},
    {4, 48_714, -465.38, -588.94, -88.51},
    {4, 48_738, -469.38, -592.94, -88.41},
    {4, 48_702, -465.38, -596.94, -88.41},
    {4, 48_714, -531.38, -556.94, -88.41},
    {4, 48_738, -535.38, -552.94, -88.51},
    {4, 48_702, -539.38, -556.94, -88.26},
    {4, 48_706, -535.38, -560.94, -88.41},
    {4, 48_738, -593.38, -596.94, -88.4},
    {4, 48_702, -597.38, -592.94, -88.26},
    {4, 48_706, -601.38, -596.94, -88.4},
    {4, 48_740, -597.38, -600.94, -88.4},
    {4, 48_702, -593.38, -620.94, -88.4},
    {4, 48_706, -597.38, -616.94, -88.4},
    {4, 48_740, -601.38, -620.94, -88.4},
    {4, 48_742, -597.38, -624.94, -88.17},
    {4, 48_706, -523.38, -696.94, -88.4},
    {4, 48_740, -527.38, -692.94, -88.4},
    {4, 48_742, -531.38, -696.94, -88.26},
    {4, 48_762, -527.38, -700.94, -88.4},
    {4, 48_740, -493.38, -660.94, -88.26},
    {4, 48_742, -497.38, -656.94, -88.41},
    {4, 48_762, -501.38, -660.94, -88.41},
    {4, 48_705, -497.38, -664.94, -88.41},
    {4, 49_406, -537.38, -596.94, -88.5},
    {4, 69_770, -491.38, -610.94, -88.35},
    {4, 69_770, -517.38, -582.94, -88.35},
    {4, 69_770, -563.38, -586.94, -88.51},
    {4, 69_770, -581.38, -606.94, -87.86},
    {4, 69_770, -583.38, -624.94, -88.09},
    {4, 69_770, -535.38, -660.94, -88.51},
    {4, 69_770, -521.38, -672.94, -87.85},
    {4, 69_770, -495.38, -636.94, -88.5},
    # The ship upside down: five valves, four boarders, eight Terramaws.
    {8, 48_992, -988.5, 1151.1, -22.25},
    {8, 48_992, -1006.5, 1173.1, -23.12},
    {8, 48_992, -1030.5, 1167.1, -23.24},
    {8, 48_992, -1042.5, 1133.1, -22.29},
    {8, 48_992, -1006.5, 1123.1, -22.82},
    {8, 48_738, -992.5, 1151.1, -22.26},
    {8, 48_713, -1018.5, 1169.1, -23.14},
    {8, 48_714, -1040.5, 1151.1, -23.25},
    {8, 48_702, -1016.5, 1133.1, -22.27},
    {8, 50_024, -996.0, 1022.0, -14.44},
    {8, 50_024, -1020.0, 1078.0, -15.01},
    {8, 50_024, -1042.0, 1088.0, -15.11},
    {8, 50_024, -1100.0, 1076.0, -15.34},
    {8, 50_024, -1118.0, 1050.0, -15.34},
    {8, 50_024, -1048.0, 968.0, -23.16},
    {8, 50_024, -1042.0, 940.0, -23.16},
    {8, 50_024, -986.0, 950.0, -23.16}
  ]

  test "every unit of the four places stands on the floor there" do
    spawns = BezgelorData.Instances.for_world(2188)["spawns"]

    off =
      for {phase, creature, x, z, floor} <- @floors,
          ys =
            for(
              s <- spawns,
              s["phase"] == phase,
              [^x, y, ^z] <- [s["position"]],
              creature(s) == creature,
              do: y
            ),
          not match?([_], ys) or abs(hd(ys) - floor) > 0.05,
          do: {phase, creature, {x, z}, heights: ys, floor: floor}

    assert off == [], "not on the floor: #{inspect(off, pretty: true)}"
  end

  test "no unit of these steps stands anywhere else" do
    counts =
      BezgelorData.Instances.for_world(2188)["spawns"]
      |> Enum.frequencies_by(&{&1["phase"], creature(&1)})

    for {{phase, creature} = key, n} <- Enum.frequencies_by(@floors, &{elem(&1, 0), elem(&1, 1)}),
        do:
          assert(
            counts[key] == n,
            "phase #{phase}: #{counts[key]} of creature #{creature}, not #{n}"
          )
  end

  defp creature(%{"creature_id" => %{"normal" => id}}), do: id
  defp creature(%{"creature_id" => id}), do: id
end
