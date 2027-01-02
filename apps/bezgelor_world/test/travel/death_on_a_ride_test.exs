defmodule BezgelorWorld.Travel.DeathOnARideTest do
  @moduledoc """
  Who dies on a ride stays in the seat and is set down at its end (GitHub #4247): the client carries the body there, and Wake
  Here stands the player up there. The zone left the body where the player died, up to the whole ride away: who stood at
  the end was sent no body, and the player woke, for the zone, at the place of death.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 1, wait_until: 2]

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.Death

  @moduletag timeout: 120_000

  setup do
    for {key, value} <- [
          death_penalty: :gentle,
          death_overrides: %{countdown_ms: 0, cost: 0}
        ] do
      old = Application.get_env(:bezgelor_world, key)
      Application.put_env(:bezgelor_world, key, value)

      on_exit(fn ->
        if old,
          do: Application.put_env(:bezgelor_world, key, old),
          else: Application.delete_env(:bezgelor_world, key)
      end)
    end

    zone = start_zone(world_id: 51, instance_id: 850_000 + System.unique_integer([:positive]))
    {:ok, id: 79_000 + System.unique_integer([:positive]), zone: zone}
  end

  test "on the hoverbike to the Gas 'n' Guzzle", ctx do
    {guid, bike} = stand_by(ctx, 20_136, {4708.465, -938.52, -707.795})
    Instance.activate_unit(ctx.zone, guid, bike, :cast, 7)
    <<cast_id::little-32, _::binary>> = await_spell_start(61_176)
    for answer <- [3, 1], do: Instance.client_side_interaction(ctx.zone, guid, cast_id, answer)
    dies_on_the_way(ctx, guid)
  end

  test "on the Stinger to Tempest Refuge", ctx do
    {guid, stinger} = stand_by(ctx, 20_169, {4619.56, -846.473, -2291.065})
    Instance.board_vehicle(ctx.zone, guid, stinger, 3, 0)
    dies_on_the_way(ctx, guid)
  end

  test "the body is laid at the end when the ride's last move does not come before the seat is empty",
       ctx do
    {guid, stinger} = stand_by(ctx, 20_169, {4619.56, -846.473, -2291.065})
    Instance.board_vehicle(ctx.zone, guid, stinger, 3, 0)
    {_state, _flight} = dead_on_the_way(ctx, guid)

    # Let off 20 m over the ground.
    :ok =
      Instance.land_taxi(
        ctx.zone,
        guid,
        {4700.0, -800.0, -2200.0},
        nil,
        0,
        {4700.0, -820.0, -2200.0}
      )

    wait_until(fn -> taxi(ctx.zone, guid) == nil end, 20_000)
    assert_near(ctx.zone, guid, {4700.0, -820.0, -2200.0})
  end

  defp dead_on_the_way(%{zone: zone}, guid) do
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    state = to_the_spline(state)

    # Ten seconds on.
    state = update_in(state.session_data.taxi_flight.leg_started, &(&1 - 10_000))
    state = event(state, :tick)
    assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
    died_at = Instance.player_position(zone, guid)

    # The ride goes on, and the body with it.
    state = update_in(state.session_data.taxi_flight.leg_started, &(&1 - 5_000))
    state = event(state, :tick)
    assert_near(zone, guid, state.session_data.entity.position)
    assert distance(Instance.player_position(zone, guid), died_at) > 20.0
    assert taxi(zone, guid).position == state.session_data.entity.position
    {state, flight}
  end

  defp dies_on_the_way(%{zone: zone} = ctx, guid) do
    {state, flight} = dead_on_the_way(ctx, guid)
    state = to_the_end(state)
    refute Map.has_key?(state.session_data, :taxi_flight)
    wait_until(fn -> taxi(zone, guid) == nil end, 20_000)
    # (on the ground: the hoverbike lets its rider off 2 m above it)
    ended_at = flight.destination.position
    assert_near(zone, guid, ended_at)

    Instance.resurrect(zone, guid, Death.flag(:wake_here))

    wait_until(fn ->
      match?({:ok, %{health: health}} when health > 0, Instance.get_entity(zone, guid))
    end)

    assert_near(zone, guid, ended_at)
  end

  defp taxi(zone, guid), do: :sys.get_state(zone_pid(zone), 15_000).player_info[guid].taxi

  defp to_the_spline(state) do
    if match?([%{kind: :spline} | _], state.session_data.taxi_flight.legs),
      do: state,
      else: state |> event(:leg_end) |> to_the_spline()
  end

  defp to_the_end(%{session_data: %{taxi_flight: _}} = state),
    do: state |> event(:leg_end) |> to_the_end()

  defp to_the_end(state), do: state

  defp event(state, event) do
    {_packets, state} =
      TaxiFlight.handle({:taxi_flight, state.session_data.taxi_flight.ref, event}, state)

    state
  end

  defp assert_near(zone, guid, at),
    do: assert(distance(Instance.player_position(zone, guid), at) < 0.1)

  defp distance({a, b, c}, {x, y, z}), do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  defp stand_by(%{zone: zone, id: id}, creature_id, {x, y, z} = at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 24],
        health: 1_000
      )

    [%{entity: %{guid: unit}}] = creatures_of(zone, creature_id, at, 1.0)
    collect_packets(300)
    {guid, unit}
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
