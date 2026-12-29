defmodule BezgelorWorld.Travel.HotRodToHycrestTest do
  @moduledoc """
  Reports 388, 1029, 1239, 1554, 1848: "Auroria Deployment" (9905) asks to "Take the Hot Rod to
  Hycrest" (QuestObjective 18949, EnterZone, `data` WorldZone 38 Hycrest, marker WorldLocation2
  49602 in Illium); "the hotrod doesn't appear", "No hot rod." (1848, on 1.1.4).

  The Hot Rod is Creature2 69943 "Hot Rod to Hycrest (From Illium) - Optional Quest Target - Q9905"
  (the objective's reward-pane TargetGroup 12626 holds it alone; questAnimStateId 9905; a Taxi,
  CreationTypeEnum 9, UnitVehicle 577). The capture has it only as a Taxi object spawn
  (Olyssia Illium.sql, entity type 9 at (-2807.195, -921.7156, -1401.17)), and the zone spawns no
  Taxi object spawn: the three Illium tour Hot Rods stand only because the designed spawns place
  them, and nothing placed this one. Its route is in the client's Spline2 table: 22144 starts 0.6 m
  from the captured spot and ends 3.8 m from 9905's receiver location (WorldLocation2 26352, in
  Hycrest), the `spline` rule of tools/vehicle_routes/generate.py.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.VehicleRoutes

  @quest 9905
  @hot_rod 69_943
  # The capture's spot (Taxi object spawn, Olyssia Illium.sql).
  @hot_rod_at {-2807.195, -921.7156, -1401.17}
  # 9905's receiver location, WorldLocation2 26352, WorldZone 38 Hycrest.
  @receiver {-2548.255371, -874.698486, -1872.252075}

  # Control: Crydax's Tour Hot Rod (Illium Tour 3, 9904), whose ride ends beside 69943.
  @tour_hot_rod 69_796
  @tour_hot_rod_at {-2985.99, -896.194, -985.659}

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    zone = start_zone(world_id: 22, instance_id: 830_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "reports 388, 1029, 1239, 1554, 1848: the Hot Rod stands where the capture saw it", %{
    zone: zone
  } do
    assert [hot_rod] = creatures_of(zone, @hot_rod, @hot_rod_at, 1.0)
    assert BezgelorWorld.Zone.VehicleSeats.vehicle_spawn?(hot_rod.spawn_def)
  end

  test "boarding it flies Spline2 22144 to 9905's receiver in Hycrest", %{id: id, zone: zone} do
    assert [hot_rod] = creatures_of(zone, @hot_rod, @hot_rod_at, 1.0)
    guid = enter_near(zone, id, @hot_rod_at)
    collect_packets(300)

    Instance.board_vehicle(zone, guid, hot_rod.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000

    assert %{
             splines: [%{spline_id: 22_144}],
             destination: %{world_id: 22, position: {dx, _, dz}},
             vehicle: %{creature_id: @hot_rod, vehicle_id: 577}
           } = flight

    {rx, _, rz} = @receiver
    assert :math.sqrt((dx - rx) ** 2 + (dz - rz) ** 2) < 30.0
  end

  test "set down in Hycrest, the step is done (EnterZone 38)", %{id: id, zone: zone} do
    assert [hot_rod] = creatures_of(zone, @hot_rod, @hot_rod_at, 1.0)
    guid = enter_near(zone, id, @hot_rod_at)
    collect_packets(300)
    Instance.board_vehicle(zone, guid, hot_rod.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    # The zone sends the flight before it counts the boarding: wait until it has handled both.
    _ = Instance.info(zone)
    assert objectives(id) == [0]

    # The flight ends with the player moved to its destination (TaxiFlight's finish: the zone's
    # player_moved), where the client reports Hycrest (ClientZoneChange); the step is done there
    # (ObjectiveRules.destination_zone/1, WorldZone 38).
    Instance.player_moved(zone, guid, flight.destination.position, nil)
    _ = Instance.info(zone)
    assert objectives(id) == [0]

    Instance.zone_entered(zone, guid, 38)
    _ = Instance.info(zone)
    assert objectives(id) == [1]
  end

  test "control: Crydax's Tour Hot Rod and its route to beside the Hot Rod are as before", %{
    zone: zone
  } do
    assert [tour] = creatures_of(zone, @tour_hot_rod, @tour_hot_rod_at, 1.0)
    %{unit_vehicle_id: vehicle_id} = BezgelorWorld.Zone.VehicleSeats.vehicle(@tour_hot_rod)

    assert %{splines: [%{spline_id: 22_115}], destination: %{position: {x, _, z}}} =
             VehicleRoutes.flight(22, @tour_hot_rod, vehicle_id, tour.entity)

    assert_in_delta x, -2811.066, 0.01
    assert_in_delta z, -1401.846, 0.01
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  # A Dominion player (faction 166): "Auroria Deployment" is a Dominion quest (Quest2 questPlayerFactionEnum 1), and the
  # Illium guards around the Hot Rod (faction 170) are friendly to the Dominion (Faction2Relationship 770) and hostile to
  # an Exile (686). A Guardsman 5 m away and the gate guards hold rifles, which reach 25 m once creatures strike with
  # the weapon they hold, so an Exile standing here is shot dead before the boarding.
  defp enter_near(zone, id, {x, y, z}),
    do:
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 14, faction_id: 166],
        health: 1_000
      )
end
