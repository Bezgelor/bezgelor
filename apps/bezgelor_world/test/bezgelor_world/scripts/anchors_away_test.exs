defmodule BezgelorWorld.Scripts.AnchorsAwayTest do
  @moduledoc """
  "DEMOLITION: Anchors Away" (PathMission 679, Exile Soldiers, Algoroc; GitHub #1338): "Take out its ground anchors. Then
  watch it fly." The three anchors counted and the Chua Transport Ship (Creature2 13094) stayed. With the last anchor the
  player now sees it go straight up (`BezgelorWorld.Scripts.AnchorsAway`), as Spline2 3264 beside it does.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of a continent can take up to a minute to load on a loaded machine.
  @moduletag timeout: 180_000

  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Script.Registry

  @mission 679
  @beacon 19_131
  @anchors [13_095, 34_668, 34_669]
  @ship 13_094
  @by_the_ship {3599.6, -1029.1, -3875.4}
  @algoroc 13
  @exile 167

  setup do
    scripts =
      for {module, args} <- Registry.lookup(:map, 51),
          String.contains?(inspect(module), "AnchorsAway"),
          do: {:map, [51], module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 893_000 + System.unique_integer([:positive]),
        scripts: scripts,
        load_timeout: 60_000
      )

    {:ok, zone: zone}
  end

  defp soldier(zone) do
    id = 9_133_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: @by_the_ship,
        health: 5_000_000,
        character: [active_path: 0, world_zone_id: @algoroc, faction_id: @exile, level: 7]
      )

    collect_packets(300)
    {id, guid}
  end

  defp units(zone, creature), do: creatures_of(zone, creature, @by_the_ship, 80.0)

  defp use_unit(zone, guid, unit, kind) do
    Instance.player_moved(zone, guid, unit.entity.position, nil)
    Instance.activate_unit(zone, guid, unit.entity.guid, kind)
  end

  defp anchors_off(id, zone, guid) do
    [beacon] = units(zone, @beacon)
    use_unit(zone, guid, beacon, :plain)

    for {creature, n} <- Enum.with_index(@anchors, 1) do
      assert length(units(zone, @ship)) == 1, "the ship leaves before anchor #{n}"
      [anchor] = units(zone, creature)
      use_unit(zone, guid, anchor, :cast)
      # Its cast (Spell4 1817) takes two seconds and stops when the player moves on.
      Process.sleep(2_500)
    end

    assert eventually(fn -> MemoryStore.dump(id).missions[@mission].completed end, 5_000)
  end

  defp hidden?(zone, guid, unit) do
    {world, instance} = zone
    info = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]
    MapSet.member?(info[:script_hidden] || MapSet.new(), unit)
  end

  test "the last anchor lets the ship go: straight up, for that player alone", %{zone: zone} do
    [%{entity: %{guid: captured, position: {x, y, z}}}] = units(zone, @ship)
    {id, guid} = soldier(zone)
    {_other_id, other} = soldier(zone)

    anchors_off(id, zone, guid)

    assert eventually(fn -> length(units(zone, @ship)) == 2 end, 3_000), "no ship takes off"
    [flying] = Enum.reject(units(zone, @ship), &(&1.entity.guid == captured))
    assert flying.spawn_def.only_for == guid
    assert %{from: {^x, ^y, ^z}, to: {^x, top, ^z}} = flying.move

    # The client's own path, from its first node to its last.
    nodes = BezgelorData.Store.get_spline_nodes(3264)
    heights = Enum.map(nodes, & &1.position1)
    assert_in_delta top - y, Enum.max(heights) - Enum.min(heights), 0.5

    assert hidden?(zone, guid, captured), "the captured ship is not left standing"
    refute hidden?(zone, other, captured)

    assert eventually(fn -> length(units(zone, @ship)) == 1 end, 15_000), "it is gone at the top"
    assert script_errors(zone) == []
  end

  test "a player who leaves takes the ship along", %{zone: zone} do
    {id, guid} = soldier(zone)
    anchors_off(id, zone, guid)
    assert eventually(fn -> length(units(zone, @ship)) == 2 end, 3_000), "no ship takes off"
    Instance.leave(zone, guid)
    assert eventually(fn -> length(units(zone, @ship)) == 1 end, 3_000)
    assert script_errors(zone) == []
  end
end
