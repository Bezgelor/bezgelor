defmodule BezgelorWorld.Travel.VehicleSeatDeathTest do
  @moduledoc """
  A player who dies while seated in a world vehicle leaves its seat (review 5, finding R1, found
  while checking the Road Kill hoverbike for reports 475, 741, 989 and 1858).

  The death path left only a mount (`dismount_player/2`); a world vehicle's seat
  (`BezgelorWorld.Zone.VehicleSeats`) stayed taken. The dead player kept `:vehicle` and stayed on
  the vehicle's passenger list, so a second player got no seat and no objective, the dead player
  could board no vehicle after reviving, and the seat came free only when they left the zone.

  Evidence: NexusForever's `Player.OnDeath` calls `Dismount()`, and `Dismount()` removes the
  player from whatever vehicle it is on (`IVehicleEntity.PassengerRemove`), a mount or a world
  vehicle alike. Bezgelor's death path already follows the first half ("NexusForever
  Player.OnDeath: Dismount first") for mounts only.

  The unit used is the Stolen Hoverbike 12046 of Deradune (a designed spawn): a Vehicle
  (CreationTypeEnum 3) with one pilot seat and no bar of its own, so one rider holds it. The
  hoverbikes of Road Kill give each rider their own (`road_kill_test.exs`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore

  @bike 12_046
  @bike_at {-4372.536, -953.202, 312.13}

  setup do
    zone = start_zone(world_id: 22, instance_id: 860_000 + System.unique_integer([:positive]))
    assert [bike] = creatures_of(zone, @bike, @bike_at, 5.0)
    {:ok, zone: zone, bike: bike}
  end

  test "a rider who dies on the bike leaves its seat; a second player can then board it", %{
    zone: zone,
    bike: bike
  } do
    g1 = player(zone, 0)
    collect_packets(300)
    Instance.board_vehicle(zone, g1, bike.entity.guid, 3, 0)
    await_packet(:server_vehicle_passenger_add)
    assert %{guid: unit} = vehicle(zone, g1)
    assert unit == bike.entity.guid
    assert [%{unit_id: ^g1}] = passengers(zone, bike)

    assert {:ok, :killed} = Instance.death_admin(zone, g1, :kill)
    ops = collect_packets(400) |> Enum.map(&elem(&1, 0))

    # The others see the seat emptied, and the dead player is no longer seated.
    assert :server_vehicle_passenger_remove in ops
    assert vehicle(zone, g1) == nil
    assert passengers(zone, bike) == []

    # A second player gets the one seat.
    g2 = player(zone, 1)
    collect_packets(300)
    Instance.board_vehicle(zone, g2, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert %{guid: ^unit} = vehicle(zone, g2)
    assert [%{unit_id: ^g2}] = passengers(zone, bike)
  end

  test "revived, the player who died seated can board a vehicle again", %{zone: zone, bike: bike} do
    g1 = player(zone, 0)
    collect_packets(300)
    Instance.board_vehicle(zone, g1, bike.entity.guid, 3, 0)
    await_packet(:server_vehicle_passenger_add)

    assert {:ok, :killed} = Instance.death_admin(zone, g1, :kill)
    _ = Instance.death_admin(zone, g1, :revive)
    _ = Instance.info(zone)
    assert ghost(zone, g1) == nil
    # Revived standing, not seated (before, `:vehicle` stayed set and every board was refused).
    assert vehicle(zone, g1) == nil

    collect_packets(300)
    Instance.board_vehicle(zone, g1, bike.entity.guid, 3, 0)
    await_packet(:server_vehicle_passenger_add)
    assert %{guid: unit} = vehicle(zone, g1)
    assert unit == bike.entity.guid
    assert [%{unit_id: ^g1}] = passengers(zone, bike)
  end

  test "control: another player's death leaves the seated rider in the seat", %{
    zone: zone,
    bike: bike
  } do
    rider = player(zone, 0)
    walker = player(zone, 1)
    collect_packets(300)
    Instance.board_vehicle(zone, rider, bike.entity.guid, 3, 0)
    await_packet(:server_vehicle_passenger_add)

    assert {:ok, :killed} = Instance.death_admin(zone, walker, :kill)
    _ = Instance.info(zone)

    assert %{guid: unit} = vehicle(zone, rider)
    assert unit == bike.entity.guid
    assert [%{unit_id: ^rider}] = passengers(zone, bike)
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
  defp ghost(zone, guid), do: Map.get(state(zone).player_info[guid], :ghost)

  defp passengers(zone, unit),
    do: Map.get(Instance.get_creature(zone, unit.entity.guid), :passengers) || []
end
