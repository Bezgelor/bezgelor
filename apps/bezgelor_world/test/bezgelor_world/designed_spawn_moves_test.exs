defmodule BezgelorWorld.DesignedSpawnMovesTest do
  @moduledoc """
  Captured units moved where a player can reach them (`BezgelorWorld.DesignedSpawns.apply_moves/2`).
  Production reports 7 and 9 (bez-in1x): in "Last Resistance" (5594) the Ship Controls that launch
  the transport ship floated 6 m above the Megatech Station dock, on a ship the world data lacks,
  and no player could use them.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.Creatures

  @ship_controls 39962
  # Where the player of report 7 stood on the dock, and the reach the client gives the controls.
  @reporter [-8021.9, -926.6, -1277.7]
  @client_reach 5.0

  defp dist(a, b),
    do: a |> Enum.zip(b) |> Enum.map(fn {x, y} -> (x - y) ** 2 end) |> Enum.sum() |> :math.sqrt()

  test "the Ship Controls of Last Resistance stand on the dock, within the client's reach of the reporting player" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(870)
    assert [controls] = for(d <- defs, d.creature_id == @ship_controls, do: d)

    [_, y, _] = controls.position
    assert_in_delta y, -926.6, 0.01
    assert dist(controls.position, @reporter) < @client_reach
  end

  # #1556: the capture hangs the datacube "Explosive Energy" (Creature2 30355, Larallen Highlands) 20.8 m
  # above the ground, over a Water Geyser (31598, an object with no spline and no activate spell) that in
  # retail presumably carried the player up; the server has no such launch, so no player could reach it.
  @explosive_energy 30355
  @explosive_energy_capture [-3285.149, -772.3038, -3845.093]

  test "the Explosive Energy datacube stands on the ground beside its geyser, where a player can reach it" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    assert [cube] =
             for(
               d <- defs,
               d.creature_id == @explosive_energy,
               dist(d.position, @explosive_energy_capture) < 30.0,
               do: d
             )

    [x, y, z] = cube.position
    [cx, _, cz] = @explosive_energy_capture
    assert_in_delta y, -793.07, 0.5
    assert :math.sqrt((x - cx) ** 2 + (z - cz) ** 2) < 5.0
  end

  test "Pristine Snow of A Frosty Request moves only the collectable under the Wigwalli tree" do
    from = [3240.855, -949.1599, -287.5357]
    to = [3252.855, -951.976, -279.536]
    {:ok, %{object_spawns: objects}} = BezgelorData.Store.get_creature_spawns(51)
    captured = Enum.filter(objects, &(&1.creature_id == 24_538))

    assert [%{entity_type: 8, rotation: rotation, display_info: display}] =
             Enum.filter(captured, &(&1.position == from))

    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    snow = Enum.filter(defs, &(&1.creature_id == 24_538))
    expected = for s <- captured, do: if(s.position == from, do: to, else: s.position)

    assert Enum.sort(Enum.map(snow, & &1.position)) == Enum.sort(expected)

    assert [%{entity_type: 8, rotation: ^rotation, display_info: ^display}] =
             Enum.filter(snow, &(&1.position == to))
  end

  test "a move takes only the captured spawn it names" do
    moves =
      DesignedSpawns.parse_moves(%{
        "moves" => [
          %{"world_id" => 1, "creature_id" => 5, "from" => [0, 0, 0], "to" => [0, -6, 0]}
        ]
      })

    assert %{1 => [_]} = moves

    named = %{creature_id: 5, position: [0.01, 0.0, 0.0]}
    elsewhere = %{creature_id: 5, position: [3.0, 0.0, 0.0]}
    other = %{creature_id: 6, position: [0.0, 0.0, 0.0]}

    assert [moved, ^elsewhere, ^other] =
             DesignedSpawns.apply_moves([named, elsewhere, other], 1, moves)

    assert moved.position == [0.0, -6.0, 0.0]

    assert DesignedSpawns.apply_moves([named], 2, moves) == [named]
  end

  test "a move marked retire takes the captured spawn out of the world" do
    moves =
      DesignedSpawns.parse_moves(%{
        "moves" => [
          %{"world_id" => 1, "creature_id" => 5, "from" => [0, 0, 0], "retire" => true}
        ]
      })

    named = %{creature_id: 5, position: [0.0, 0.0, 0.0]}
    elsewhere = %{creature_id: 5, position: [3.0, 0.0, 0.0]}

    assert DesignedSpawns.apply_moves([named, elsewhere], 1, moves) == [elsewhere]
  end

  # The Shade's Eve giver Sweet Tooth Sinsira (67865): the capture stands her 3.65 m over the terrain of
  # Shindig Hollow, on the festival deck the client's world lacks; the owner's test saw her float.
  test "Sweet Tooth Sinsira stands on the terrain of Shindig Hollow" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    assert [sinsira] = for(d <- defs, d.creature_id == 67_865, do: d)

    [x, y, z] = sinsira.position
    assert_in_delta x, 3745.176, 0.01
    assert_in_delta z, -1640.167, 0.01
    assert_in_delta y, -839.33, 0.01
  end

  test "a move with a rotation turns the unit; a move without one leaves the captured facing" do
    moves =
      DesignedSpawns.parse_moves(%{
        "moves" => [
          %{
            "world_id" => 1,
            "creature_id" => 5,
            "from" => [0, 0, 0],
            "to" => [0, -6, 0],
            "rotation" => [-1, 0, 0]
          },
          %{"world_id" => 1, "creature_id" => 6, "from" => [0, 0, 0], "to" => [0, -6, 0]}
        ]
      })

    turned = %{creature_id: 5, position: [0.0, 0.0, 0.0], rotation: [2.0, 0.0, 0.0]}
    kept = %{creature_id: 6, position: [0.0, 0.0, 0.0], rotation: [2.0, 0.0, 0.0]}

    assert [%{position: [0.0, -6.0, 0.0], rotation: [-1.0, 0.0, 0.0]}] =
             DesignedSpawns.apply_moves([turned], 1, moves)

    assert [%{position: [0.0, -6.0, 0.0], rotation: [2.0, 0.0, 0.0]}] =
             DesignedSpawns.apply_moves([kept], 1, moves)
  end

  # A move without its world is in nobody's list, and does nothing.
  test "every designed move names its world" do
    for {world_id, moves} <- DesignedSpawns.moves(), move <- moves do
      assert is_integer(world_id), "#{move.creature_id} at #{inspect(move.from)} names no world"
    end
  end

  # "Ashes to Ashes" (5754): "Burn Dead Plague Victims in Hycrest Cemetery" (GitHub #1319).
  test "the eight Deceased Plague Victims of Hycrest Cemetery are created lying dead, where the capture has them" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(22)
    victims = for d <- defs, d.creature_id in 25_264..25_267, do: d

    assert length(victims) == 8

    assert Enum.sort(Enum.map(victims, & &1.position)) ==
             Enum.sort(for(c <- captured, c.creature_id in 25_264..25_267, do: c.position))

    for victim <- victims do
      # StandState 9, and only one: the client's State_Dead (ModelSequence 1213).
      assert [%{value: 9}] = Enum.filter(victim.stat_overrides, &(&1.stat_id == 12))
      # Sheathed stays the capture's.
      assert Enum.any?(victim.stat_overrides, &(&1.stat_id == 13))
    end
  end

  test "a victim lies in the create packet the client gets" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    victim = Enum.find(defs, &(&1.creature_id == 25_264))
    [x, y, z] = victim.position

    state = %{
      entity: %BezgelorCore.Entity{
        guid: 1,
        type: :creature,
        level: 15,
        position: {x, y, z},
        rotation: {0.0, 0.0, 0.0},
        health: 100,
        max_health: 100,
        creature_id: 25_264,
        faction: 170
      },
      template: %{display_info: 23_407, max_health: 100, level: 15, faction: :neutral},
      spawn_def: victim
    }

    packet = ServerEntityCreate.from_creature(state)
    assert {12, _type, 9} = List.keyfind(packet.stats, 12, 0)
  end

  # The Shindig Hollow group of Shade's Eve faced away from the plaza (owner's test of 1.2.7): the capture
  # faced the deck's props, which the client's world lacks. Each is turned half a turn from its capture.
  test "Maestro Mundus, Doctor Pryzraka and Lyratha Pricklethorn face the plaza of Shindig Hollow" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(51)
    {:ok, %{creature_spawns: captured}} = BezgelorData.Store.get_creature_spawns(51)

    for {creature_id, yaw} <- [{66_131, 0.295165}, {62_909, -1.966679}, {63_140, -1.588315}] do
      assert [unit] = for(d <- defs, d.creature_id == creature_id, do: d)
      assert [yaw_now, pitch, roll] = Enum.map(unit.rotation, &(&1 * 1.0))
      assert_in_delta yaw_now, yaw, 0.000001
      assert pitch == 0.0 and roll == 0.0

      assert [%{rotation: [capture_yaw | _]}] =
               for(c <- captured, c.creature_id == creature_id, do: c)

      assert_in_delta abs(capture_yaw - yaw_now), :math.pi(), 0.00001
    end
  end
end
