defmodule BezgelorWorld.Zone.LostCavernsShaftsTest do
  @moduledoc """
  GitHub #2915: unstable ground in the Bloodfire Savannah (Deradune) dropped a player into a pit with no way out.

  An Explorer opens the four cracked floors "Unstable Ground" of The Lost Caverns (mission 897,
  `BezgelorWorld.Scripts.ExplorerSurfaceDoors`), and everyone nearby can fall in. In the client's map each floor
  covers a shaft that ends 17 to 33 units down, 100 units or more above the caverns, with no way up. The report's
  spot is in the shaft of 23715. Each shaft now carries a player on into the caverns (`eldan_teleporters.json`),
  and the caverns' three exits "To the Surface" whose spell moves nobody lead up beside their floor
  (`objective_teleports.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.{ObjectiveTeleports, Teleporters}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 22
  # {floor, its captured place, the lowest ground of its shaft in the client's map, the landing's marker, the
  # cavern exit beside the landing}
  @shafts [
    {23_263, {-5416.525, -983.2037, -288.7575}, {-5416.5, -999.7, -287.8}, 16_817, 23_718},
    {23_715, {-5585.099, -980.0036, -942.5429}, {-5584.1, -1004.8, -941.5}, 22_634, 23_719},
    {23_716, {-4924.825, -948.996, -682.1205}, {-4924.8, -982.5, -682.1}, 22_633, 23_264},
    {23_717, {-5381.337, -951.2437, -1453.31}, {-5381.3, -974.6, -1452.3}, 22_632, 23_720}
  ]
  # {the cavern's exit, the floor it comes up beside, a spot to use it from}
  @exits [
    {23_718, 23_263, {-5413.9, -1087.5, -1713.1}},
    {23_264, 23_716, {-5678.5, -1106.0, -1335.0}},
    {23_720, 23_717, {-5193.2, -1124.6, -1140.8}}
  ]

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "every cracked floor an Explorer opens has a way out of the shaft under it" do
    assert Enum.sort(for {floor, _, _, _, _} <- @shafts, do: floor) == Enum.sort(surface_doors())
    pads = Teleporters.live(@world)

    for {floor, {x, y, z}, bottom, marker, _exit} <- @shafts do
      {:ok, %{position: inside}} = Teleport.world_location(marker)

      # Beside the open floor and on its edge nothing happens.
      {nil, state} = Teleporters.step(pads, {x + 12.0, y + 0.5, z}, nil)
      {fired, state} = Teleporters.step(pads, {x + 3.0, y + 0.5, z}, state)
      assert fired == nil, "the pad under #{floor} fires on the surface"

      # On the ground at the bottom, however far the last position update was above it.
      assert {%{to: to, one_way: why}, _} = Teleporters.step(pads, bottom, state)
      assert to.world_id == @world and to.world_zone == 1321
      assert distance(to.position, inside) < 0.01
      assert is_binary(why)

      # Nor does the landing send the player on.
      assert Teleporters.inside(pads, to.position) == []
    end
  end

  test "the landing in the caverns is beside a captured exit" do
    {:ok, spawns} = BezgelorData.Store.get_creature_spawns(@world)

    for {floor, _, _, marker, exit} <- @shafts do
      {:ok, %{position: inside}} = Teleport.world_location(marker)

      assert Enum.any?(
               spawns.creature_spawns,
               &(&1.creature_id == exit and distance(point(&1.position), inside) < 8.0)
             ),
             "no exit #{exit} by the landing under #{floor}"
    end
  end

  # Rows 38 and 39 name 23715 and 23716 the other way round than the captures have them: the place decides.
  test "a floor's exit is the one of the door table's row whose marker lies on it" do
    rows =
      for row <- BezgelorData.Paths.rows(:explorer_door_entrance),
          row.creature2IdSurface in surface_doors(),
          row.creature2IdMicro > 0,
          do: {row.creature2IdMicro, row.worldLocation2IdSurfaceRevealed}

    assert rows |> Enum.map(&elem(&1, 0)) |> Enum.sort() == [23_264, 23_718, 23_720]

    for {exit, marker} <- rows do
      {:ok, %{position: at}} = Teleport.world_location(marker)

      assert [floor] =
               for({floor, place, _, _, _} <- @shafts, distance(place, at) < 20.0, do: floor)

      assert {^floor, _, _, _, ^exit} = Enum.find(@shafts, &(elem(&1, 0) == floor))
      assert {^exit, ^floor, _} = Enum.find(@exits, &(elem(&1, 0) == exit))
    end
  end

  test "each exit that moved nobody comes up on the surface, clear of its floor" do
    pads = Teleporters.live(@world)

    for {exit, floor, _at} <- @exits do
      assert %{quest: nil, to: to} = ObjectiveTeleports.exit_unit(exit, nil)
      {_, {x, y, z}, _, _, _} = Enum.find(@shafts, &(elem(&1, 0) == floor))
      {tx, ty, tz} = to.position
      sideways = :math.sqrt((tx - x) ** 2 + (tz - z) ** 2)
      # Past the edge of the cracked floor (8.5 units at most) and beside it, at its height.
      assert sideways > 10.0 and sideways < 15.0, "#{exit} lands #{sideways} from #{floor}"
      assert abs(ty - y) < 1.5
      assert Teleporters.inside(pads, to.position) == []
    end
  end

  test "a player who falls through the Savannah's floor is carried into the caverns", %{id: id} do
    zone = start_zone(world_id: @world, instance_id: 845_000 + System.unique_integer([:positive]))
    {_, {x, y, z}, bottom, marker, _} = Enum.find(@shafts, &(elem(&1, 0) == 23_715))
    beside = {x, y + 0.5, z + 12.0}

    guid =
      enter(zone, connection(), id: id, position: beside, character: [level: 7], health: 10_000)

    collect_packets(200)

    Instance.player_moved(zone, guid, {x, y + 0.5, z + 10.0}, nil)
    _ = Instance.info(zone)
    refute_received {:teleport_to, _}

    Instance.player_moved(zone, guid, bottom, nil)
    assert_receive {:teleport_to, location}, 3_000
    {:ok, %{position: inside}} = Teleport.world_location(marker)
    assert location.world_id == @world
    assert distance(location.position, inside) < 0.01
  end

  for {exit, _floor, at} <- @exits do
    test "the exit #{exit} takes a player without a quest up to the surface", %{id: id} do
      at = unquote(Macro.escape(at))

      zone =
        start_zone(world_id: @world, instance_id: 845_000 + System.unique_integer([:positive]))

      guid =
        enter(zone, connection(), id: id, position: at, character: [level: 7], health: 10_000)

      collect_packets(200)
      assert [unit | _] = creatures_of(zone, unquote(exit), at, 10.0)
      Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)

      assert_receive {:teleport_to, location}, 8_000
      %{to: to} = ObjectiveTeleports.exit_unit(unquote(exit), nil)
      assert location.position == to.position
    end
  end

  # The client's rule, as in ExplorerSurfaceDoorsTest: the type 2 surface entrances that are Door units.
  defp surface_doors do
    for row <- BezgelorData.Paths.rows(:explorer_door_entrance),
        row.pathExplorerDoorTypeEnumSurface == 2,
        {:ok, c} <- [BezgelorData.Store.get_creature_full(row.creature2IdSurface)],
        Map.get(c, :CreationTypeEnum) == 4,
        uniq: true,
        do: row.creature2IdSurface
  end

  defp point({x, y, z}), do: {x / 1, y / 1, z / 1}
  defp point([x, y, z]), do: {x / 1, y / 1, z / 1}

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
