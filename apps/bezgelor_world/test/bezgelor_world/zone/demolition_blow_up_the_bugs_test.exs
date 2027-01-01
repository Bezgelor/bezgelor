defmodule BezgelorWorld.Zone.DemolitionBlowUpTheBugsTest do
  @moduledoc """
  Player report 392: "DEMOLITION: Blow up the Bugs" (PathMission 1093, Dominion Soldier episode 42,
  Auroria) could not be done at Greenfield Estate. The reporter, a level 15 Dominion Soldier, stood
  22 m from the mission's beacon (Creature2 13376).

  The mission is PathSoldierActivate 45: 5 Listening Devices (Creature2 24701), checklist mode
  (`soldierActivateModeEnum` 1), so each device counts once. No capture has the devices; they are
  designed spawns. They stood on the mission's three locations (WorldLocation2 9438, 18189, 19193), first
  one on each, which is less than the mission needs, then five. They stand on the archive's eight places now.

  GitHub #4503: a player at Sallec Farmstead found one device there and no more.

  Through the real Auroria zone (world 22, its static and designed spawns): press the beacon, then
  use every Listening Device that stands at the mission's places; the mission completes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @mission 1093
  @beacon 13_376
  @device 24_701
  @needed 5
  # Where report 392 was filed (Greenfield Estate).
  @reporter {-2373.4, -930.0, -1552.1}
  # Auroria's WorldZone (path episode 42).
  @auroria 36
  @dominion 166

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, r} = PacketReader.read_bits(r, 32)
    {:ok, state, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags, state: state}
  end

  defp await_mission(timeout \\ 60_000) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: @mission} = update -> update
      _ -> await_mission(timeout)
    end
  end

  test "three of the devices stand at Sallec Farmstead, five at Greenfield Estate" do
    zone = start_zone(world_id: 22, instance_id: 810_000 + System.unique_integer([:positive]))

    # The mission's location at Sallec Farmstead (WorldLocation2 19193, radius 67.3) and the one at Greenfield (18189, 92).
    assert length(creatures_of(zone, @device, {-2288.5, -922.9, -1380.1}, 67.3)) == 3
    assert length(creatures_of(zone, @device, {-2374.9, -928.5, -1504.6}, 92.0)) == 5
  end

  test "a Dominion Soldier finds five Listening Devices and completes Blow up the Bugs" do
    id = 9_101_108
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: 22, instance_id: 810_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: @reporter,
        health: 100_000,
        character: [active_path: 0, world_zone_id: @auroria, faction_id: @dominion, level: 15]
      )

    _ = collect_packets(300)

    beacon =
      zone
      |> Instance.creatures_in_range(@reporter, 60.0)
      |> Enum.find(&(&1.entity.creature_id == @beacon))

    assert beacon, "no mission beacon (Creature2 #{@beacon}) near where the report was filed"

    # The mission's three places lie within 170 m of the beacon.
    devices =
      zone
      |> Instance.creatures_in_range(beacon.entity.position, 250.0)
      |> Enum.filter(&(&1.entity.creature_id == @device))

    assert length(devices) >= @needed,
           "#{length(devices)} Listening Devices stand at the mission's places; the mission needs #{@needed}"

    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain)
    assert %{completed: false, state: 1} = await_mission()

    final =
      Enum.reduce(devices, nil, fn device, last ->
        if last && last.completed do
          last
        else
          Instance.player_moved(zone, guid, device.entity.position, nil)
          Instance.activate_unit(zone, guid, device.entity.guid, :cast)
          await_mission()
        end
      end)

    assert %{completed: true} = final
    assert MemoryStore.dump(id).missions[@mission].completed
  end
end
