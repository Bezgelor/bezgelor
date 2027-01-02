defmodule BezgelorWorld.Scripts.CannonballTest do
  @moduledoc """
  "Cannonball" (challenge 1032, Cankertube Swamp in Blighthaven): the 26 Hologram Rings stood, but most of them float over
  the Globellum or in it, and the two cannons that shoot a player there (Creature2 53718 and 53719) stood nowhere.

  A player gets into a cannon, which starts the challenge, fires it and goes through the rings
  (`BezgelorWorld.Scripts.Cannonball`).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ServerMovementControlRemove
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Zone.{Instance, VehicleSeats}

  @world 1061
  @challenge 1032
  @swamp 2889
  @dominion 53_718
  @exile 53_719
  @ring 53_722
  @globellum {2544.6, -950.0, -5423.5}
  @near_cannons {2230.0, -1080.0, -5250.0}
  @motion 70_577
  @bar 491

  setup do
    zone =
      start_zone(
        scripts: nil,
        world_id: @world,
        instance_id: 984_000 + System.unique_integer([:positive])
      )

    {:ok, zone: zone}
  end

  defp cannon(zone, creature_id) do
    [cannon] = creatures_of(zone, creature_id, @near_cannons, 300.0)
    cannon
  end

  # A player beside `unit`, with the challenge in the log. The client has both cannons, as one that walks up to them does:
  # what a creature casts goes only to those that have it.
  defp join(zone, {x, y, z}, character \\ []) do
    conn = connection()

    for id <- [@dominion, @exile] do
      %{entity: %{guid: guid}} = cannon(zone, id)
      CreatureViewers.add(guid, conn)
      on_exit(fn -> CreatureViewers.remove(guid, conn) end)
    end

    player =
      enter(zone, conn,
        id: 84_000 + System.unique_integer([:positive]),
        position: {x + 2.0, y, z},
        character: [level: 50] ++ character,
        health: 10_000_000
      )

    Instance.zone_entered(zone, player, @swamp)
    assert eventually(fn -> match?(%{unlocked: true}, record(zone, player)) end, 5_000)
    player
  end

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp record(zone, player), do: challenges(zone, player).records[@challenge]

  defp count(zone, player) do
    case challenges(zone, player).active[@challenge] do
      %{count: n} -> n
      _ -> nil
    end
  end

  defp stop_challenge(zone, player),
    do: activity(zone, {:challenge, player, :abandon, @challenge, 0})

  defp state(zone) do
    {world, instance} = zone
    :sys.get_state(Instance.via_tuple(world, instance))
  end

  defp seat(zone, player), do: state(zone).player_info[player].vehicle

  # A movement packet of a rider's that was still on its way.
  defp late_step(zone, player, {x, y, z}),
    do: Instance.player_moved(zone, player, {x + 3.0, y, z + 1.0}, {2.5, 0.0, 0.0})

  defp press(zone, player, index) do
    Instance.bar_button(zone, player, %{
      set: 0,
      index: index,
      target: 0,
      position: nil,
      client_cast_id: 1
    })
  end

  # The next ServerShowActionBar, as `{slot, set}` (set 0 hides the slot).
  defp shown_bar do
    {:ok, slot, r} =
      PacketReader.read_bits(PacketReader.new(await_packet(:server_show_action_bar)), 4)

    {:ok, set, _} = PacketReader.read_bits(r, 14)
    {slot, set}
  end

  defp rings(zone), do: creatures_of(zone, @ring, @globellum, 400.0)

  defp go_through(zone, player, ring),
    do: Instance.player_moved(zone, player, ring.entity.position, nil)

  # The bar and the shot of the cannon `creature_id`, from its seat.
  defp shoot(zone, player, creature_id) do
    %{entity: %{guid: unit, position: at, rotation: {yaw, _, _}}} = cannon(zone, creature_id)
    collect_packets_for(100)
    Instance.board_vehicle(zone, player, unit)
    # Its client gives up the player's movement, or it would ignore the seat and the way out.
    await_packet(:server_movement_control_remove)
    assert shown_bar() == {0, @bar}
    assert %{guid: ^unit} = seat(zone, player)
    late_step(zone, player, at)

    assert press(zone, player, 0) == :cast
    # Out of the seat, the movement back, then the shot.
    await_packet(:server_movement_control)
    await_spell_start([@motion], 5_000)
    assert seat(zone, player) == nil

    # The cannon did not turn to the player, who left it at its own place.
    assert {turned, _, _} = cannon(zone, creature_id).entity.rotation
    assert_in_delta turned, yaw, 0.001
  end

  test "a player is fired from the cannon, goes through the rings and wins gold", %{zone: zone} do
    player = join(zone, cannon(zone, @exile).entity.position)
    # (Walking into the area may have started it.)
    stop_challenge(zone, player)
    assert eventually(fn -> count(zone, player) == nil end, 3_000)

    shoot(zone, player, @exile)
    assert count(zone, player) == 1, "getting in did not start the challenge with one counted"

    rings = rings(zone)
    assert length(rings) >= 19
    {last, first} = rings |> Enum.take(19) |> List.pop_at(-1)

    for {ring, n} <- Enum.with_index(first, 2) do
      go_through(zone, player, ring)
      assert eventually(fn -> count(zone, player) == n end, 3_000), "ring #{n} did not count"
    end

    go_through(zone, player, last)
    assert eventually(fn -> record(zone, player).completion_count == 1 end, 5_000)
    assert count(zone, player) == nil
    assert script_errors(zone) == []
  end

  test "the Dominion's cannon fires too, and a second ride counts nothing", %{zone: zone} do
    player = join(zone, cannon(zone, @dominion).entity.position, faction_id: 166)
    stop_challenge(zone, player)
    assert eventually(fn -> count(zone, player) == nil end, 3_000)

    shoot(zone, player, @dominion)
    assert count(zone, player) == 1
    shoot(zone, player, @dominion)
    assert count(zone, player) == 1
    assert script_errors(zone) == []
  end

  test "the second button lets the player out, and the bar goes", %{zone: zone} do
    %{entity: %{guid: unit, position: at, rotation: facing}} = cannon(zone, @exile)
    player = join(zone, at)
    collect_packets_for(100)
    Instance.board_vehicle(zone, player, unit)
    assert shown_bar() == {0, @bar}

    late_step(zone, player, at)
    Instance.dismount(zone, player)
    assert shown_bar() == {0, 0}
    assert seat(zone, player) == nil
    assert %{position: ^at, rotation: ^facing} = state(zone).entities[player]
    assert press(zone, player, 0) == :none
  end

  test "the bar goes when the player leaves the zone from the seat, and the seat is free", %{
    zone: zone
  } do
    %{entity: %{guid: unit, position: {x, y, z} = at}} = cannon(zone, @exile)
    player = join(zone, at)
    collect_packets_for(100)
    Instance.board_vehicle(zone, player, unit)
    assert shown_bar() == {0, @bar}

    # What is saved is where the player got in, beside the cannon and not in it.
    beside = {x + 2.0, y, z}
    assert {:ok, %{position: ^beside}} = Instance.leave(zone, player)
    assert shown_bar() == {0, 0}
    assert (cannon(zone, @exile)[:passengers] || []) == []
  end

  # /c stuck, a recall or a summon to a place in the same world: the player stays in the zone.
  test "a teleport within the world ends the ride, and its end does not bring the player back", %{
    zone: zone
  } do
    %{entity: %{guid: unit, position: {x, y, z} = at}} = cannon(zone, @exile)
    player = join(zone, at)
    collect_packets_for(100)
    Instance.board_vehicle(zone, player, unit)
    assert shown_bar() == {0, @bar}
    %{ride: ride} = seat(zone, player)

    away = {x + 200.0, y + 5.0, z}
    Instance.player_relocated(zone, player, away, {1.0, 0.0, 0.0})
    await_packet(:server_vehicle_passenger_remove)
    await_packet(:server_movement_control)
    assert shown_bar() == {0, 0}
    assert seat(zone, player) == nil
    assert (cannon(zone, @exile)[:passengers] || []) == []
    assert %{position: ^away, rotation: {1.0, _, _}} = state(zone).entities[player]
    assert press(zone, player, 0) == :none

    # The time of the ride runs out.
    {world, instance} = zone
    over = {:vehicle_ride_over, player, unit, ride}
    send(GenServer.whereis(Instance.via_tuple(world, instance)), over)
    assert %{position: ^away} = state(zone).entities[player]
    assert script_errors(zone) == []
  end

  test "getting in ends no other challenge: the one that runs goes on", %{zone: zone} do
    player = join(zone, cannon(zone, @exile).entity.position)
    stop_challenge(zone, player)
    # Ride the Lightning, of the same type.
    assert :ok = activity(zone, {:challenge, player, :activate, 1038, 1})

    shoot(zone, player, @exile)
    assert %{1038 => _} = challenges(zone, player).active
    assert count(zone, player) == nil
    assert script_errors(zone) == []
  end

  test "only a vehicle with a bar takes its passenger's movement" do
    taken? = fn vehicle ->
      Enum.any?(
        VehicleSeats.board(vehicle, 0x4000_0001, 0x2000_0001, {1, 0}),
        &match?({:player, %ServerMovementControlRemove{}}, &1)
      )
    end

    cannon = VehicleSeats.vehicle(@exile)
    assert %{entity_type: 3, bar: @bar} = cannon
    assert taken?.(cannon)
    refute taken?.(%{cannon | bar: nil})
  end

  test "only the two cannons have a bar and a long ride" do
    assert VehicleSeats.bar(@exile) == @bar
    assert VehicleSeats.bar(@dominion) == @bar
    assert VehicleSeats.ride_ms(@exile) > VehicleSeats.ride_ms()
    # The Stinger of "Pack Your Bags" (4767).
    assert VehicleSeats.bar(20_169) == nil
    assert VehicleSeats.ride_ms(20_169) == VehicleSeats.ride_ms()
  end
end
