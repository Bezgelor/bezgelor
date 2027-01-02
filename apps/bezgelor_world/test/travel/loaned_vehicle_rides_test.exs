defmodule BezgelorWorld.Travel.LoanedVehicleRidesTest do
  @moduledoc """
  GitHub #1066, "Flying South for the War" (6562): "Board the Dominion Escort Ship and fly to Gildgrass
  Airfield" (QuestObjective 10191) counted at boarding, but the ship (Creature2 29977, a Taxi) stood still
  for 5 s and put its rider down where they got in, in Hycrest.

  The client has its flight: Spline2 9513, which nothing else uses, starts 0.9 m from the ship and ends
  over the airfield's landing pad (WorldLocation2 24613), 39.0 m from the quest's receiver (21282). The
  route generator looked for an end within 30 m of it. The vehicles of the two "Priorities" quests
  (5529, 5716) missed their splines the same way: their ends are 38.1 m and 31.7 m from the receivers.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter, TaxiFlight, Teleport}
  alias BezgelorProtocol.Handler.VehicleBoardHandler
  alias BezgelorWorld.Quest.MemoryStore

  # {quest, vehicle, world, where it stands, its Spline2, the quest's receiver WorldLocation2}
  @ship {6562, 29_977, 22, {-2476.76, -873.854, -1969.35}, 9513, 21_282}
  @hoverbike {5529, 25_119, 51, {3461.05, -939.939, -405.215}, 10_591, 18_178}
  @mount {5716, 25_120, 51, {3470.002, -941.524, -402.363}, 10_590, 27_987}

  setup do
    for key <- [:taxi_landing_ms, :taxi_vanish_ms, :taxi_takeoff_ms] do
      before = Application.fetch_env!(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, 100)
      on_exit(fn -> Application.put_env(:bezgelor_world, key, before) end)
    end

    :ok
  end

  test "the Dominion Escort Ship flies from Hycrest to Gildgrass Airfield" do
    {_, _, _, hycrest, _, _} = @ship
    {zone, guid, flight} = board(@ship)

    # The copy the rider flies in lands on the airfield's pad, at the ground the airfield's units stand on.
    {x, y, z} = flight.destination.position
    assert_in_delta x, -2201.951, 0.1
    assert_in_delta y, -904.715, 0.1
    assert_in_delta z, -835.03, 0.1

    assert distance(hycrest, flight.destination.position) > 1_000.0

    assert_set_down(@ship, zone, guid, flight)
  end

  # As the recordings have them (GitHub #4307): https://www.youtube.com/watch?v=AKXGAvAma9o, 22:28.7 to 23:09.5, and
  # https://www.youtube.com/watch?v=uueIsInCGe8, 12:32.6 to 13:03.7.
  test "Krag's Hoverbike drives to Raxen's Holdout, under way at once, in 40 s" do
    assert_recorded(@hoverbike, 40_700)
  end

  test "Kezzia's Mount rides to Inception's Stand, under way at once, in 31 s" do
    assert_recorded(@mount, 31_100)
  end

  # The player with the quest just taken uses the vehicle: the client's ClientVehicleBoard, through its
  # handler. Returns the flight the zone asks of the player's connection.
  defp board({quest, creature_id, world_id, {x, y, z} = at, spline_id, _receiver}) do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(world_id: world_id, instance_id: 840_000 + System.unique_integer([:positive]))

    assert [vehicle] = creatures_of(zone, creature_id, at, 1.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 25],
        health: 1_000
      )

    collect_packets(300)

    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(vehicle.entity.guid, 32)
      |> PacketWriter.write_bits(3, 2)
      |> PacketWriter.write_bits(0, 3)
      |> PacketWriter.to_binary()

    VehicleBoardHandler.handle(payload, connection_state(zone, guid))

    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    assert %{splines: [%{spline_id: ^spline_id}], destination: %{world_id: ^world_id}} = flight
    # The count is recorded by the zone after the board, not before the route is sent.
    BezgelorWorld.TestHelpers.wait_until(fn -> objectives(id, quest) == [1] end)
    assert objectives(id, quest) == [1]
    {zone, guid, flight}
  end

  # No time on the pad, the spline at the recorded length, the vehicle in use and out of its rider's view where
  # it was parked, and at the end gone at once, its rider dropping to the ground.
  defp assert_recorded({_, creature_id, _, at, _, receiver} = ride, recorded_ms) do
    {zone, guid, flight} = board(ride)
    [%{entity: %{guid: parked}}] = creatures_of(zone, creature_id, at, 1.0)
    collect_packets(200)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    assert [%{kind: :hold, ms: 0}, %{kind: :spline, ms: ms}] = state.session_data.taxi_flight.legs
    assert_in_delta ms, recorded_ms, 1_000

    {ops, in_use} = 300 |> collect_packets() |> ops_and_use()
    assert :server_vehicle_passenger_add in ops
    assert [{copy, 1}] = in_use
    assert copy != parked
    assert parked in Instance.hidden_units(zone, guid)

    fly_on(state, 10)
    {ops, _} = 400 |> collect_packets() |> ops_and_use()
    assert :server_entity_destroy in ops

    {x, ground, z} = flight.destination.position
    assert {:ok, %{position: {^x, seat, ^z}}} = Instance.get_entity(zone, guid)
    assert_in_delta seat - ground, 2.0, 0.01
    {:ok, location} = Teleport.world_location(receiver)
    assert distance(flight.destination.position, location.position) < 45.0
  end

  defp ops_and_use(packets) do
    {Enum.map(packets, &elem(&1, 0)),
     for(
       {:server_unit_in_use, <<unit::little-32, used, _::bitstring>>} <- packets,
       do: {unit, used}
     )}
  end

  # Flies the route to its end: the rider stands at its destination, by the quest's receiver.
  defp assert_set_down({_, _, _, _, _, receiver}, zone, guid, flight) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    state = fly_on(state, 10)
    refute Map.has_key?(state.session_data, :taxi_flight)
    collect_packets(600)

    {:ok, rider} = Instance.get_entity(zone, guid)
    assert rider.position == flight.destination.position
    {:ok, location} = Teleport.world_location(receiver)
    assert distance(rider.position, location.position) < 45.0
  end

  defp fly_on(%{session_data: %{taxi_flight: %{ref: ref}}} = state, legs) when legs > 0 do
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    fly_on(state, legs - 1)
  end

  defp fly_on(state, _legs), do: state

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp objectives(id, quest),
    do: (id |> MemoryStore.dump() |> get_in([:quests, quest]) || %{})[:objectives]

  # The rider's connection, as the handler and the flight see it (the test process runs it).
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
end
