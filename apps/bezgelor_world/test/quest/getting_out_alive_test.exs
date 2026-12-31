defmodule BezgelorWorld.Quest.GettingOutAliveTest do
  @moduledoc """
  Getting Out Alive (4930), GitHub #2454: boarding the Stinger at Stormwing Fortress counted "Ride the Stinger
  Transport to Skywatch" (8156) at once and put the player down where they stood. As the recordings have it
  (https://www.youtube.com/watch?v=fQDqlfv93uA&t=1227, 20:27.8 to 21:20.5, and
  https://www.youtube.com/watch?v=OXIxtCkO2M4&t=296, 4:56 to 5:49), the Stinger is under way at once, flies to Skywatch,
  and is gone as it arrives: the rider drops to the ground, and the step counts then.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, TaxiFlight, Teleport}
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, Relations}

  @moduletag timeout: 60_000

  @quest 4930
  @ride 8156
  @stinger 18_515
  @stinger_at {6510.902, -783.52, -2643.771}
  # Sergeant Royce, the quest's receiver, in Skywatch.
  @receiver 12_601

  setup do
    id = 77_500 + System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)

    zone = start_zone(world_id: 51, instance_id: 835_000 + System.unique_integer([:positive]))
    [%{entity: %{guid: stinger}}] = creatures_of(zone, @stinger, @stinger_at, 1.0)
    {:ok, id: id, zone: zone, stinger: stinger}
  end

  test "the Stinger leaves at once for Skywatch, and the step waits for the end of the ride",
       ctx do
    %{id: id, zone: zone} = ctx
    guid = stand_by(ctx, id)
    flight = board(ctx, guid)

    assert %{
             splines: [%{spline_id: 4758, points: [start | _], cycle_ms: ms}],
             origin: %{position: start},
             vehicle: %{creature_id: @stinger, vehicle_id: 260, display_info: 23_984}
           } = flight

    # It starts where the Stinger stands, and takes 51.5 s on the recording.
    assert distance(start, @stinger_at) < 2.0
    assert_in_delta ms, 51_500, 700

    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)

    # No time on the pad, no climb, no turn and no descent: the spline and nothing else.
    assert [%{kind: :hold, ms: 0}, %{kind: :spline} = leg] = state.session_data.taxi_flight.legs
    refute Map.has_key?(leg, :turn)
    collect_packets(400)
    assert objectives(id) == [1, 0]
    assert quest_state(id) == 1

    state = fly(state)
    refute Map.has_key?(state.session_data, :taxi_flight)
    assert eventually(fn -> objectives(id) == [1, 1] end, 2_000), inspect(objectives(id))
    assert quest_state(id) == 2
  end

  test "it is gone as it arrives, and its rider drops to the ground of Skywatch", ctx do
    %{id: id, zone: zone} = ctx

    # (the tests' own waits are short: a vehicle that waited for its rider or stayed parked would show)
    for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
      old = Application.get_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, key, old) end)
    end

    guid = stand_by(ctx, id)
    flight = board(ctx, guid)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    collect_packets(300)
    fly(state)

    ops = 400 |> collect_packets() |> Enum.map(&elem(&1, 0))
    assert :server_vehicle_passenger_remove in ops
    assert :server_movement_control in ops
    assert :server_entity_destroy in ops

    {x, ground, z} = flight.destination.position
    assert {:ok, %{position: {^x, seat, ^z}}} = Instance.get_entity(zone, guid)
    assert_in_delta seat, -888.6, 0.1
    assert seat - ground > 3.0 and seat - ground < 4.0

    {:ok, royce} = Teleport.world_location(@receiver)
    assert distance(flight.destination.position, royce.position) < 110.0
  end

  test "the Stinger itself leaves with its rider: not in their view on the way, there for the others, and back after",
       ctx do
    %{id: id, zone: zone, stinger: stinger} = ctx
    guid = stand_by(ctx, id)
    other = stand_by(ctx, id + 1)
    flight = board(ctx, guid)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    collect_packets(200)

    assert stinger in Instance.hidden_units(zone, guid)
    refute stinger in Instance.hidden_units(zone, other)

    # A second on: the way moves the rider, which looks at the hidden units again.
    Process.sleep(1_100)
    {x, y, z} = @stinger_at
    Instance.player_moved(zone, guid, {x, y + 10.0, z}, nil)
    collect_packets(200)
    assert stinger in Instance.hidden_units(zone, guid)

    fly(state)
    assert eventually(fn -> quest_state(id) == 2 end, 2_000)
    assert eventually(fn -> stinger not in Instance.hidden_units(zone, guid) end, 2_000)

    # The client's own gate (Prerequisite 7922) shows the Stinger until the quest is handed in: it flies again.
    Instance.leave(zone, guid)
    collect_packets(200)

    guid =
      enter(zone, connection(), id: id, position: beside(), character: [level: 21], health: 1_000)

    collect_packets(300)
    assert %{splines: [%{spline_id: 4758}]} = board(ctx, guid)
  end

  test "a player who logs out on the way comes back in Skywatch, with the ride still to do",
       ctx do
    %{id: id, zone: zone, stinger: stinger} = ctx
    guid = stand_by(ctx, id)
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight = board(ctx, guid))
    state = TaxiFlight.land(state)
    assert state.session_data.entity.position == flight.destination.position

    Instance.leave(zone, guid)
    collect_packets(300)
    assert objectives(id) == [1, 0]

    guid =
      enter(zone, connection(), id: id, position: beside(), character: [level: 21], health: 1_000)

    refute stinger in Instance.hidden_units(zone, guid)
    collect_packets(300)
    assert %{splines: [%{spline_id: 4758}]} = board(ctx, guid)
  end

  test "nothing but the end of the ride counts the step" do
    assert Escorts.rides(@stinger) == [{@quest, @ride}]
    {:ok, %{objectives: [_meet, ride]}} = Info.get(@quest)
    groups = Relations.target_groups(@stinger)

    for kind <- [:activate, :interact],
        do: refute(ObjectiveRules.matches?(ride, {kind, @stinger}, groups))

    refute ObjectiveRules.location_objective?(ride)
  end

  # The client's ClientVehicleBoard on the Stinger: the flight the zone asks of the player's connection.
  defp board(%{zone: zone, stinger: stinger}, guid) do
    Instance.board_vehicle(zone, guid, stinger, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    flight
  end

  # (the empty wait, then the spline)
  defp fly(state) do
    %{ref: ref} = state.session_data.taxi_flight
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    state
  end

  # A player who has met Sergeant Kara (6949) stands by the Stinger.
  defp stand_by(%{zone: zone}, id) do
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [1, 0], reset: nil})

    guid =
      enter(zone, connection(), id: id, position: beside(), character: [level: 21], health: 1_000)

    collect_packets(300)
    guid
  end

  defp beside do
    {x, y, z} = @stinger_at
    {x + 2.0, y, z}
  end

  defp distance({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  defp objectives(id), do: saved(id)[:objectives]
  defp quest_state(id), do: saved(id)[:state]
  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}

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
