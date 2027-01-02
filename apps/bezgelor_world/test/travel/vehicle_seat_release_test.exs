defmodule BezgelorWorld.Travel.VehicleSeatReleaseTest do
  @moduledoc """
  A rider is let out of a world vehicle's seat before the vehicle leaves the zone's view, dies,
  despawns or respawns (production report 2423, "Road Kill", issue 1829), and when the rider is moved elsewhere in the
  zone: the end of the ride would put them back at the vehicle.

  The client keeps the rider's seat (the vehicle's id) until a ServerVehiclePassengerRemove
  (WildStar64.exe 1.7.8.16042: handler 0x1403ed5f9 -> 0x14047bac0 clears it). Destroying the vehicle
  entity (0x1403d98f0 -> 0x1403d9590) does not. The client sends ClientVehicleDisembark
  (0x14039e400) only while the vehicle entity is still in its table, so a rider whose bike was removed
  stays attached to a bike it cannot see and can never get out: the riding pose in combat, no held
  attack. The server never learned of it and kept `:vehicle` and the passenger.

  Unit: the Stolen Hoverbike 12046 of Deradune (a Vehicle, one pilot seat, no bar of its own).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @bike 12_046
  @bike_at {-4372.536, -953.202, 312.13}

  defmodule Fixtures do
    @moduledoc false
    use BezgelorWorld.Script, name: "VehicleSeatReleaseFixtures"

    # What a script does to a unit a player sits in: hide it from them, or take it away.
    @impl true
    def on_signal(:hide_from, {player, creature_id}, _ctx),
      do: [{:hide_from, player, {:creature_id, creature_id}}]

    def on_signal(:despawn, creature_id, _ctx), do: [{:despawn, {:creature_id, creature_id}}]
    # ... or carry the player off.
    def on_signal(:push, {player, to}, _ctx), do: [{:push, player, to}]
    def on_signal(_name, _data, _ctx), do: :ok
  end

  setup do
    zone =
      start_zone(
        world_id: 22,
        instance_id: 870_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, Fixtures, nil}]
      )

    assert [bike] = creatures_of(zone, @bike, @bike_at, 5.0)
    g = player(zone, 0)
    collect_packets(300)
    Instance.board_vehicle(zone, g, bike.entity.guid, 3, 0)
    await_packet(:server_vehicle_passenger_add)
    assert %{guid: unit} = vehicle(zone, g)
    assert unit == bike.entity.guid
    {:ok, zone: zone, bike: bike, rider: g}
  end

  test "the bike killed under its rider unseats them", %{zone: zone, bike: bike, rider: g} do
    collect_packets(100)
    Instance.damage_creature(zone, bike.entity.guid, g, 1_000_000)
    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil
  end

  test "the bike respawning under its rider unseats them", %{zone: zone, bike: bike, rider: g} do
    collect_packets(100)

    send(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      {:respawn_creature, bike.entity.guid}
    )

    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil
  end

  test "the bike despawned under its rider unseats them", %{zone: zone, bike: bike, rider: g} do
    collect_packets(100)
    inc = Map.get(Instance.get_creature(zone, bike.entity.guid), :incarnation, 0)

    send(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      {:despawn_unit, bike.entity.guid, inc}
    )

    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil
  end

  test "the view sync does not forget the bike its rider sits in", %{
    zone: zone,
    bike: bike,
    rider: g
  } do
    known = MapSet.new([bike.entity.guid])
    {x, y, z} = @bike_at
    far = {x + 900.0, y, z}
    assert {_, leaving} = Instance.view_diff(zone, far, 100.0, 120.0, known, MapSet.new(), g)
    refute bike.entity.guid in leaving
    # Another player far away does forget it.
    assert {_, leaving} = Instance.view_diff(zone, far, 100.0, 120.0, known, MapSet.new(), 1)
    assert bike.entity.guid in leaving
  end

  test "an immediate DespawnUnit (speed pad, tank, crystal) unseats the rider", %{
    zone: zone,
    bike: bike,
    rider: g
  } do
    collect_packets(100)

    send(
      GenServer.whereis(Instance.via_tuple(elem(zone, 0), elem(zone, 1))),
      {:spell_impact, g, g, [{:despawn_unit, bike.entity.guid, 0}], nil}
    )

    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil

    # A unit with a respawn time is marked despawned and kept for its respawn
    # (`Creatures.despawn_unit/2`); one without is removed.
    case Instance.get_creature(zone, bike.entity.guid) do
      nil -> :ok
      creature -> assert Map.get(creature, :despawned) == true
    end
  end

  test "a script that despawns the bike unseats the rider", %{zone: zone, rider: g} do
    collect_packets(100)
    Instance.scripts(zone, {:signal_maps, :despawn, @bike})
    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil
  end

  test "a script that hides the bike from its rider unseats them", %{
    zone: zone,
    rider: g
  } do
    collect_packets(100)
    Instance.scripts(zone, {:signal_maps, :hide_from, {g, @bike}})
    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g) == nil
  end

  test "a teleport within the zone unseats the rider", %{zone: zone, rider: g} do
    {x, y, z} = @bike_at
    away = {x + 150.0, y, z}
    Instance.player_relocated(zone, g, away, {0.0, 0.0, 0.0})
    await_packet(:server_vehicle_passenger_remove)
    # The movement is the player's again.
    await_packet(:server_movement_control)
    assert vehicle(zone, g) == nil
    assert %{position: ^away} = state(zone).entities[g]
  end

  test "a script that carries the rider off unseats them first", %{zone: zone, rider: g} do
    {x, y, z} = @bike_at
    away = {x + 40.0, y, z}
    Instance.scripts(zone, {:signal_maps, :push, {g, away}})
    await_packet(:server_vehicle_passenger_remove)
    assert vehicle(zone, g) == nil
    assert %{position: ^away} = state(zone).entities[g]
  end

  defp player(zone, n) do
    id = 76_000 + System.unique_integer([:positive]) + n
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {x, y, z} = @bike_at

    enter(zone, connection(),
      id: id,
      position: {x + 2.0 + n, y, z},
      character: [level: 29, faction_id: 166],
      health: 1_000
    )
  end

  defp state({zone_id, instance_id}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(zone_id, instance_id)))

  defp vehicle(zone, guid), do: Map.get(state(zone).player_info[guid], :vehicle)
end
