defmodule BezgelorWorld.Spell.VoidThingsTest do
  @moduledoc """
  GitHub #1039: the Void hides creatures, not things (`BezgelorWorld.Planes.thing?/1`). With a wall, a cage or a floor
  gone from the client a player would walk through it or fall. Over every unit the server places: the captured and the
  designed ones of the open world, the instances' and the live events'.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Instances, LiveEventStages, Store}
  alias BezgelorWorld.{DesignedSpawns, LiveEvents, Planes}
  alias BezgelorWorld.Zone.{Creatures, SceneProps}

  @void {4, 4}

  # Creature2 unitRaceId of what has no life: none, and the UnitRace rows without a sound for drawing aggro.
  @lifeless_races [0, 37, 40, 268, 269, 270, 293]

  # Units whose row names no living race and that the Void hides all the same, looked at one by one (2026-12-23, and what was placed since, 2026-12-30): people,
  # beasts and bots whose row leaves the race out, and a few things nobody stands on or is held by (Contract Board
  # 69721, Enhancement Monitoring System 39116, the taxis' Lopp Caravans 25221 and 25417, the turrets 46317 and 46329,
  # Merchant Cache 39034, Frozen Mine 39703, Gizmo's Head 70330, Primal Air Anomaly 59392, Trapped Citizen 47571, Sensor Sweep 33156, the
  # Delivery Worker's Uniforms 67652 and 67866, Wilderrun Trap 49811, the shown mounts 68592 and 68594).
  # The instances have most of the fighters: both armies of the Siege of Tempest Refuge, bosses and robots of the raids,
  # the Giant Moodie Totem 25952 that War of the Wilds has destroyed, the bomb Unstable Node 67602, the turret 75645.
  @reviewed [
    13_697,
    13_746,
    14_209,
    16_649,
    20_358,
    21_286,
    21_292,
    21_478,
    21_512,
    21_549,
    21_553,
    21_554,
    21_555,
    22_161,
    22_162,
    22_172,
    22_173,
    22_174,
    22_176,
    22_204,
    22_205,
    22_206,
    22_231,
    22_247,
    24_501,
    24_503,
    25_221,
    25_378,
    25_417,
    25_579,
    25_580,
    25_604,
    25_605,
    25_606,
    25_952,
    26_070,
    26_481,
    26_708,
    28_330,
    28_468,
    29_056,
    29_057,
    30_071,
    30_726,
    31_320,
    32_267,
    32_268,
    33_156,
    33_195,
    33_962,
    34_054,
    34_316,
    35_683,
    35_945,
    37_351,
    37_354,
    38_207,
    38_414,
    38_510,
    39_034,
    39_116,
    39_703,
    39_888,
    40_366,
    40_376,
    40_377,
    40_660,
    40_661,
    41_517,
    41_518,
    41_521,
    41_605,
    41_606,
    41_607,
    42_617,
    43_138,
    43_139,
    46_317,
    46_329,
    47_413,
    47_571,
    48_639,
    49_395,
    49_811,
    50_472,
    50_724,
    51_190,
    51_509,
    51_511,
    51_512,
    51_533,
    51_535,
    51_536,
    51_540,
    51_542,
    51_578,
    51_580,
    51_583,
    51_584,
    51_586,
    51_587,
    51_588,
    51_590,
    51_989,
    51_990,
    52_827,
    52_828,
    54_032,
    54_706,
    54_771,
    55_066,
    56_106,
    56_174,
    56_184,
    59_253,
    59_254,
    59_392,
    59_945,
    62_051,
    62_324,
    62_428,
    62_575,
    63_107,
    63_618,
    65_997,
    66_085,
    67_602,
    67_652,
    67_866,
    68_282,
    68_592,
    68_594,
    68_859,
    69_130,
    69_721,
    70_330,
    72_114,
    72_116,
    75_630,
    75_631,
    75_632,
    75_645
  ]

  # What a player would walk through or fall off: Osun Door, Voreth Cage Door, Eldan Force Field, the two fence walls of
  # the Grim Slave Pen and a field of it, the platforms of quest 9194, Grancor's Cage.
  @solid [59_905, 31_496, 26_477, 17_373, 17_957, 17_931, 54_742, 46_289]

  defp unit(spawn_def),
    do: %{
      spawn_def: SceneProps.mark(spawn_def, spawn_def.creature_id),
      entity: %{creature_id: spawn_def.creature_id}
    }

  defp hidden?(spawn_def), do: not Planes.shows?(@void, unit(spawn_def))

  # `%{creature_id, entity_type, ...}` of every unit the server places.
  defp placed do
    worlds =
      Enum.uniq(
        Enum.map(Store.get_all_spawn_zones(), & &1.world_id) ++ Map.keys(DesignedSpawns.all())
      )

    open_world =
      for world <- worlds, {:ok, defs, _designed} <- [Creatures.world_spawn_defs(world)], do: defs

    instances =
      for instance <- Instances.all(),
          difficulty <- [:normal, :veteran],
          do: Instances.spawns(instance, difficulty)

    # (a public event's stages, and what a holiday puts up in the open world, whether it is on or not)
    stages = for id <- Map.keys(LiveEventStages.all()), do: LiveEventStages.units(id)
    holidays = for %{id: id} <- LiveEvents.definitions(), do: LiveEvents.event_spawn_defs(id)
    assert Enum.any?(List.flatten(holidays)), "no holiday places a unit"

    List.flatten([open_world, instances, stages, holidays])
  end

  defp row(id) do
    case Store.get(:creatures, id) do
      {:ok, row} -> row
      _ -> nil
    end
  end

  test "no unit without life is hidden but those looked at" do
    placed = placed()
    assert length(placed) > 10_000

    hidden = placed |> Enum.filter(&hidden?/1) |> Enum.map(& &1.creature_id) |> Enum.uniq()
    assert length(hidden) > 5_000, "creatures are not hidden"

    lifeless = Enum.filter(hidden, &(row(&1) == nil or row(&1).race_id in @lifeless_races))

    unknown =
      for id <- Enum.sort(lifeless -- @reviewed),
          do: "#{id} #{inspect(row(id) && Map.get(row(id), :name))}"

    assert unknown == [],
           "the Void would hide these, which have no living race. A creature: add it to @reviewed. Something a player " <>
             "stands on or is held by: `Planes.thing?/1` has to know it.\n" <>
             Enum.join(unknown, "\n")
  end

  test "what a player would walk through or fall off stays, as it is placed" do
    by_id = Enum.group_by(placed(), & &1.creature_id)

    for id <- @solid do
      assert [_ | _] = units = by_id[id], "#{id} is not placed any more"
      refute Enum.any?(units, &hidden?/1), "#{id} is hidden"
    end
  end

  # (scripts and spells spawn them, so they are not among the placed units)
  test "what holds a player until it is destroyed stays: the Intestinal Wall, Kuralak's Pulsating Cocoon, the Tether Anchors" do
    for id <- [48_283, 53_535, 33_916, 58_782] do
      unit = %{spawn_def: %{entity_type: 0}, entity: %{creature_id: id}}
      assert row(id).race_id in @lifeless_races
      assert Planes.shows?(@void, unit), "#{id} is hidden"
    end
  end

  test "the anchor a Tether placed stays, whichever row it has: a Warrior's of the higher tiers too" do
    # Creature2 50698 "Warrior - Tether Anchor - Tier 4", and the anchors other Tethers name
    for id <- [33_916, 50_698, 52_279, 52_281, 52_283, 56_951] do
      spawn_def = %{entity_type: 0, tether_anchor: 1}
      unit = %{spawn_def: spawn_def, entity: %{creature_id: id}}
      assert Planes.shows?(@void, unit), "the anchor #{id} is hidden from who it holds"
    end
  end

  test "a unit a script opens and shuts as a door stays, whatever its row says" do
    # (a Yeti's row)
    yeti = %{spawn_def: %{entity_type: 0}, entity: %{creature_id: 11_441}}
    refute Planes.shows?(@void, yeti)

    for open <- [true, false],
        do: assert(Planes.shows?(@void, Map.put(yeti, :door_open, open)), inspect(open))
  end

  test "a thing is seen in every plane and sees its own: used from the Void, and no danger there" do
    wall = %{spawn_def: %{entity_type: 0}, entity: %{creature_id: 17_373}}
    assert Planes.of_creature(wall) == {0xFF, 1}

    player = %{type: :player, planes: @void}
    thing = %{type: :creature, planes: Planes.of_creature(wall)}
    assert Planes.reaches?(player, thing)
    refute Planes.reaches?(thing, player)
    assert Planes.reaches?(thing, %{type: :player, planes: Planes.world()})
  end
end
