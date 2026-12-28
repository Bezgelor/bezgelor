defmodule BezgelorWorld.Travel.RoadKillExileBoardTest do
  @moduledoc """
  Tester report on "Road Kill" (5535, Exile): "Cannot board but right click give quest credit." The Corpse
  Rider hoverbike 24340 stands 2 m off the player; the right click (ClientActivateUnit) and F
  (ClientVehicleBoard) must both seat him, and one flow must board and count the objective.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.VehicleSeats

  @quest 5535
  @bike 24_340
  @spot {4226.262, -943.064, 330.166}

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, %{objectives: objectives}} = BezgelorWorld.Quest.Info.get(@quest)

    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: Enum.map(objectives, fn _ -> 0 end),
      reset: nil
    })

    zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp player(zone, id, bike) do
    {x, y, z} = bike.entity.position

    guid =
      enter(zone, connection(), id: id, position: {x + 2.0, y, z}, character: [level: 34], health: 1_000)

    collect_packets(300)
    guid
  end

  defp bike(zone) do
    creatures_of(zone, @bike, @spot, 10.0) |> List.first() || flunk("no bike")
  end

  # The seat packet the board sends (the rider sits), among what the connection received.
  defp seated?(_zone, _guid),
    do: :server_vehicle_passenger_add in Enum.map(collect_packets(300), &elem(&1, 0))

  test "F: ClientVehicleBoard seats the player and counts the objective", %{id: id, zone: zone} do
    bike = bike(zone)
    guid = player(zone, id, bike)
    Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert seated?(zone, guid)
    assert Enum.sum(objectives(id)) >= 1
  end

  test "right click then F: the activation does not spend the bike before the board", %{id: id, zone: zone} do
    assert %{seats: %{0 => 1}} = VehicleSeats.vehicle(@bike)
    bike = bike(zone)
    guid = player(zone, id, bike)
    Instance.activate_unit(zone, guid, bike.entity.guid, :plain)
    Instance.activate_unit(zone, guid, bike.entity.guid, :cast, 7)
    _ = Instance.info(zone)
    Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert seated?(zone, guid)
  end

  # The pilot of a plain Vehicle (EntityType 3, 24340) drives it: the packets are a mount pilot's
  # (docs/research/2026-10-10-mounts.md steps 2-6: ServerVehiclePassengerAdd for seat type 0, then
  # ServerMovementControl for the vehicle to the pilot, then SetPlatform). WildStar64 0x14047b820
  # marks a vehicle as driven by its passenger for seat type 0, and a client that keeps control of
  # its own unit ignores the server's SetPlatform onto the vehicle (docs/research/2026-10-10-taxis.md,
  # 0x14057a830), so without the hand-over the rider stands beside the bike. A seat the client does
  # not drive (type 1) and a Taxi (server-driven) get none.
  test "a pilot of a Vehicle is handed the vehicle's movement control before the platform command" do
    alias BezgelorProtocol.Packets.World.{
      ServerEntityCommand,
      ServerMovementControl,
      ServerMovementControlRemove,
      ServerVehiclePassengerAdd
    }

    vehicle = VehicleSeats.vehicle(@bike)
    assert %{entity_type: 3} = vehicle
    packets = VehicleSeats.board(vehicle, 0x4000_0001, 0x2000_0001, {0, 0})
    kinds = Enum.map(packets, fn {who, p} -> {who, p.__struct__} end)

    assert {:player, ServerMovementControl} in kinds
    refute {:player, ServerMovementControlRemove} in kinds

    assert Enum.find_value(packets, fn
             {:player, %ServerMovementControl{} = c} -> c
             _ -> nil
           end) == %ServerMovementControl{ticket: 1, immediate: true, unit_id: 0x4000_0001}

    index = &Enum.find_index(kinds, fn {_, k} -> k == &1 end)
    assert index.(ServerVehiclePassengerAdd) < index.(ServerMovementControl)
    assert index.(ServerMovementControl) < index.(ServerEntityCommand)

    passenger_seat = VehicleSeats.board(vehicle, 0x4000_0001, 0x2000_0001, {1, 0})
    refute Enum.any?(passenger_seat, &match?({_, %ServerMovementControl{}}, &1))
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
