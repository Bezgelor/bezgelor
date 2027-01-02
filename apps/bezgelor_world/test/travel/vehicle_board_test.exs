defmodule BezgelorWorld.Travel.VehicleBoardTest do
  @moduledoc """
  bez-c57: "Pack Your Bags" (4767) asks to "Jump into the Stinger at Kriton's Command Post"
  (QuestObjective 6972, SucceedCSI on the Exile Stinger 20169). The Stinger has no activate
  spell and no prompt: the client boards it through its "Vehicle" activation, which it offers
  only for a unit created as a vehicle (EntityType 3 or 9 with its UnitVehicle), and which
  sends ClientVehicleBoard (0x01B0). Until bez-ie6 walking past it counted; now boarding does
  (`BezgelorWorld.Zone.VehicleSeats`).

  The Stinger is a Taxi (EntityType 9), and the client never sends its exit,
  ClientVehicleDisembark (0x01AF), from a Taxi (0x14039e400 returns for one): seated as its
  pilot with its own movement, the owner walked off while the client kept the camera on the
  Stinger. The server now seats a Taxi's rider as its passenger, without movement control,
  and sets them down when the ride is over.

  bez-2m8: a quest vehicle with a route (`BezgelorWorld.VehicleRoutes`, the Stinger's is
  Spline2 5470 to Tempest Refuge) flies it as a taxi does, in a copy of the vehicle, and sets
  the rider down at its end; one without (the Deadrock Patrol Copter of Whitevale, 37464) still seats
  the rider for 5 s.

  The owner's ride of 4767 (2026-10-21): "it touched the landing pad diagonally, waited/froze
  for a few seconds then exploded". The copy ended as a flight-path taxi does: StandState 0,
  3.4 s for the taxi model's landing, then ServerEntityDeathState, the taxi model's exit, which
  on the Stinger's own model is its death; and it came down still facing along the spline's
  last segment, a 38 m dive onto the platform. A quest vehicle now turns to the route's
  `destination_yaw` on the way down, sets the rider down half a second after the touchdown, and
  parks for 3 s with no death state before it goes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter, TaxiFlight}

  alias BezgelorProtocol.Packets.World.{
    ClientVehicleBoard,
    ServerEntityCreate,
    ServerMovementControl,
    ServerVehiclePassengerAdd,
    ServerVehiclePassengerRemove
  }

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.VehicleRoutes
  alias BezgelorWorld.Zone.{TaxiVehicle, VehicleSeats}

  @quest 4767
  @stinger 20_169
  # The Stinger's designed spawn: the objective's marker (WorldLocation2 14423) in Galeras.
  @stinger_at {4619.56, -846.473, -2291.065}
  # A Deadrock Patrol Copter of Whitevale (5489), a Taxi with no route.
  @copter 37_464
  @copter_world 51
  @copter_at {1430.5, -994.69, -171.5}
  # Every quest vehicle with a route that is boarded where it stands (tools/vehicle_routes/generate.py; the Caravan
  # Kurg 34531, the yes to a question, has on_to_sylvan_glade_test.exs; the Greenbough Guardian 31734, which stands
  # nowhere until it is called, journey_to_woodhaven_test.exs).
  @routed [
    20_169,
    20_221,
    27_086,
    30_875,
    34_026,
    34_027,
    69_653,
    69_654,
    69_655,
    69_791,
    69_795,
    69_796
  ]

  describe "which units are vehicles" do
    test "the Stinger and the other 1-15 vehicle quest units" do
      assert %{entity_type: 9, unit_vehicle_id: 288, seats: %{0 => 1, 1 => 1, 2 => 0}} =
               VehicleSeats.vehicle(@stinger)

      # The Fire Suppressor (6673), the Hoverbikes (6997, 7055), the Greenbough Guardian (6805).
      for creature_id <- [30_875, 34_026, 34_027, 31_734],
          do: assert(VehicleSeats.vehicle(creature_id), "#{creature_id}")

      # A mount's creature is a Mount (7), not a world vehicle; a plain unit has no UnitVehicle.
      refute VehicleSeats.vehicle(26_217)
      refute ObjectiveRules.inert_scenery?(@stinger)
    end

    test "boarding a routed quest vehicle counts the objective its route belongs to (bez-yvb)" do
      # "Hop on $(creature=69791) for a tour of Illium" (18912): its TargetGroup 12582 holds the tour's
      # sights and not the Hot Rod, which the text names; boarding it counted nothing.
      for creature_id <- @routed do
        {:ok, %{quest_id: quest_id, objective_id: objective_id}} =
          BezgelorData.Store.get_vehicle_route(creature_id)

        {:ok, info} = BezgelorWorld.Quest.Info.get(quest_id)
        objective = Enum.find(info.objectives, &(&1.id == objective_id))
        groups = BezgelorWorld.Quest.Relations.target_groups(creature_id)

        assert ObjectiveRules.matches?(objective, {:activate, creature_id}, groups),
               "#{creature_id}"
      end
    end

    test "a vehicle spawn is created with the Vehicle model; others keep theirs" do
      marked = VehicleSeats.mark(%{entity_type: 0, creature_id: @stinger}, @stinger)
      assert %{entity_type: 9, unit_vehicle_id: 288} = marked
      assert VehicleSeats.vehicle_spawn?(marked)

      # A spawn naming its own entity type keeps it.
      assert %{entity_type: 10} = VehicleSeats.mark(%{entity_type: 10}, @stinger)
      refute VehicleSeats.vehicle_spawn?(%{entity_type: 0})
    end

    test "seats: the type asked for, or with 3 the first free one, passenger first in a Taxi" do
      vehicle = VehicleSeats.vehicle(@stinger)
      assert VehicleSeats.taxi?(vehicle)
      assert {1, 0} = VehicleSeats.seat(vehicle, [], 3)

      assert {0, 0} =
               VehicleSeats.seat(vehicle, [%{seat_type: 1, seat_position: 0, unit_id: 1}], 3)

      full = [
        %{seat_type: 0, seat_position: 0, unit_id: 1},
        %{seat_type: 1, seat_position: 0, unit_id: 2}
      ]

      assert VehicleSeats.seat(vehicle, full, 3) == nil
      assert VehicleSeats.seat(vehicle, [], 2) == nil
      assert {0, 0} = VehicleSeats.seat(vehicle, [], 0)
      assert {1, 0} = VehicleSeats.seat(vehicle, [], 1, 4)
    end

    test "other seat layouts: a passenger-only Taxi, and a Vehicle whose rider drives" do
      # The Fire Suppressor (6673): a Taxi with one passenger seat and no pilot.
      suppressor = VehicleSeats.vehicle(30_875)
      assert %{entity_type: 9, seats: %{0 => 0, 1 => 1, 2 => 0}} = suppressor
      assert {1, 0} = VehicleSeats.seat(suppressor, [], 3)

      # The Stolen Hoverbike (3617): a Vehicle (EntityType 3) with one pilot seat. Its client
      # sends ClientVehicleDisembark, so the server doesn't end its ride.
      hoverbike = VehicleSeats.vehicle(12_046)
      assert %{entity_type: 3, seats: %{0 => 1, 1 => 0, 2 => 0}} = hoverbike
      refute VehicleSeats.taxi?(hoverbike)
      assert {0, 0} = VehicleSeats.seat(hoverbike, [], 3)
      assert VehicleSeats.seat(hoverbike, [], 1) == nil

      # A Vehicle with both: pilot first, the client's own order.
      assert {0, 0} = VehicleSeats.seat(%{hoverbike | seats: %{0 => 1, 1 => 1, 2 => 0}}, [], 3)

      # Only a Taxi's boarding takes the rider's movement control.
      assert [{:player, %BezgelorProtocol.Packets.World.ServerMovementControlRemove{}} | _] =
               VehicleSeats.board(suppressor, 0x4000_0001, 0x2000_0001, {1, 0})

      refute Enum.any?(
               VehicleSeats.board(hoverbike, 0x4000_0001, 0x2000_0001, {0, 0}),
               &match?({_, %BezgelorProtocol.Packets.World.ServerMovementControlRemove{}}, &1)
             )
    end
  end

  describe "ClientVehicleBoard (0x01B0), as the client's pack function writes it" do
    # Pack 0x140089250: uint32 unit id, 2 bits seat type, 3 bits seat position (37 bits).
    test "unit, seat type 3, seat position 0" do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(0x0100_0042, 32)
        |> PacketWriter.write_bits(3, 2)
        |> PacketWriter.write_bits(0, 3)
        |> PacketWriter.to_binary()

      assert byte_size(payload) == 5

      assert {:ok, %ClientVehicleBoard{unit_id: 0x0100_0042, seat_type: 3, seat_position: 0}, _} =
               ClientVehicleBoard.read(PacketReader.new(payload))
    end
  end

  describe "the quest vehicles' routes (bez-2m8)" do
    test "every route loads into a taxi flight from its vehicle" do
      routes =
        for creature_id <- @routed,
            {:ok, route} = BezgelorData.Store.get_vehicle_route(creature_id),
            do: route

      assert length(routes) == length(@routed)

      for %{creature_id: creature_id, world_id: world_id, at: [x, y, z]} = route <- routes do
        %{unit_vehicle_id: vehicle_id} = VehicleSeats.vehicle(creature_id)
        unit = %{position: {x, y, z}, rotation: {0.0, 0.0, 0.0}, display_info: 1, faction: 219}

        assert %{
                 splines: [%BezgelorCore.Spline{} = spline],
                 destination: destination,
                 origin: origin,
                 vehicle: vehicle
               } =
                 VehicleRoutes.flight(world_id, creature_id, vehicle_id, unit),
               "#{creature_id}"

        assert route.spline_ids == [spline.spline_id]
        # The vehicle model's own speed (generate.py: runLand on the ground, runAir in the air).
        assert spline.speed == VehicleRoutes.speed(route)
        assert spline.speed == (route[:speed] || BezgelorWorld.Taxi.flight_speed())

        # (at the start of the route for one that is under way at once: the Fire Suppressor, 1 m from where it stands)
        start = if route[:descent_speed], do: hd(spline.points), else: {x, y, z}
        assert origin.position == start

        assert %{world_id: ^world_id, position: {_, _, _}, rotation: {_, +0.0, +0.0}} =
                 destination

        assert %{
                 creature_id: ^creature_id,
                 vehicle_id: ^vehicle_id,
                 display_info: 1,
                 faction: 219
               } = vehicle
      end
    end

    test "a ground vehicle drives at its model's land speed, a flying one at its air speed" do
      speeds =
        for creature_id <- @routed,
            {:ok, route} = BezgelorData.Store.get_vehicle_route(creature_id),
            into: %{},
            do: {creature_id, {VehicleRoutes.speed(route), route[:ground]}}

      # Creature2ModelInfo 3502 (the Stinger): runAir 30; 1913 (the hoverbikes, tour Grinders and Hot Rods): runLand 16.
      # The Fire Suppressor flies at the pace of its recordings.
      assert speeds[20_169] == {30.0, false}
      assert speeds[30_875] == {19.7, false}

      for creature_id <- [34_026, 34_027, 69_653, 69_654, 69_655, 69_791, 69_795, 69_796],
          do: assert(speeds[creature_id] == {16.0, true}, "#{creature_id}")

      # No speed in the record: the taxi's.
      assert VehicleRoutes.speed(%{}) == BezgelorWorld.Taxi.flight_speed()
    end

    test "no route: in another world, far from the route's start, or a vehicle without one" do
      unit = %{position: @stinger_at, rotation: nil}
      assert VehicleRoutes.flight(51, @stinger, 288, unit)
      refute VehicleRoutes.flight(22, @stinger, 288, unit)
      {x, y, z} = @stinger_at
      refute VehicleRoutes.flight(51, @stinger, 288, %{unit | position: {x + 100.0, y, z}})

      %{unit_vehicle_id: vehicle_id} = VehicleSeats.vehicle(@copter)
      beside = %{unit | position: @copter_at}
      refute VehicleRoutes.flight(@copter_world, @copter, vehicle_id, beside)
    end

    test "a quest vehicle faces its destination on the way down; a taxi keeps its heading" do
      arrival = {1.0, 0.0, 0.0}

      flight = %{
        splines: [%{points: [{0.0, 30.0, 0.0}, {100.0, 30.0, 0.0}], speed: 30.0}],
        destination: %{position: {100.0, 0.0, 0.0}, rotation: arrival},
        pad: {0.0, 0.0, 0.0}
      }

      # A descent: the quest vehicle's turns to the destination's rotation, no extra turn.
      quest = TaxiFlight.legs(Map.put(flight, :vehicle, %{kind: :quest_vehicle}), 2_000)
      assert %{landing: true, rotation: ^arrival} = List.last(quest)
      refute Enum.any?(quest, &Map.has_key?(&1, :turn))

      # A taxi's faces the way it flew (along +X: yaw -pi/2), and never turns on its own.
      for vehicle <- [nil, %{kind: :taxi}, %{creature_id: 37_280}] do
        taxi = TaxiFlight.legs(Map.put(flight, :vehicle, vehicle), 2_000)
        assert %{landing: true, rotation: {yaw, +0.0, +0.0}} = List.last(taxi)
        assert_in_delta yaw, -:math.pi() / 2, 1.0e-9
        refute Enum.any?(taxi, &Map.has_key?(&1, :turn))
      end

      # No descent (the route ends on the destination): the quest vehicle's last leg turns.
      on_ground = %{flight | destination: %{position: {100.0, 30.0, 0.0}, rotation: arrival}}
      legs = TaxiFlight.legs(Map.put(on_ground, :vehicle, %{kind: :quest_vehicle}), 2_000)
      assert [:hold, :path, :path] = Enum.map(legs, & &1.kind)
      assert %{turn: ^arrival, landing: false} = List.last(legs)

      refute on_ground
             |> Map.put(:vehicle, %{kind: :taxi})
             |> TaxiFlight.legs(2_000)
             |> Enum.any?(&Map.has_key?(&1, :turn))

      assert TaxiFlight.turn_commands(arrival) == [
               %{type: :set_rotation, rotation: arrival, blend: true}
             ]
    end

    test "a designed route (points, no Spline2) is one straight path at the taxi speed" do
      legs =
        TaxiFlight.legs(
          %{
            splines: [
              %{points: [{0.0, 30.0, 0.0}, {50.0, 30.0, 0.0}, {100.0, 30.0, 0.0}], speed: 30.0}
            ],
            destination: %{position: {100.0, 0.0, 0.0}},
            pad: {0.0, 0.0, 0.0}
          },
          2_000
        )

      # Straight up from the pad, the path, straight down onto the destination.
      assert [
               %{kind: :hold},
               %{kind: :path} = climb,
               %{kind: :path} = route,
               %{kind: :path} = descent
             ] = legs

      assert climb.points == [{0.0, 0.0, 0.0}, {0.0, 30.0, 0.0}]
      assert %{points: [_, _, _], speed: 30.0, landing: false} = route
      assert descent.points == [{100.0, 30.0, 0.0}, {100.0, 0.0, 0.0}]
      assert descent.landing
      assert climb.speed == TaxiFlight.vertical_speed()
      assert_in_delta route.ms, 100.0 / 30.0 * 1000, 0.01
    end
  end

  describe "at Kriton's Command Post: the Stinger flies to Tempest Refuge" do
    setup do
      id = 71_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
      zone = start_zone(world_id: 51, instance_id: 810_000 + System.unique_integer([:positive]))
      [stinger] = creatures_of(zone, @stinger, @stinger_at, 5.0)

      for {key, ms} <- [taxi_landing_ms: 100, taxi_vanish_ms: 100, taxi_takeoff_ms: 100] do
        before = Application.fetch_env!(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, ms)
        on_exit(fn -> Application.put_env(:bezgelor_world, key, before) end)
      end

      {:ok, id: id, zone: zone, stinger: stinger}
    end

    test "the Stinger is a vehicle unit: a Taxi with UnitVehicle 288 and no passengers", %{
      stinger: stinger
    } do
      assert VehicleSeats.vehicle_spawn?(stinger.spawn_def)
      packet = ServerEntityCreate.from_creature(stinger)
      assert %{entity_type: 9, unit_vehicle_id: 288, passengers: []} = packet
      assert {:ok, _} = ServerEntityCreate.write(packet, PacketWriter.new())
    end

    test "walking past it does not get in", %{id: id, zone: zone} do
      {x, y, z} = @stinger_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 40.0, y, z},
          character: [level: 14],
          health: 1_000
        )

      collect_packets(200)
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)
      Instance.player_moved(zone, guid, {x - 1.0, y, z}, nil)
      _ = Instance.info(zone)
      assert objectives(id) == [0]
    end

    test "boarding is measured from its body: 6.5 m off it boards, 8 m off it does not", %{
      id: id,
      zone: zone,
      stinger: stinger
    } do
      {x, y, z} = @stinger_at
      body = BezgelorWorld.Spell.Unit.hit_radius(@stinger)
      guid = enter_near(zone, id, {x + body + 6.0, y, z})
      # enter_near stands 2 m further along x: 8 m off the body.
      collect_packets(300)

      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      refute_receive {:connection_message, {:vehicle_route, _}}, 300

      # 7.5 m from the Stinger's centre (body 1 m): past the 5 m reach plus 2 m slack from the centre.
      Instance.player_moved(zone, guid, {x + body + 6.5, y, z}, nil)
      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, _}}, 1_000
    end

    test "boarding it: the objective, the flight asked of the connection, the Stinger out of the rider's view",
         %{id: id, zone: zone, stinger: stinger} do
      guid = enter_near(zone, id, @stinger_at)
      collect_packets(300)

      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
      ops = collect_packets(300) |> Enum.map(&elem(&1, 0))

      assert %{
               splines: [%{spline_id: 5470}],
               origin: %{position: @stinger_at},
               destination: %{world_id: 51, position: {dx, _, dz}},
               vehicle: %{creature_id: @stinger, vehicle_id: 288}
             } = flight

      # Tempest Refuge: quest 4767's receiver, WorldLocation2 12912.
      assert :math.sqrt((dx - 5182.5) ** 2 + (dz + 2302.0) ** 2) < 30.0

      assert :server_quest_objective_update in ops
      assert objectives(id) == [1]

      # Nobody sits in the world Stinger: the rider rides its copy, and the Stinger, which has
      # nothing more for them, leaves their view.
      refute :server_vehicle_passenger_add in ops
      assert %{passengers: []} = passengers(zone, stinger)

      assert_receive {:connection_message, {:hide_creature, unit}}
                     when unit == stinger.entity.guid

      assert [_] = creatures_of(zone, @stinger, @stinger_at, 5.0)
    end

    test "the flight: it takes off from the Stinger, follows Spline2 5470, sets the rider down at Tempest Refuge",
         %{id: id, zone: zone, stinger: stinger} do
      guid = enter_near(zone, id, @stinger_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
      collect_packets(200)

      {packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      assert [{:server_movement_control_remove, _}] = packets

      assert %{vehicle: taxi, splines: [%{spline_id: 5470} = spline]} =
               state.session_data.taxi_flight

      assert is_integer(taxi) and taxi != stinger.entity.guid

      # The copy appears where the Stinger stands, the rider in its passenger seat, and takes off.
      boarding = collect_packets(300)
      assert taxi in Enum.map(boarding, &taxi_create/1)

      assert payload(boarding, :server_vehicle_passenger_add) ==
               encode(%ServerVehiclePassengerAdd{
                 self: taxi,
                 seat_type: 1,
                 seat_position: 0,
                 unit_id: guid
               })

      assert :server_entity_stand_state in Enum.map(boarding, &elem(&1, 0))
      {:ok, on_pad} = Instance.get_entity(zone, guid)
      assert on_pad.position == @stinger_at

      # On the pad, the short climb to the spline's start, the spline; its end is the destination.
      assert [:hold, :path, :spline] = Enum.map(state.session_data.taxi_flight.legs, & &1.kind)
      {ex, ey, ez} = List.last(spline.points)
      {tx, ty, tz} = flight.destination.position
      assert abs(ex - tx) < 0.01 and abs(ey - ty) < 0.01 and abs(ez - tz) < 0.01

      {[], state} = leg_end(state)
      {[], state} = leg_end(state)
      hop = collect_packets(300)

      assert Enum.any?(hop, &command_is?(&1, taxi, TaxiFlight.hop_commands(spline))),
             "the copy flies Spline2 5470"

      # The end of the spline: the landing, the rider off at Tempest Refuge, control back, the
      # copy gone; the world Stinger is still at Kriton's Command Post.
      {[], state} = leg_end(state)
      refute Map.has_key?(state.session_data, :taxi_flight)
      landing = collect_packets(600)
      ops = Enum.map(landing, &elem(&1, 0))

      assert Enum.filter(
               ops,
               &(&1 in [
                   :server_taxi_landing,
                   :server_vehicle_passenger_remove,
                   :server_movement_control
                 ])
             ) == [
               :server_taxi_landing,
               :server_vehicle_passenger_remove,
               :server_movement_control
             ]

      assert payload(landing, :server_vehicle_passenger_remove) ==
               encode(%ServerVehiclePassengerRemove{self: taxi, passenger: guid})

      assert taxi in for(
               {:server_entity_destroy, <<unit::little-32, _::bits>>} <- landing,
               do: unit
             )

      {:ok, entity} = Instance.get_entity(zone, guid)
      assert entity.position == flight.destination.position
      assert state.session_data.entity.position == flight.destination.position
      assert [_] = creatures_of(zone, @stinger, @stinger_at, 5.0)
      assert objectives(id) == [1]
    end

    test "the end of the ride: the copy turns to destination_yaw on the way down, the rider is set down with control, no death state",
         %{id: id, zone: zone, stinger: stinger} do
      guid = enter_near(zone, id, @stinger_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000

      # A quest vehicle, arriving facing the route's destination_yaw, level.
      assert %{vehicle: %{kind: :quest_vehicle}, destination: %{rotation: arrival}} = flight
      assert {-0.6205, +0.0, +0.0} = arrival

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      %{vehicle: taxi} = state.session_data.taxi_flight
      collect_packets(300)

      # Spline2 5470 ends on the platform: no descent. Its last leg turns to the arrival.
      assert [:hold, :path, :spline] = Enum.map(state.session_data.taxi_flight.legs, & &1.kind)
      assert %{kind: :spline, turn: ^arrival} = List.last(state.session_data.taxi_flight.legs)

      refute Enum.any?(
               Enum.drop(state.session_data.taxi_flight.legs, -1),
               &Map.has_key?(&1, :turn)
             )

      {[], state} = leg_end(state)
      {[], state} = leg_end(state)
      collect_packets(300)

      # vehicle_route_turn_ms before the spline ends: the turn, on its own (the spline goes on).
      {[], state} = flight_event(state, :turn)
      turn = collect_packets(300)

      assert Enum.any?(turn, &command_is?(&1, taxi, TaxiFlight.turn_commands(arrival))),
             "the copy turns to destination_yaw"

      assert %{taxi: %{guid: ^taxi, rotation: ^arrival}} = player_info(zone, guid)

      # The spline's end: the touchdown facing the arrival, the rider off a beat later with
      # control back, the copy parked (no death state: on its own model that is an explosion),
      # then removed.
      {[], state} = leg_end(state)
      landing = collect_until_destroy(taxi, 2_000)
      ops = Enum.map(landing, &elem(&1, 0))

      refute :server_entity_death_state in ops

      assert Enum.filter(
               ops,
               &(&1 in [
                   :server_taxi_landing,
                   :server_vehicle_passenger_remove,
                   :server_movement_control,
                   :server_entity_destroy
                 ])
             ) == [
               :server_taxi_landing,
               :server_vehicle_passenger_remove,
               :server_movement_control,
               :server_entity_destroy
             ]

      assert payload(landing, :server_movement_control) ==
               encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: guid})

      # The rider stands at the destination, facing the arrival.
      {:ok, entity} = Instance.get_entity(zone, guid)
      assert entity.position == flight.destination.position
      assert entity.rotation == arrival
      assert state.session_data.entity.position == flight.destination.position
      assert %{taxi: nil} = player_info(zone, guid)
    end

    test "the end of the ride's waits: no taxi landing to wait for, a short beat, a short park" do
      quest_vehicle = %{kind: :quest_vehicle}

      for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
        value = Application.fetch_env!(:bezgelor_world, key)
        Application.delete_env(:bezgelor_world, key)
        on_exit(fn -> Application.put_env(:bezgelor_world, key, value) end)
      end

      # Set down at the touchdown, the rider off 0.5 s after; parked 3 s.
      assert TaxiVehicle.landing_waits(quest_vehicle, 0) == {0, 500}
      assert TaxiVehicle.landing_waits(quest_vehicle, 1_700) == {1_700, 2_200}
      assert TaxiVehicle.vanish_ms(quest_vehicle) == 3_000
      assert TaxiFlight.turn_ms() == 3_000

      # A taxi's are unchanged: its landing, then its exit (test config: 60 ms each).
      assert TaxiVehicle.landing_waits(%{kind: :taxi}, 0) == TaxiVehicle.landing_waits(0)
      assert TaxiVehicle.vanish_ms(%{kind: :taxi}) == TaxiVehicle.vanish_ms()
    end

    test "logging out mid-ride lands at the end", %{id: id, zone: zone, stinger: stinger} do
      guid = enter_near(zone, id, @stinger_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      {[], state} = leg_end(state)
      {[], state} = leg_end(state)
      collect_packets(200)

      # As the connection does when the player leaves the world (Connection.leave_world/1).
      state = TaxiFlight.land(state)
      refute Map.has_key?(state.session_data, :taxi_flight)
      assert state.session_data.entity.position == flight.destination.position
      {:ok, entity} = Instance.get_entity(zone, guid)
      assert entity.position == flight.destination.position

      # The copy leaves the zone with its passenger.
      %{taxi: %{guid: taxi}} =
        GenServer.call(Instance.via_tuple(51, elem(zone, 1)), :get_state).player_info[guid]

      assert {:ok, _} = Instance.leave(zone, guid)

      refute Map.has_key?(
               GenServer.call(Instance.via_tuple(51, elem(zone, 1)), :get_state).player_info,
               guid
             )

      assert is_integer(taxi)
    end

    test "too far away to board: nothing", %{id: id, zone: zone, stinger: stinger} do
      {x, y, z} = @stinger_at

      guid =
        enter(zone, connection(),
          id: id,
          position: {x + 30.0, y, z},
          character: [level: 14],
          health: 1_000
        )

      collect_packets(200)
      Instance.board_vehicle(zone, guid, stinger.entity.guid, 3, 0)
      refute_packet(:server_vehicle_passenger_add, 400)
      refute_received {:connection_message, {:vehicle_route, _}}
      assert objectives(id) == [0]
    end
  end

  describe "in Thayd: the first tour is done when the Grinder sets its rider down (bez-yvb)" do
    # Thayd Tour: Spaceships and Science (9898): "Hop on Jakke's Tour Grinder" (18895, boarding) and
    # "Take the first tour of Thayd" (18896, BezgelorWorld.Escorts' ride on 69653: Spline2 22053).
    @tour 9898
    @grinder 69_653
    @grinder_at {3930.479, -776.211, -2393.486}

    setup do
      id = 73_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)
      MemoryStore.save_quest(id, %{id: @tour, state: 1, flags: 2, objectives: [0, 0], reset: nil})
      zone = start_zone(world_id: 51, instance_id: 830_000 + System.unique_integer([:positive]))
      [grinder] = creatures_of(zone, @grinder, @grinder_at, 5.0)
      {:ok, id: id, zone: zone, grinder: grinder}
    end

    test "boarding counts the hop on, the end of the route the tour", %{id: id, zone: zone, grinder: grinder} do
      assert BezgelorWorld.Escorts.rides(@grinder) == [{@tour, 18_896}]

      guid = enter_near(zone, id, @grinder_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, grinder.entity.guid, 3, 0)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
      assert %{splines: [%{spline_id: 22_053, speed: 16.0}]} = flight
      assert eventually(fn -> objectives(id, @tour) == [1, 0] end, 1_000), inspect(objectives(id, @tour))

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      state = Enum.reduce_while(1..10, state, fn _, state -> fly_on(state) end)
      refute Map.has_key?(state.session_data, :taxi_flight)

      # The rider is set down at the end of the tour: done.
      assert eventually(fn -> objectives(id, @tour) == [1, 1] end, 2_000), inspect(objectives(id, @tour))
    end
  end

  describe "in Whitevale: the Deadrock Patrol Copter has no route" do
    setup do
      id = 72_000 + System.unique_integer([:positive])
      instance_id = 820_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: @copter_world, instance_id: instance_id)
      [copter] = creatures_of(zone, @copter, @copter_at, 5.0)
      {:ok, id: id, zone: zone, copter: copter}
    end

    test "boarding it seats the rider: the passenger seat, no movement control, no flight", %{
      id: id,
      zone: zone,
      copter: copter
    } do
      guid = enter_near(zone, id, @copter_at)
      collect_packets(300)

      Instance.board_vehicle(zone, guid, copter.entity.guid, 3, 0)
      packets = collect_packets(500)
      ops = Enum.map(packets, &elem(&1, 0))

      # The movement control goes before the seat and the platform command, so the client
      # applies the server's SetPlatform to the player's unit (Zone.Vehicles).
      assert [
               :server_movement_control_remove,
               :server089b,
               :server_vehicle_passenger_add,
               :server_entity_command
             ] =
               player_sequence(packets, guid)

      assert payload(packets, :server_vehicle_passenger_add) ==
               encode(%ServerVehiclePassengerAdd{
                 self: copter.entity.guid,
                 seat_type: 1,
                 seat_position: 0,
                 unit_id: guid
               })

      refute_received {:connection_message, {:vehicle_route, _}}

      # Seated: the copter stays in the player's view, and the player stays seated.
      refute :server_entity_destroy in ops
      refute :server_vehicle_passenger_remove in ops
    end

    test "the ride is over after world_vehicle_ride_ms (5 s): off the platform, out of the seat, then movement back",
         %{
           id: id,
           zone: zone,
           copter: copter
         } do
      assert VehicleSeats.ride_ms() == 5_000
      Application.put_env(:bezgelor_world, :world_vehicle_ride_ms, 300)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :world_vehicle_ride_ms) end)

      guid = enter_near(zone, id, @copter_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, copter.entity.guid, 3, 0)

      # The client of a Taxi's rider sends no exit: the server sets them down, in the taxi
      # landing's order (Zone.Vehicles: off the platform before anything else).
      off = collect_packets(1_000)

      assert [
               # boarding
               :server_movement_control_remove,
               :server089b,
               :server_vehicle_passenger_add,
               :server_entity_command,
               # the ride is over
               :server_entity_command,
               :server_vehicle_passenger_remove,
               :server_movement_control
             ] = player_sequence(off, guid)

      assert payload(off, :server_movement_control) ==
               encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: guid})

      # The player's unit is back in the world where the player boarded from, not where the copter
      # stands (GitHub #2963); the copter (a world unit, not the player's) stays in the zone.
      assert {:ok, %{position: position}} = Instance.get_entity(zone, guid)
      assert position == beside(@copter_at)
      refute position == copter.entity.position
      assert [_] = creatures_of(zone, @copter, @copter_at, 5.0)

      # Its seat is free again.
      assert %{passengers: []} = passengers(zone, copter)
    end

    test "the client's exit (ClientVehicleDisembark) also sets the rider down", %{
      id: id,
      zone: zone,
      copter: copter
    } do
      guid = enter_near(zone, id, @copter_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, copter.entity.guid, 3, 0)
      await_packet(:server_vehicle_passenger_add)

      Instance.dismount(zone, guid)
      off = collect_packets(500)

      assert payload(off, :server_vehicle_passenger_remove) ==
               encode(%ServerVehiclePassengerRemove{self: copter.entity.guid, passenger: guid})

      assert :server_movement_control in Enum.map(off, &elem(&1, 0))

      # The client is told the same place the server keeps: where the player boarded from.
      assert {:ok, %{position: position, rotation: rotation}} = Instance.get_entity(zone, guid)
      assert position == beside(@copter_at)

      down = TaxiFlight.off_vehicle_commands(beside(@copter_at), rotation)
      assert Enum.any?(off, &command_is?(&1, guid, down))
    end

    # GitHub #2963: Illium's Protostar Snowtron 9000 stood in the closed well of the Luminous Gardens
    # (WorldLocation2 50116, map prop prp_well_imperiumwater), and its rider was set down in the well.
    test "a rider gets down where they boarded from, or at a vehicle that has moved since" do
      well = {-3049.234, -907.906, -704.574}
      beside = {-3044.2, -907.9, -704.6}
      seat = %{from: {beside, {1.0, 0.0, 0.0}}, at: well, drives: false}
      snowtron = %{position: well, rotation: {0.0, 0.0, 0.0}}

      assert VehicleSeats.set_down(seat, snowtron, snowtron) == {beside, {1.0, 0.0, 0.0}}

      # The vehicle is gone (it died or was hidden).
      assert VehicleSeats.set_down(seat, nil, nil) == {beside, {1.0, 0.0, 0.0}}

      # It carried its rider away.
      away = {-3000.0, -907.9, -700.0}
      assert VehicleSeats.set_down(seat, %{position: away, rotation: nil}, nil) == {away, nil}
    end

    test "a pilot who drove off gets down where they drove to; one who only rocked in the well does not" do
      well = {-3049.234, -907.906, -704.574}
      from = {{-3044.2, -907.9, -704.6}, {1.0, 0.0, 0.0}}
      seat = %{from: from, at: well, drives: true, boarded_at: 0}
      snowtron = %{position: well, rotation: {0.0, 0.0, 0.0}}
      driven = %{position: {-3000.0, -907.9, -700.0}, rotation: {2.0, 0.0, 0.0}}
      rocked = %{position: {-3048.0, -907.9, -705.5}, rotation: {2.0, 0.0, 0.0}}

      assert VehicleSeats.set_down(seat, snowtron, driven, 4_000) ==
               {driven.position, driven.rotation}

      assert VehicleSeats.set_down(seat, snowtron, rocked, 4_000) == from

      # Not a drive: a place on the vehicle, read as the world's origin, 3.2 km away after 4 s.
      origin = %{position: {0.0, 0.0, 0.0}, rotation: {0.0, 0.0, 0.0}}
      assert VehicleSeats.set_down(seat, snowtron, origin, 4_000) == from

      # A passenger's own client does not move the vehicle.
      assert VehicleSeats.set_down(%{seat | drives: false}, snowtron, driven, 4_000) == from

      # A Vehicle's pilot drives, not its passenger; the server drives a Taxi. (The Snowtron itself seats nobody yet.)
      assert VehicleSeats.vehicle(70_852) == nil
      assert VehicleSeats.drives?(%{entity_type: 3}, 0)
      refute VehicleSeats.drives?(%{entity_type: 3}, 1)
      refute VehicleSeats.drives?(VehicleSeats.vehicle(@copter), 0)
    end

    test "logging out seated: the others see the seat emptied, the copter stays, the seat is free",
         %{
           id: id,
           zone: zone,
           copter: copter
         } do
      guid = enter_near(zone, id, @copter_at)
      collect_packets(300)
      Instance.board_vehicle(zone, guid, copter.entity.guid, 3, 0)
      await_packet(:server_vehicle_passenger_add)

      # Another player watching, then the rider logs out.
      other =
        enter(zone, connection(),
          id: id + 1,
          position: @copter_at,
          character: [level: 14],
          health: 1_000
        )

      collect_packets(300)

      # The place the logout saves is where the player boarded from, not the vehicle's (GitHub #2963).
      assert {:ok, %{position: position}, :here} = Instance.leave_status(zone, guid)
      assert position == beside(@copter_at)
      ops = collect_packets(400) |> Enum.map(&elem(&1, 0))
      assert :server_vehicle_passenger_remove in ops

      assert %{passengers: []} = passengers(zone, copter)
      assert [_] = creatures_of(zone, @copter, @copter_at, 5.0)
      assert {:ok, _} = Instance.get_entity(zone, other)
    end
  end

  defp payload(packets, opcode),
    do: Enum.find_value(packets, fn {op, data} -> if op == opcode, do: data end)

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp passengers(zone, unit),
    do: %{passengers: Map.get(Instance.get_creature(zone, unit.entity.guid), :passengers) || []}

  # The seat and control packets, and the player's own entity commands, in the order sent.
  defp player_sequence(packets, guid) do
    for {op, data} <- packets,
        op in [:server_movement_control_remove, :server089b, :server_vehicle_passenger_add] or
          op in [:server_vehicle_passenger_remove, :server_movement_control] or
          (op == :server_entity_command and match?(<<^guid::little-32, _::binary>>, data)),
        do: op
  end

  defp objectives(id, quest \\ @quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  # The flight's legs, one after the other, to its end.
  defp fly_on(state) do
    if Map.has_key?(state.session_data, :taxi_flight) do
      {_packets, state} = leg_end(state)
      {:cont, state}
    else
      {:halt, state}
    end
  end

  # Where `enter_near/3` puts the player: 2 m from the unit.
  defp beside({x, y, z}), do: {x + 2.0, y, z}

  defp enter_near(zone, id, at),
    do:
      enter(zone, connection(),
        id: id,
        position: beside(at),
        character: [level: 14],
        health: 1_000
      )

  # The rider's connection, as BezgelorProtocol.TaxiFlight sees it (the test process runs it).
  defp connection_state({world_id, instance_id} = zone, guid) do
    {:ok, entity} = Instance.get_entity(zone, guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid,
        entity: entity
      }
    }
  end

  # The flight's next leg: as when the current one's timer fires.
  defp leg_end(state), do: flight_event(state, :leg_end)

  defp flight_event(state, event) do
    %{ref: ref} = state.session_data.taxi_flight
    TaxiFlight.handle({:taxi_flight, ref, event}, state)
  end

  defp player_info({world_id, instance_id}, guid),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]

  # The packets up to `unit`'s ServerEntityDestroy.
  defp collect_until_destroy(unit, timeout) do
    receive do
      {:sent, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"

        case {op, data} do
          {:server_entity_destroy, <<^unit::little-32, _::bits>>} -> [{op, data}]
          packet -> [packet | collect_until_destroy(unit, timeout)]
        end
    after
      timeout -> flunk("no ServerEntityDestroy of #{unit} within #{timeout} ms")
    end
  end

  # ServerEntityCreate of an EntityType 9 (Taxi) unit: its guid, else nil.
  defp taxi_create({:server_entity_create, <<guid::little-32, rest::bitstring>>}) do
    case PacketReader.read_bits(PacketReader.new(rest), 6) do
      {:ok, 9, _} -> guid
      _ -> nil
    end
  end

  defp taxi_create(_packet), do: nil

  # A ServerEntityCommand payload is `commands` for `unit` (all but its time).
  defp command_is?({:server_entity_command, data}, unit, commands) do
    expected = BezgelorProtocol.CreatureMovement.encode(unit, commands)

    byte_size(data) == byte_size(expected) and
      binary_part(data, 0, 4) == binary_part(expected, 0, 4) and
      binary_part(data, 8, byte_size(data) - 8) ==
        binary_part(expected, 8, byte_size(expected) - 8)
  end

  defp command_is?(_packet, _unit, _commands), do: false
end
