defmodule BezgelorWorld.Zone.TaxiVehicleTest do
  @moduledoc """
  The taxi vehicle of a flight-path taxi flight in a zone instance
  (`BezgelorWorld.Zone.TaxiVehicle`): boarding (the taxi appears, the player
  sits in its passenger seat and gets the passenger spell), the flight moving
  both, the landing, what other players see, and a passenger who leaves the
  zone mid-flight. Every packet sent to either player is checked against the
  client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter, TaxiFlight}
  alias BezgelorWorld.Taxi
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, TaxiVehicle}

  alias BezgelorProtocol.Packets.World.{
    Server089B,
    ServerEntityCommand,
    ServerEntityCreate,
    ServerEntityDeathState,
    ServerEntityStandState,
    ServerMovementControl,
    ServerTaxiLanding,
    ServerUnitInUse,
    ServerVehiclePassengerAdd,
    ServerVehiclePassengerRemove
  }

  @rider EntityId.player(91)
  @watcher EntityId.player(92)
  @pos {1000.0, 10.0, 1000.0}
  @landing {1200.0, 12.0, 900.0}
  @passenger_spell 72257

  setup do
    world_id = 951_000 + System.unique_integer([:positive])

    {:ok, _zone_pid} =
      InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    # The world taxi (taxi_vehicles.json default): Creature2 37280, UnitVehicle 335.
    vehicle = Taxi.vehicle(world_id)
    {:ok, zone: {world_id, 1}, vehicle: vehicle}
  end

  # A fake connection: every packet sent to it is reported (with the client's
  # verdict) as {:sent, tag, opcode, data, verdict}.
  defp connection(tag) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} ->
            send(
              test,
              {:sent, tag, opcode, data,
               if(ClientOracle.available?(), do: ClientOracle.accepts?(opcode, data), else: :ok)}
            )

          _ ->
            :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp enter(zone, conn, guid, id) do
    player = %Entity{
      guid: guid,
      type: :player,
      name: "P#{id}",
      level: 3,
      position: @pos,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }

    character = %{id: id, name: "P#{id}", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter(zone, player, character, conn)
  end

  defp collect_until(tag, match?, timeout \\ 6_000)

  defp collect_until(tag, opcode, timeout) when is_atom(opcode),
    do: collect_until(tag, &match?({^opcode, _}, &1), timeout)

  defp collect_until(tag, match?, timeout) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"

        if match?.({op, data}),
          do: [{op, data}],
          else: [{op, data} | collect_until(tag, match?, timeout)]
    after
      timeout -> flunk("#{tag}: the expected packet didn't come within #{timeout} ms")
    end
  end

  defp collect_for(tag, ms) do
    receive do
      {:sent, ^tag, op, data, verdict} ->
        assert verdict == :ok, "#{op} rejected by the client: #{inspect(verdict)}"
        [{op, data} | collect_for(tag, ms)]
    after
      ms -> []
    end
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))

  defp info(zone, guid) do
    {world_id, instance_id} = zone
    GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]
  end

  # The unit and entity type of a ServerEntityCreate.
  defp created({:server_entity_create, <<guid::little-32, rest::bitstring>>}) do
    {:ok, type, _} = PacketReader.read_bits(PacketReader.new(rest), 6)
    {guid, type}
  end

  defp created(_packet), do: nil

  # The rider's own entity command: SetPlatform, last of the boarding packets.
  defp rider_command?(packet),
    do: match?({:server_entity_command, <<@rider::little-32, _::binary>>}, packet)

  # Board: the packets to the rider up to its platform command.
  defp board(zone, vehicle) do
    assert {:ok, taxi} = Instance.board_taxi(zone, @rider, vehicle)
    {taxi, collect_until(:rider, &rider_command?/1)}
  end

  test "Taxi.vehicle: the world taxi from the data and its creature" do
    assert %{
             creature_id: 37280,
             vehicle_id: 335,
             display_info: 27805,
             faction: 219,
             passenger_spell4_id: 72257
           } =
             Taxi.vehicle(51)

    # Halon Ring's own taxi creature (same vehicle and display).
    assert %{creature_id: 46580, vehicle_id: 335, display_info: 27805} = Taxi.vehicle(1068)
  end

  test "boarding: the taxi appears at the player, who sits in its passenger seat", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 91)
    enter(zone, watcher, @watcher, 92)
    collect_for(:rider, 300)
    collect_for(:watcher, 300)

    {taxi, sent} = board(zone, vehicle)

    # An EntityType 9 (Taxi) unit, then NexusForever's PassengerAdd for a
    # passenger: no movement control, no faction change.
    assert {taxi, 9} in Enum.map(sent, &created/1)

    assert Enum.take(ops(sent), -5) == [
             :server_path_scientist_unit_scan_parameters,
             :server_interaction_change,
             :server089b,
             :server_vehicle_passenger_add,
             :server_entity_command
           ]

    assert {:server089b,
            encode(%Server089B{self: @rider, vehicle: taxi, seat_type: 1, seat_position: 0})} in sent

    refute :server_movement_control in ops(sent)
    refute :server_entity_faction in ops(sent)

    assert %{guid: ^taxi, passenger: @rider, creature_id: 37280, vehicle_id: 335, position: @pos} =
             info(zone, @rider).taxi

    # The passenger spell lasts for the ride.
    collect_for(:rider, 300)
    assert Enum.any?(Map.values(info(zone, @rider).auras), &(&1.spell4_id == @passenger_spell))

    # The watcher sees the taxi and its passenger, not the passenger-only packets.
    seen = collect_until(:watcher, &rider_command?/1)
    assert {taxi, 9} in Enum.map(seen, &created/1)

    assert {:server_vehicle_passenger_add,
            encode(%ServerVehiclePassengerAdd{
              self: taxi,
              seat_type: 1,
              seat_position: 0,
              unit_id: @rider
            })} in seen

    refute :server089b in ops(seen)

    # A second boarding while on the taxi is refused.
    assert :error = Instance.board_taxi(zone, @rider, vehicle)
  end

  test "the flight moves the taxi and the player; the landing removes it", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 91)
    enter(zone, watcher, @watcher, 92)
    {taxi, _} = board(zone, vehicle)
    collect_for(:rider, 300)
    collect_until(:watcher, &rider_command?/1)

    # The flight (BezgelorProtocol.TaxiFlight) reports the passenger's position.
    Instance.player_moved(zone, @rider, {1100.0, 40.0, 950.0}, nil)
    assert %{position: {1100.0, 40.0, 950.0}} = info(zone, @rider).taxi
    {:ok, entity} = Instance.get_entity(zone, @rider)
    assert entity.position == {1100.0, 40.0, 950.0}

    # (Long enough a landing to look at the taxi while it lands.)
    Application.put_env(:bezgelor_world, :taxi_landing_ms, 1_500)
    on_exit(fn -> Application.put_env(:bezgelor_world, :taxi_landing_ms, 60) end)
    :ok = Instance.land_taxi(zone, @rider, @landing, {1.0, 0.0, 0.0})

    # The goodbye line while still seated, and the landing (StandState
    # State1 -> State0 plays the model's AP_State1_State0).
    touchdown = collect_until(:rider, :server_entity_stand_state)

    assert Enum.filter(ops(touchdown), &(&1 in landing_ops())) == [
             :server_taxi_landing,
             :server_entity_stand_state
           ]

    assert {:server_entity_stand_state,
            encode(%ServerEntityStandState{unit_id: taxi, stand_state: 3})} in touchdown

    assert %{guid: ^taxi, landing: %{position: @landing}} = info(zone, @rider).taxi

    # Landing again while landing does nothing.
    :ok = Instance.land_taxi(zone, @rider, @landing, nil)

    # Once it has landed: the player off the platform at the destination
    # before anything else (Zone.Vehicles), out of its seat, the taxi's exit,
    # control back; then the taxi goes, nobody standing on it.
    sent = collect_until(:rider, &destroy_of?(&1, taxi))

    assert Enum.filter(ops(sent), &(&1 in landing_ops())) == [
             :server_entity_command,
             :server_vehicle_passenger_remove,
             :server_entity_death_state,
             :server_movement_control,
             :server_entity_destroy
           ]

    off =
      encode(%ServerEntityCommand{
        guid: @rider,
        time: 0,
        server_controlled: true,
        commands: TaxiFlight.off_vehicle_commands(@landing, {1.0, 0.0, 0.0})
      })

    {:server_entity_command, sent_off} = Enum.find(sent, &rider_command?/1)
    # (All but the time, the 32 bits after the unit id.)
    assert binary_part(sent_off, 8, byte_size(sent_off) - 8) ==
             binary_part(off, 8, byte_size(off) - 8)

    assert {:server_entity_death_state,
            encode(%ServerEntityDeathState{unit_id: taxi, dead: true})} in sent

    assert {:server_movement_control,
            encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: @rider})} in sent

    assert info(zone, @rider).taxi == nil
    refute :server_taxi_landing in ops(sent)

    refute Enum.any?(
             Map.values(info(zone, @rider).auras || %{}),
             &(&1.spell4_id == @passenger_spell)
           )

    # The watcher: the same, without the passenger-only packets (after the
    # takeoff's StandState, still unread).
    seen = collect_until(:watcher, &destroy_of?(&1, taxi))

    assert Enum.filter(ops(seen), &(&1 in landing_ops())) == [
             :server_entity_stand_state,
             :server_entity_stand_state,
             :server_entity_command,
             :server_vehicle_passenger_remove,
             :server_entity_death_state,
             :server_entity_destroy
           ]

    assert {:server_vehicle_passenger_remove,
            encode(%ServerVehiclePassengerRemove{self: taxi, passenger: @rider})} in seen

    # Landing after it has gone does nothing.
    :ok = Instance.land_taxi(zone, @rider, @landing, nil)
    refute :server_entity_destroy in ops(collect_for(:rider, 300))
  end

  test "a quest vehicle shows its creature's level, a taxi the placeholder", %{vehicle: vehicle} do
    player = %{guid: @rider, position: @pos, rotation: {0.0, 0.0, 0.0}}
    # "On to Sylvan Glade": the Caravan Kurg is of level 9 on the recording.
    kurg = %{creature_id: 34_531, vehicle_id: 420, kind: :quest_vehicle}

    for {vehicle, level} <- [{kurg, 9}, {vehicle, 3}] do
      {_taxi, [{:all, %ServerEntityCreate{stats: stats}} | _]} = TaxiVehicle.board(player, vehicle, 0x6000_0001)
      assert {10, 0, level} in stats
    end
  end

  # The Fire Suppressor of "Firefighting" (#1296) pulsed and offered "Embark" to its own rider all the way.
  test "a quest vehicle with its rider aboard is in use, for everyone and for who comes later", %{
    vehicle: vehicle
  } do
    player = %{guid: @rider, position: @pos, rotation: {0.0, 0.0, 0.0}}
    suppressor = %{creature_id: 30_875, vehicle_id: 397, kind: :quest_vehicle}
    in_use = %ServerUnitInUse{unit_id: 0x6000_0001, in_use: true}

    {taxi, outbound} = TaxiVehicle.board(player, suppressor, 0x6000_0001)
    assert {:all, in_use} in outbound
    assert in_use in TaxiVehicle.introduce(taxi)

    # A flight-path taxi is nothing to get into: it needs no such word.
    {taxi, outbound} = TaxiVehicle.board(player, vehicle, 0x6000_0001)
    refute {:all, in_use} in outbound
    refute in_use in TaxiVehicle.introduce(taxi)
  end

  test "the taxi's stand state: created on the ground, takes off, seen flying or landed", %{
    vehicle: vehicle
  } do
    player = %{guid: @rider, position: @pos, rotation: {0.0, 0.0, 0.0}}
    {taxi, outbound} = TaxiVehicle.board(player, vehicle, 0x6000_0001)

    # Created in State0 (on the ground), then State1 after the passenger sits:
    # the model's AP_State0_State1, its takeoff.
    [{:all, %ServerEntityCreate{stats: stats}} | _] = outbound
    assert {12, 2, 3} in stats

    assert List.last(outbound) ==
             {:all, %ServerEntityStandState{unit_id: taxi.guid, stand_state: 4}}

    # A later viewer: flying, still flying as it starts down (the goodbye
    # only), on the ground once it lands.
    [%ServerEntityCreate{stats: flying} | _] = TaxiVehicle.introduce(taxi)
    assert {12, 2, 4} in flying

    {coming_down, [{:player, %ServerTaxiLanding{}}]} = TaxiVehicle.touchdown(taxi, @landing, nil)
    [%ServerEntityCreate{stats: descending} | _] = TaxiVehicle.introduce(coming_down)
    assert {12, 2, 4} in descending

    {landed, [{:all, %ServerEntityStandState{stand_state: 3}}]} = TaxiVehicle.set_down(coming_down)
    [%ServerEntityCreate{stats: on_ground} | _] = TaxiVehicle.introduce(landed)
    assert {12, 2, 3} in on_ground
  end

  test "the landing's waits: the landing ends at the touchdown, then the passenger gets off" do
    # (Test config: a 60 ms landing.)
    assert TaxiVehicle.landing_waits(1_000) == {940, 1_000}
    # A descent shorter than the landing: the landing at once, off after it.
    assert TaxiVehicle.landing_waits(20) == {0, 60}
    assert TaxiVehicle.landing_waits(0) == {0, 60}
  end

  test "boarding on a pad: the taxi appears there, facing the departure", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    collect_for(:rider, 300)
    pad = {1010.0, 9.5, 1004.0}

    assert {:ok, taxi} =
             Instance.board_taxi(zone, @rider, vehicle, %{position: pad, rotation: {2.0, 0.0, 0.0}})

    sent = collect_until(:rider, &rider_command?/1)
    assert {taxi, 9} in Enum.map(sent, &created/1)
    assert %{guid: ^taxi, position: ^pad, rotation: {2.0, 0.0, 0.0}} = info(zone, @rider).taxi
  end

  test "a descent: the goodbye as it starts, the landing during it, then off", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    {taxi, _} = board(zone, vehicle)
    collect_for(:rider, 300)

    :ok = Instance.land_taxi(zone, @rider, @landing, nil, 400)
    started = System.monotonic_time(:millisecond)
    goodbye = collect_until(:rider, :server_taxi_landing)
    refute :server_entity_stand_state in ops(goodbye)

    collect_until(:rider, :server_entity_stand_state)
    # The 60 ms landing ends at the touchdown, 400 ms in.
    assert System.monotonic_time(:millisecond) - started >= 300
    sent = collect_until(:rider, &destroy_of?(&1, taxi))

    assert Enum.filter(ops(sent), &(&1 in landing_ops())) == [
             :server_entity_command,
             :server_vehicle_passenger_remove,
             :server_entity_death_state,
             :server_movement_control,
             :server_entity_destroy
           ]
  end

  defp landing_ops,
    do: [
      :server_taxi_landing,
      :server_entity_stand_state,
      :server_entity_command,
      :server_vehicle_passenger_remove,
      :server_entity_death_state,
      :server_movement_control,
      :server_entity_destroy
    ]

  defp destroy_of?({:server_entity_destroy, <<guid::little-32, _::bitstring>>}, unit),
    do: guid == unit

  defp destroy_of?(_packet, _unit), do: false

  test "a player arriving mid-flight sees the taxi with its passenger", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    {taxi, _} = board(zone, vehicle)

    watcher = connection(:watcher)
    enter(zone, watcher, @watcher, 92)
    seen = collect_until(:watcher, &rider_command?/1)
    creates = seen |> Enum.map(&created/1) |> Enum.reject(&is_nil/1)
    assert {@rider, 20} in creates
    assert {taxi, 9} in creates
  end

  test "a passenger leaving the zone mid-flight takes the taxi away", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    watcher = connection(:watcher)
    enter(zone, rider, @rider, 91)
    enter(zone, watcher, @watcher, 92)
    {taxi, _} = board(zone, vehicle)
    collect_until(:watcher, &rider_command?/1)

    Instance.leave(zone, @rider)

    seen =
      collect_until(
        :watcher,
        &match?({:server_entity_destroy, <<^taxi::little-32, _::binary>>}, &1)
      )

    assert {:server_vehicle_passenger_remove,
            encode(%ServerVehiclePassengerRemove{self: taxi, passenger: @rider})} in seen
  end

  test "a mounted player leaves its mount to board", %{zone: zone, vehicle: vehicle} do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    # Equivar (Spell4 2823): 1.5 s cast, then the mount.
    Instance.cast_spell(zone, @rider, %{spell4_id: 2823})
    # (Up to the mount's platform command, then the riding spells.)
    collect_until(:rider, &rider_command?/1)
    collect_for(:rider, 500)
    mount = info(zone, @rider).mount.guid

    # Two commands to the rider: off the mount (`Mounts.dismount/2`), then onto the taxi.
    # `board/2` stops at the first, so the second is collected after it.
    {taxi, getting_off} = board(zone, vehicle)
    sent = getting_off ++ collect_until(:rider, &rider_command?/1)
    assert info(zone, @rider).mount == nil

    # In this order: the rider's own client gets off, leaves the mount's seat, the mount
    # goes, and only then the taxi appears and the rider is put on it.
    off = Enum.find_index(sent, &rider_command?/1)

    removed =
      Enum.find_index(
        sent,
        &(&1 ==
            {:server_vehicle_passenger_remove,
             encode(%ServerVehiclePassengerRemove{self: mount, passenger: @rider})})
      )

    gone = Enum.find_index(sent, &destroy_of?(&1, mount))
    appears = Enum.find_index(sent, &(created(&1) == {taxi, 9}))
    onto = length(sent) - 1

    assert Enum.all?([off, removed, gone, appears], &is_integer/1),
           "off #{inspect(off)}, removed #{inspect(removed)}, mount gone #{inspect(gone)}, " <>
             "taxi #{inspect(appears)}: #{inspect(ops(sent))}"

    assert off < removed and removed < gone and gone < appears and appears < onto
  end

  # The flight took movement control from the client (TaxiFlight.start/2's
  # ServerMovementControlRemove, sent before these). Control handed back to the
  # rider's own unit as the mount goes would make its client move that unit itself
  # and ignore the server's SetPlatform onto the taxi: the taxi flies off empty with
  # the camera, and the client puts the rider back where it stood when it lands.
  test "a mounted player boarding is not given its own unit to move", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    Instance.cast_spell(zone, @rider, %{spell4_id: 2823})
    collect_until(:rider, &rider_command?/1)
    collect_for(:rider, 500)

    {_taxi, getting_off} = board(zone, vehicle)
    sent = getting_off ++ collect_until(:rider, &rider_command?/1)

    own_control =
      {:server_movement_control,
       encode(%ServerMovementControl{ticket: 1, immediate: true, unit_id: @rider})}

    refute own_control in sent, "control went back to the rider: #{inspect(ops(sent))}"
  end

  # The flight's ServerMovementControlRemove reached the mount, the unit the client moved
  # then (it clears the "control granted" flag of its controlled unit only, WildStar64
  # 0x14057a790). The mount's destroy makes the rider's own unit the controlled one again
  # (0x1403d965e) with that flag still set from before the ride, and the client's check
  # after each server command (0x1405b9140) then takes control of it by itself: the rider
  # stays where it was, ignores the landing, and reports the start once it lands (vm1
  # 2026-12-06 15:45:50, unit 536870970, 1666 m back to the Thayd pad). A second
  # ServerMovementControlRemove, now for the rider's own unit, between the mount's
  # destroy and the taxi's SetPlatform clears it.
  test "a mounted player boarding has control taken again once the mount is gone", %{
    zone: zone,
    vehicle: vehicle
  } do
    rider = connection(:rider)
    enter(zone, rider, @rider, 91)
    Instance.cast_spell(zone, @rider, %{spell4_id: 2823})
    collect_until(:rider, &rider_command?/1)
    collect_for(:rider, 500)
    mount = info(zone, @rider).mount.guid

    {_taxi, getting_off} = board(zone, vehicle)
    sent = getting_off ++ collect_until(:rider, &rider_command?/1)

    gone = Enum.find_index(sent, &destroy_of?(&1, mount))
    taken = Enum.find_index(sent, &match?({:server_movement_control_remove, _}, &1))
    onto = length(sent) - 1

    assert is_integer(gone) and is_integer(taken),
           "mount gone #{inspect(gone)}, control taken #{inspect(taken)}: #{inspect(ops(sent))}"

    assert gone < taken and taken < onto
  end
end
