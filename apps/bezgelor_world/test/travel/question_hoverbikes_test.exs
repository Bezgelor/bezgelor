defmodule BezgelorWorld.Travel.QuestionHoverbikesTest do
  @moduledoc """
  The hoverbikes that ask a yes/no question and are no quest's (GitHub #4247): a yes is a ride, for whoever can use them.

  The three Thermock Hoverbikes at Thermock Hold (report 4670) asked and did nothing: a yes is the ride along Spline2 5457
  to the Gas 'n' Guzzle in the Thermock Hoverbike Taxi 54751. Raxen's Hoverbike Rental Agent stands at both ends for who
  has done "Rush Order Patch Job" (5130), and gives no ride. The Exile Hoverbike outside Woodhaven (report 830) teleported
  its user to the end of its own way, Spline2 20065: a yes is the ride there in 60248.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PositionSave, TaxiFlight}
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @bike 20_136
  @taxi 54_751
  @question 61_176
  @bikes [
    {4707.472, -938.624, -711.769},
    {4708.465, -938.52, -707.795},
    {4709.055, -938.338, -703.892}
  ]
  @middle Enum.at(@bikes, 1)
  @agent 21_663
  @agents [{4712.5, -938.031, -713.5}, {5405.5, -851.25, -1284.5}]

  setup do
    # (the tests' own waits are short: a vehicle that waited for its rider or stayed parked would show)
    for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
      old = Application.get_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, key, old) end)
    end

    id = 79_000 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)
    zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone, pid: zone_pid(zone)}
  end

  test "a yes at each of the three bikes is the ride to the Gas 'n' Guzzle, with no quest", ctx do
    for {at, i} <- Enum.with_index(@bikes) do
      {guid, bike} = stand_by(ctx, ctx.id + i, at)
      cast_id = ask(ctx, guid, bike)
      refute_received {:connection_message, {:vehicle_route, _}}

      answer(ctx.zone, guid, cast_id, 1)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000

      assert %{
               taken_in_air: true,
               splines: [%{spline_id: 5457, speed: 30.0, points: [start | _], cycle_ms: ms}],
               origin: %{position: start},
               destination: %{world_id: 51, position: {5396.295, -851.473, -1284.307}},
               vehicle: %{
                 creature_id: @taxi,
                 vehicle_id: 287,
                 display_info: 22_788,
                 faction: 171,
                 park_ms: 0,
                 set_down_ms: 0
               }
             } = flight

      # 1282 m at 30 m/s, the speed of the recorded ride of the same model (Krag's Hoverbike).
      assert_in_delta ms, 42_700, 500
      # The parked bike stays, for its rider too, and can be used again.
      refute bike in Instance.hidden_units(ctx.zone, guid)
      Instance.leave(ctx.zone, guid)
      collect_packets(200)
    end

    assert zone_pid(ctx.zone) == ctx.pid
  end

  test "a no and a window that runs out give no ride, and the bike asks again", ctx do
    {guid, bike} = stand_by(ctx, ctx.id, @middle)

    # (the client answers 0 for both)
    for _ <- 1..2 do
      answer(ctx.zone, guid, ask(ctx, guid, bike), 0)
      refute_receive {:connection_message, {:vehicle_route, _}}, 700
    end

    answer(ctx.zone, guid, ask(ctx, guid, bike), 1)
    assert_receive {:connection_message, {:vehicle_route, _}}, 2_000
  end

  test "at the end the bike goes and its rider drops; one who logs out on the way is stored there",
       ctx do
    {guid, bike} = stand_by(ctx, ctx.id, @middle)
    flight = ride(ctx, guid, bike)
    {_packets, state} = TaxiFlight.start(connection_state(ctx.zone, guid), flight)
    assert [%{kind: :hold, ms: 0}, %{kind: :spline} = leg] = state.session_data.taxi_flight.legs
    refute Map.has_key?(leg, :turn)
    ridden = state.session_data.taxi_flight.vehicle

    # The ridden one is in use: the client offers it to nobody, its own rider included.
    assert for(
             {:server_unit_in_use, <<unit::little-32, used, _::bitstring>>} <-
               collect_packets(300),
             do: {unit, used}
           ) ==
             [{ridden, 1}]

    # Logged out on the way.
    landed = TaxiFlight.land(state)
    assert landed.session_data.entity.position == flight.destination.position

    %{ref: ref} = state.session_data.taxi_flight
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    refute Map.has_key?(state.session_data, :taxi_flight)

    ops = 400 |> collect_packets() |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert :server_entity_destroy in ops

    {x, y, z} = flight.destination.position
    assert {:ok, %{position: {^x, seat, ^z}}} = Instance.get_entity(ctx.zone, guid)
    assert_in_delta seat - y, 2.0, 0.01

    # Logged out before the feet are down, the rider is stored on the ground.
    falling = %{state.session_data.entity | position: {x, seat - 0.5, z}}
    now = System.monotonic_time(:millisecond)
    assert PositionSave.place(state.session_data, falling, now).position == {x, y, z}
    assert zone_pid(ctx.zone) == ctx.pid
  end

  test "two players at one bike each ride their own", ctx do
    {one, bike} = stand_by(ctx, ctx.id, @middle)
    {two, ^bike} = stand_by(ctx, ctx.id + 1, @middle)

    [a, b] =
      for guid <- [one, two] do
        {_packets, state} =
          TaxiFlight.start(connection_state(ctx.zone, guid), ride(ctx, guid, bike))

        # (both see each other's casts: the first one's are read before the second asks)
        collect_packets(300)
        state.session_data.taxi_flight.vehicle
      end

    assert is_integer(a) and is_integer(b) and a != b
    assert [_] = creatures_of(ctx.zone, @bike, @middle, 1.0)
  end

  test "the rental agent stands at both ends for who has done Rush Order Patch Job, and for nobody else",
       ctx do
    agents =
      for at <- @agents,
          [%{entity: %{guid: guid}}] = creatures_of(ctx.zone, @agent, at, 1.0),
          do: guid

    assert length(creatures_of(ctx.zone, @agent, @middle, 5_000.0)) == 2

    # Her tool is on her back, as the recording has it, not in her hand (stat Sheathed).
    for unit <- creatures_of(ctx.zone, @agent, @middle, 5_000.0),
        do: refute(BezgelorWorld.Zone.Creatures.weapon_out?(unit))

    MemoryStore.save_quest(ctx.id + 1, %{id: 5130, state: 3, flags: 0, objectives: [], reset: nil})

    for {agent, at} <- Enum.zip(agents, @agents) do
      stranger = enter(ctx.zone, connection(), id: ctx.id, position: at, character: [level: 24])
      assert agent in Instance.hidden_units(ctx.zone, stranger)
      helper = enter(ctx.zone, connection(), id: ctx.id + 1, position: at, character: [level: 24])
      refute agent in Instance.hidden_units(ctx.zone, helper)

      # She offers nothing, as her row has nothing to offer.
      collect_packets(300)
      Instance.entity_interact(ctx.zone, helper, agent)
      Instance.activate_unit(ctx.zone, helper, agent, :plain)
      refute_receive {:connection_message, {:vehicle_route, _}}, 500
      for guid <- [stranger, helper], do: Instance.leave(ctx.zone, guid)
    end

    assert zone_pid(ctx.zone) == ctx.pid
  end

  @woodhaven {1260.073, -947.997, -2344.82}

  test "the Exile Hoverbike outside Woodhaven rides to Grimveil, where A Visit to the Doctor is handed in",
       ctx do
    MemoryStore.save_quest(ctx.id, %{id: 6659, state: 2, flags: 2, objectives: [], reset: nil})
    {guid, bike} = stand_by(ctx, ctx.id, @woodhaven, 60_247)
    answer(ctx.zone, guid, ask(ctx, guid, bike, 70_672), 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000

    assert %{
             splines: [%{spline_id: 20_065, speed: 30.0, cycle_ms: ms}],
             destination: %{world_id: 51, position: {x, _, z} = destination},
             vehicle: %{creature_id: 60_248, vehicle_id: 541}
           } = flight

    assert_in_delta ms, 27_000, 500
    # Physician Boravic, who takes the quest, is 16 m from there.
    assert [_] = creatures_of(ctx.zone, 30_523, destination, 20.0)
    assert_in_delta x, 1656.4, 0.1
    assert_in_delta z, -1845.3, 0.1

    # A ride, no teleport.
    refute_receive {:teleport_to, _}, 500
    {_packets, state} = TaxiFlight.start(connection_state(ctx.zone, guid), flight)
    %{ref: ref} = state.session_data.taxi_flight
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {_packets, _state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    assert {:ok, %{position: {^x, _, ^z}}} = Instance.get_entity(ctx.zone, guid)
    assert zone_pid(ctx.zone) == ctx.pid
  end

  defp stand_by(%{zone: zone}, id, {x, y, z} = at, creature_id \\ @bike) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 24],
        health: 1_000
      )

    [%{entity: %{guid: bike}}] = creatures_of(zone, creature_id, at, 1.0)
    collect_packets(300)
    {guid, bike}
  end

  # The client's key at the bike: the question's cast.
  defp ask(%{zone: zone}, guid, bike, question \\ @question) do
    Instance.activate_unit(zone, guid, bike, :cast, 7)
    <<cast_id::little-32, _::binary>> = await_spell_start(question)
    cast_id
  end

  defp answer(zone, guid, cast_id, response) do
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end

  defp ride(ctx, guid, bike) do
    answer(ctx.zone, guid, ask(ctx, guid, bike), 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    flight
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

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
end
