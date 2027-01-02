defmodule BezgelorWorld.Quest.OnToSylvanGladeTest do
  @moduledoc """
  On to Sylvan Glade (7006), GitHub #3740: talking to the Kurg Caravan Dealer counted "Talk to the Kurg Caravan
  Dealer" (12987) and gave no ride, and the Caravan Kurg could not be used. As the recording of the retail quest
  (https://www.youtube.com/watch?v=2usHgeVfuPU, 0:42 to 1:53) has it, the talk opens a yes/no window, and the yes
  counts the step and is the ride.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.{Connection, PositionSave, TaxiFlight}
  alias BezgelorWorld.Quest.{ClientActivation, MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.OnToSylvanGlade
  alias BezgelorWorld.VehicleRoutes
  alias BezgelorWorld.Zone.VehicleSeats

  @moduletag timeout: 60_000

  @quest 7006
  @dealer 35_625
  @ridden_kurg 34_531
  # The way back from Ravenok Racer (`BezgelorWorld.Scripts.RavenokRacer`).
  @rios_ravenok 33_559
  @kurg 34_038
  @question 56_766
  @dealer_at {2172.544, -922.212, -1988.121}
  @kurg_at {2175.351, -921.6198, -1993.167}
  @sylvan_glade 300

  setup do
    id = 77_000 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [{:map, [51], OnToSylvanGlade, nil}]
      )

    [%{entity: %{guid: dealer}}] = creatures_of(zone, @dealer, @dealer_at, 1.0)
    {:ok, id: id, zone: zone, dealer: dealer}
  end

  test "one Kurg stands behind the dealer, and it is not one to ride", %{zone: zone} do
    assert [kurg] = creatures_of(zone, @kurg, @kurg_at, 1.0)
    refute VehicleSeats.vehicle_spawn?(kurg.spawn_def)
    assert creatures_of(zone, @ridden_kurg, @kurg_at, 50.0) == []
  end

  test "the talk asks and counts nothing; the yes counts the step and starts the ride", ctx do
    %{id: id, zone: zone} = ctx
    guid = stand_by(ctx, id, [0, 0])

    cast_id = ask(ctx, guid)
    assert_action(zone, {:say, _, {:text_id, 426_490}})
    assert objectives(id) == [0, 0]
    refute_received {:connection_message, {:vehicle_route, _}}

    answer(zone, guid, cast_id, 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    assert eventually(fn -> objectives(id) == [1, 0] end, 2_000), inspect(objectives(id))

    assert %{
             taken_in_air: true,
             splines: [%{spline_id: 10_473, speed: 15.0, points: [start | _], cycle_ms: ms}],
             origin: %{position: start},
             vehicle: %{
               creature_id: @ridden_kurg,
               vehicle_id: 420,
               # a Kurg's look and faction, not the dealer's
               display_info: 21_763,
               faction: 219,
               park_ms: 0,
               set_down_ms: 0
             }
           } = flight

    # 63 s on the recording.
    assert_in_delta ms, 63_000, 700
    assert script_errors(zone) == []
  end

  test "a no leaves the step open, and the dealer asks again", %{id: id, zone: zone} = ctx do
    guid = stand_by(ctx, id, [0, 0])
    answer(zone, guid, ask(ctx, guid), 0)
    refute_receive {:connection_message, {:vehicle_route, _}}, 700
    assert objectives(id) == [0, 0]

    answer(zone, guid, ask(ctx, guid), 1)
    assert_receive {:connection_message, {:vehicle_route, _}}, 2_000
  end

  test "talking again while the window is open opens no second one",
       %{id: id, zone: zone} = ctx do
    guid = stand_by(ctx, id, [0, 0])
    ask(ctx, guid)
    collect_packets(300)
    Instance.entity_interact(zone, guid, ctx.dealer)
    refute :server_spell_start in ops(700)
  end

  # Players of the reports (1, 0): the client offers the talk only while its step is open.
  test "a player whose talk was counted without a ride has the step open again and can ride",
       %{id: id, zone: zone} = ctx do
    assert ClientActivation.dialog(@dealer, %{@quest => {1, [0, 0]}}) == [talk_to: @quest]
    assert ClientActivation.dialog(@dealer, %{@quest => {1, [1, 0]}}) == []

    # As their log is loaded; one who has reached the glade keeps the step done.
    for {saved, state, loaded} <- [{[1, 0], 1, [0, 0]}, {[1, 1], 2, [1, 1]}] do
      log = QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: saved, reset: nil}])
      assert log.quests[@quest].objectives == loaded
    end

    guid = stand_by(ctx, id, [1, 0])
    answer(zone, guid, ask(ctx, guid), 1)
    assert_receive {:connection_message, {:vehicle_route, _}}, 2_000
  end

  test "the script is bound to the world of Hijunga Village" do
    assert List.keymember?(Registry.lookup(:map, 51), OnToSylvanGlade, 0)
  end

  test "without the quest the dealer asks nothing", %{id: id, zone: zone} = ctx do
    guid = enter(zone, connection(), id: id, position: beside(), character: [level: 10])
    collect_packets(300)
    Instance.entity_interact(zone, guid, ctx.dealer)
    refute :server_spell_start in ops(700)
  end

  test "two players at the dealer each get a Kurg of their own", %{id: id, zone: zone} = ctx do
    one = stand_by(ctx, id, [0, 0])
    two = stand_by(ctx, id + 1, [0, 0])

    taxis =
      for guid <- [one, two] do
        answer(zone, guid, ask(ctx, guid), 1)
        assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
        {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
        # (both see each other's casts: the first one's are read before the second asks)
        collect_packets(300)
        state.session_data.taxi_flight.vehicle
      end

    assert [a, b] = taxis
    assert is_integer(a) and is_integer(b) and a != b
    assert [_] = creatures_of(zone, @kurg, @kurg_at, 1.0)
  end

  test "entering Sylvan Glade on the way does the step; at the end the Kurg goes and its rider drops",
       ctx do
    %{id: id, zone: zone} = ctx
    pid = zone_pid(zone)

    # (the tests' own waits are short: a vehicle that waited for its rider or stayed parked would show)
    for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
      old = Application.get_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, key, old) end)
    end

    guid = stand_by(ctx, id, [0, 0])
    answer(zone, guid, ask(ctx, guid), 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)

    # No time on the spot, no way to the route, no turn at the end: the spline and nothing else.
    assert [%{kind: :hold, ms: 0}, %{kind: :spline} = leg] = state.session_data.taxi_flight.legs
    refute Map.has_key?(leg, :turn)
    collect_packets(300)

    Instance.zone_entered(zone, guid, @sylvan_glade)
    assert eventually(fn -> objectives(id) == [1, 1] end, 2_000), inspect(objectives(id))
    collect_packets(200)

    # (the empty wait, then the spline)
    %{ref: ref} = state.session_data.taxi_flight
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    refute Map.has_key?(state.session_data, :taxi_flight)

    ops = ops(400)
    assert :server_vehicle_passenger_remove in ops
    assert :server_movement_control in ops
    assert :server_entity_destroy in ops

    {x, y, z} = flight.destination.position
    assert {:ok, %{position: {^x, seat, ^z}}} = Instance.get_entity(zone, guid)
    assert seat - y == 4.0

    # Logged out before the feet are down, the rider is stored on the ground.
    falling = %{state.session_data.entity | position: {x, seat - 0.5, z}}
    now = System.monotonic_time(:millisecond)
    assert PositionSave.place(state.session_data, falling, now).position == {x, y, z}
    assert zone_pid(zone) == pid
  end

  test "a player who logs out on the way comes back at the end of the road",
       %{id: id, zone: zone} = ctx do
    guid = stand_by(ctx, id, [0, 0])
    answer(zone, guid, ask(ctx, guid), 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    state = TaxiFlight.land(state)
    assert state.session_data.entity.position == flight.destination.position

    # Back in the world there, the step is done.
    Instance.leave(zone, guid)
    collect_packets(300)
    at = flight.destination.position
    guid = enter(zone, connection(), id: id, position: at, character: [level: 10])
    Instance.player_moved(zone, guid, at, nil)
    assert eventually(fn -> match?([_, 1], objectives(id)) end, 3_000), inspect(objectives(id))
    assert MemoryStore.dump(id).quests[@quest].state == 2
  end

  # No spawn capture has them; the recording has one at 1:05 and one at 1:22 of the ride.
  test "the villagers cheer by the road for who saved Hijunga (7002 and 7003), and for nobody else",
       ctx do
    %{id: id, zone: zone} = ctx

    villagers =
      for c <- [57_177, 57_178],
          v <- creatures_of(zone, c, {2430.0, -930.0, -2050.0}, 300.0),
          do: v.entity.guid

    assert length(villagers) == 5

    guid = enter(zone, connection(), id: id, position: beside(), character: [level: 10])
    assert MapSet.subset?(MapSet.new(villagers), Instance.hidden_units(zone, guid))

    for q <- [7002, 7003],
        do:
          MemoryStore.save_quest(id + 1, %{id: q, state: 3, flags: 0, objectives: [], reset: nil})

    hero = enter(zone, connection(), id: id + 1, position: beside(), character: [level: 10])
    assert MapSet.disjoint?(MapSet.new(villagers), Instance.hidden_units(zone, hero))
  end

  test "only a route that says so goes as recorded: the others wait, turn and park as before" do
    {:ok, wigwalli} = Store.get_vehicle_route(51_507)
    flight = %{splines: [], vehicle: %{}}
    assert VehicleRoutes.as_recorded(flight, wigwalli) == flight

    # (18515: the Stinger of "Getting Out Alive", GettingOutAliveTest; 25119 and 25120: "Priorities", LoanedVehicleRidesTest;
    # 54751 and 60248: the hoverbikes a question starts, QuestionHoverbikesTest; the platforms: BioDomeToursTest)
    platforms = [45_469, 45_642, 45_649, 45_650]
    others = [18_515, 25_119, 25_120, @rios_ravenok, @ridden_kurg, 54_751, 60_248]
    as_recorded = for %{from_start: true, creature_id: c} <- Store.list(:vehicle_routes), do: c
    assert Enum.sort(as_recorded) == Enum.sort(others ++ platforms)
  end

  defp stand_by(%{zone: zone}, id, objectives) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    guid =
      enter(zone, connection(), id: id, position: beside(), character: [level: 10], health: 1_000)

    collect_packets(300)
    guid
  end

  defp beside do
    {x, y, z} = @dealer_at
    {x + 2.0, y, z}
  end

  # The talk: the dealer's line, and the window's cast id.
  defp ask(%{zone: zone, dealer: dealer}, guid) do
    Instance.entity_interact(zone, guid, dealer)
    <<cast_id::little-32, _::binary>> = await_spell_start(@question)
    cast_id
  end

  defp answer(zone, guid, cast_id, response) do
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp ops(ms), do: ms |> collect_packets() |> Enum.map(&elem(&1, 0))

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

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
