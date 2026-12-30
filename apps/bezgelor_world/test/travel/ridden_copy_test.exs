defmodule BezgelorWorld.Travel.RiddenCopyTest do
  @moduledoc """
  The rider of a quest vehicle with a route sits in a copy of it (`BezgelorWorld.Zone.TaxiVehicle`), a unit of the same
  creature that nobody else can board. A copy left behind would be a vehicle that looks like the parked one and gives no
  prompt (GitHub #4307, looked into for report 4737). It goes with its ride, however the ride ends, for everybody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  # The Dominion Escort Ship ("Flying South for the War", 6562): a parked vehicle whose copy stands on the pad at the start,
  # flies, and stands parked at the end.
  @quest 6562
  @ship 29_977
  @at {-2476.76, -873.854, -1969.35}
  @far {-2476.76, -873.854, -2969.0}

  setup do
    # (it stands parked at the end for long enough to be looked at)
    for {key, ms} <- [
          taxi_landing_ms: 100,
          taxi_takeoff_ms: 100,
          vehicle_route_set_down_ms: 3_000,
          vehicle_route_park_ms: 1_500
        ] do
      before = Application.get_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, ms)
      on_exit(fn -> Application.put_env(:bezgelor_world, key, before) end)
    end

    zone = start_zone(world_id: 22, instance_id: 845_000 + System.unique_integer([:positive]))
    [%{entity: %{guid: ship}}] = creatures_of(zone, @ship, @at, 1.0)
    {:ok, zone: zone, ship: ship, pid: zone_pid(zone)}
  end

  for phase <- [:start, :landing, :end], ending <- [:connection_down, :logout, :move] do
    test "#{ending} at the #{phase} of the ride takes the copy along, for everybody", ctx do
      rider = player(ctx, :rider)
      viewer = player(ctx, :viewer)
      {copy, _state} = ride(ctx, rider, unquote(phase), viewer)
      assert eventually(fn -> copy in units(viewer) end, 3_000)

      case unquote(ending) do
        :connection_down ->
          Process.unlink(rider.conn)
          Process.exit(rider.conn, :kill)

        :logout ->
          Instance.leave(ctx.zone, rider.guid)

        :move ->
          GenServer.call(ctx.pid, {:leave_for_move, rider.guid})
      end

      gone(ctx, copy, [viewer])
    end
  end

  for phase <- [:start, :landing] do
    test "a rider who dies at the #{phase} leaves no copy at its end, and is on no taxi any more",
         ctx do
      rider = player(ctx, :rider)
      viewer = player(ctx, :viewer)
      {copy, state} = ride(ctx, rider, unquote(phase))
      assert {:ok, :killed} = Instance.death_admin(ctx.zone, rider.guid, :kill)
      fly_on(state, 10)
      gone(ctx, copy, [rider, viewer])
      assert info(ctx, rider).taxi == nil
    end
  end

  test "one who comes into view on the way, and one who is away as it ends, keep no copy", ctx do
    rider = player(ctx, :rider)
    leaver = player(ctx, :leaver)
    {copy, state} = ride(ctx, rider, :way)
    assert eventually(fn -> copy in units(leaver) end, 3_000)
    comer = player(ctx, :comer, @far)
    refute copy in units(comer)

    Instance.player_moved(ctx.zone, leaver.guid, @far, nil)
    Instance.player_moved(ctx.zone, comer.guid, info_position(ctx, rider), nil)
    assert eventually(fn -> copy in units(comer) and copy not in units(leaver) end, 5_000)

    fly_on(state, 10)
    gone(ctx, copy, [rider, comer, leaver])
    Instance.player_moved(ctx.zone, leaver.guid, info_position(ctx, rider), nil)
    Process.sleep(1_200)
    refute copy in units(leaver)
  end

  test "one who goes out of the rider's view while the copy stands parked keeps none", ctx do
    rider = player(ctx, :rider)
    viewer = player(ctx, :viewer)
    {copy, _state} = ride(ctx, rider, :end, viewer)
    Instance.player_moved(ctx.zone, viewer.guid, @far, nil)
    gone(ctx, copy, [rider, viewer])
  end

  test "a second rider during the first one's start gets a ride of their own", ctx do
    first = player(ctx, :first)
    second = player(ctx, :second)
    {one, state_one} = ride(ctx, first, :start)
    {two, state_two} = ride(ctx, second, :start)
    assert one != two
    fly_on(state_one, 10)
    fly_on(state_two, 10)
    gone(ctx, one, [first, second])
    gone(ctx, two, [first, second])
  end

  test "a zone that answers the boarding too late leaves no copy and no rider stuck in one",
       ctx do
    rider = player(ctx, :rider)
    viewer = player(ctx, :viewer)
    flight = board(ctx, rider)
    state = connection_state(ctx, rider)
    :sys.suspend(ctx.pid)
    test = self()
    spawn_link(fn -> send(test, {:started, TaxiFlight.start(state, flight)}) end)
    assert_receive {:started, {_packets, state}}, 15_000
    :sys.resume(ctx.pid)
    fly_on(state, 10)
    _ = Instance.info(ctx.zone)
    Process.sleep(500)
    assert info(ctx, rider).taxi == nil
    assert units(viewer) -- [rider.guid, viewer.guid, ctx.ship] == []
  end

  # -- the ride ------------------------------------------------------------------------

  # The rider aboard: at the :start (nothing flown), on the :way (its spline under way), at the :landing (coming down
  # or about to be let off) or at the :end (off it, the copy parked, `viewer` beside it).
  defp ride(ctx, rider, phase, viewer \\ nil) do
    flight = board(ctx, rider)
    {_packets, state} = TaxiFlight.start(connection_state(ctx, rider), flight)
    legs = state.session_data.taxi_flight.legs
    %{guid: copy} = info(ctx, rider).taxi

    state =
      case phase do
        :start -> state
        :way -> fly_on(state, Enum.find_index(legs, &(&1.kind == :spline)))
        :landing -> fly_on(state, length(legs) - 1)
        :end -> arrive(ctx, rider, viewer, flight, state)
      end

    {copy, state}
  end

  defp arrive(ctx, rider, viewer, flight, state) do
    Instance.player_moved(ctx.zone, viewer.guid, flight.destination.position, nil)
    state = fly_on(state, 10)
    %{guid: copy} = info(ctx, rider).taxi
    assert eventually(fn -> copy in units(viewer) end, 2_800)
    assert eventually(fn -> info(ctx, rider).taxi == nil end, 5_000)
    state
  end

  defp board(ctx, rider) do
    Instance.board_vehicle(ctx.zone, rider.guid, ctx.ship, 3, 0)
    name = rider.name
    assert_receive {^name, {:connection_message, {:vehicle_route, flight}}}, 2_000
    flight
  end

  defp fly_on(%{session_data: %{taxi_flight: %{ref: ref}}} = state, legs) when legs > 0 do
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    fly_on(state, legs - 1)
  end

  defp fly_on(state, _legs), do: state

  defp gone(ctx, copy, players) do
    for p <- players,
        do: assert(eventually(fn -> copy not in units(p) end, 6_000), "#{p.name} keeps the copy")

    assert zone_pid(ctx.zone) == ctx.pid
  end

  # -- the players: each has a connection of its own, which keeps the units its client has --------

  defp player(ctx, name, at \\ nil) do
    id = 78_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})
    {:ok, units} = Agent.start_link(fn -> %{} end)
    test = self()
    keeper = spawn_link(fn -> keep(name, units, test) end)
    conn = connection(keeper)
    {x, y, z} = @at
    at = at || {x + 2.0, y, z}
    guid = enter(ctx.zone, conn, id: id, position: at, character: [level: 25], health: 1_000)
    Process.sleep(200)
    %{name: name, guid: guid, conn: conn, units: units}
  end

  defp keep(name, units, test) do
    receive do
      {:sent, :server_entity_create, <<guid::little-32, _::bitstring>> = data, :ok} ->
        Agent.update(units, &Map.put(&1, guid, data))

      {:sent, :server_entity_destroy, <<guid::little-32, _::bitstring>>, :ok} ->
        Agent.update(units, &Map.delete(&1, guid))

      {:sent, op, _data, verdict} when verdict != :ok ->
        send(test, {name, {:rejected, op, verdict}})

      {:sent, _op, _data, :ok} ->
        :ok

      other ->
        send(test, {name, other})
    end

    keep(name, units, test)
  end

  defp units(player), do: player.units |> Agent.get(& &1) |> Map.keys()

  defp state(ctx), do: :sys.get_state(ctx.pid)
  defp info(ctx, player), do: state(ctx).player_info[player.guid]

  defp info_position(ctx, player) do
    {:ok, %{position: position}} = Instance.get_entity(ctx.zone, player.guid)
    position
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp connection_state(%{zone: {world_id, instance_id} = zone}, rider) do
    {:ok, entity} = Instance.get_entity(zone, rider.guid)

    %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: rider.guid,
        entity: entity
      }
    }
  end
end
