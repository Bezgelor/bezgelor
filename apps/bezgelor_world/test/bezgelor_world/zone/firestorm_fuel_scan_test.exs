defmodule BezgelorWorld.Zone.FirestormFuelScanTest do
  @moduledoc """
  "ANALYSIS: Firestorm Fuel" (PathMission 1518, Scan, PathScientistCreatureInfo 329), one of the
  Scientist missions of "Researching Everstar Grove" (episode 234, Everstar Grove world 990, the
  Bloodbloom Vale subzone 1419): "Use your scanbot to sabotage the Firestorm fuel". Its target is the
  Firestorm Fuel canisters (Creature2 28320, "Firestorm Fuel - Scientist Scan - Everstar Grove"),
  captured eleven times in world 990, five of them inside the mission's marker WorldLocation2 49586.

  Report #1161 (1.2.3): the scan counted on the server but the client never showed the fuel as
  scannable, so it could not be selected. The fuel is the kind of row that made the Celestion totems
  untargetable (#1016): Creature2 28320 has uiFlags 0xAF (0x80 set) and no AnimState prerequisite, so
  the client's mouse pick skips it (0x1403a2290 through 0x14046c6a0) unless the unit has a path
  activation. The Scientist scan activation (entry 89, set by 0x140570c90 through 0x140573dc0) needs
  the unit's scannable word, which only ServerPathScientistUnitScanParameters sets (0x1403ded30).
  Since 4f6c1da89 (#1016) every marked scan target is sent that message right after its scan info.

  An Exile Scientist with the scanbot out is therefore told the fuel's scan info and that it is
  scannable; targeting a canister and scanning adds a fifth to the mission.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @everstar_grove 990
  @bloodbloom_vale 1419
  @scientist 2
  @firestorm_fuel 1518
  @fuel_info 329
  @fuel 28_320

  # A captured Firestorm Fuel canister (creature_spawns.json, world 990, spawn 362), 35 m from the
  # mission's marker WorldLocation2 49586 (414.03, -944.99, -3506.16, radius 118.44).
  @fuel_place {441.285, -945.5696, -3527.631}
  @mission_marker 49_586

  defp scientist_at(place, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: @everstar_grove,
        instance_id: 810_000 + System.unique_integer([:positive])
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: place,
        character: [active_path: @scientist, world_zone_id: @bloodbloom_vale, level: 10]
      )

    _ = collect_packets(300)
    {zone, guid}
  end

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    %{id: id, completed: completed == 1, flags: flags}
  end

  defp await_mission(mission, timeout) do
    case mission_update(await_packet(:server_path_mission_update, timeout)) do
      %{id: ^mission} = update -> update
      _ -> await_mission(mission, timeout)
    end
  end

  # ServerPathScientistAddCreatureInfoToCreature for `unit` within `timeout` ms: its info id.
  defp await_marker(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_add_creature_info_to_creature, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, info, _} = PacketReader.read_bits(r, 14)
        if id == unit, do: info, else: await_marker(unit, timeout)

      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        await_marker(unit, timeout)
    after
      timeout -> nil
    end
  end

  # ServerPathScientistUnitScanParameters for `unit` within `timeout` ms: `{reward_flags, scannable}`.
  defp await_scan_parameters(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_unit_scan_parameters, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, flags, r} = PacketReader.read_bits(r, 32)
        {:ok, scannable, _} = PacketReader.read_bits(r, 1)
        if id == unit, do: {flags, scannable == 1}, else: await_scan_parameters(unit, timeout)

      {:sent, op, _data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        await_scan_parameters(unit, timeout)
    after
      timeout -> nil
    end
  end

  defp scan(zone, guid, creature_id, place) do
    fuel =
      eventually(
        fn ->
          zone
          |> creatures_of(creature_id, place, 5.0)
          |> List.first()
        end,
        10_000
      )

    assert fuel, "no #{creature_id} spawned at #{inspect(place)}"

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
    marker = await_marker(fuel.entity.guid, 30_000)
    # (after the scan info: the client rebuilds the unit's activations on this message)
    parameters = await_scan_parameters(fuel.entity.guid, 5_000)

    Instance.set_target(zone, guid, fuel.entity.guid)
    hold_scan(zone, guid)
    {fuel, marker, parameters}
  end

  test "the Firestorm Fuel is marked and made scannable, and its scan counts" do
    {zone, guid} = scientist_at(@fuel_place, 9_101_518)
    {fuel, marker, parameters} = scan(zone, guid, @fuel, @fuel_place)

    assert marker == @fuel_info,
           "the fuel was not given its scan info (marker #{inspect(marker)})"

    assert parameters == {0, true}, "the fuel was not made scannable: #{inspect(parameters)}"

    assert fuel.entity.creature_id == @fuel
    assert %{completed: false, flags: 20} = await_mission(@firestorm_fuel, 60_000)

    assert script_errors(zone) == []
  end

  # The mission counts the fuel the spawn data places in its area: a Creature2 the world never
  # places would make it impossible to finish, whatever the scan rule says.
  test "the fuel the mission counts is placed in the mission's area" do
    mission = BezgelorData.Paths.mission(@firestorm_fuel)
    assert mission.pathMissionTypeEnum == 2
    assert mission.objectId == @fuel_info
    assert BezgelorData.Paths.scan_targets(@firestorm_fuel) == [@fuel]

    {:ok, marker} = Store.get_world_location(@mission_marker)
    assert marker.worldId == @everstar_grove
    assert marker.worldZoneId == @bloodbloom_vale
    centre = {marker.position0, marker.position1, marker.position2}

    {:ok, defs, _designed} = BezgelorWorld.Zone.Creatures.world_spawn_defs(@everstar_grove)
    placed = Enum.filter(defs, &(&1.creature_id == @fuel))

    assert placed != [], "Creature2 #{@fuel} is placed nowhere in world #{@everstar_grove}"

    in_area = Enum.filter(placed, &(distance(&1.position, centre) <= marker.radius))

    assert in_area != [],
           "no Firestorm Fuel is placed within #{marker.radius} m of WorldLocation2 #{@mission_marker}"

    assert Enum.any?(in_area, fn def -> distance(def.position, @fuel_place) < 1.0 end),
           "the canister this test scans is not one of the mission area's"
  end

  defp distance(a, b) do
    a
    |> Enum.zip(Tuple.to_list(b))
    |> Enum.map(fn {x, y} -> (x - y) ** 2 end)
    |> Enum.sum()
    |> :math.sqrt()
  end
end
