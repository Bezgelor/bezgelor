defmodule BezgelorWorld.Travel.LiftRiderTest do
  @moduledoc """
  A player riding a lift (`BezgelorWorld.Zone.Lifts`) sends SetPlatform(lift) and positions relative
  to it. Through the real handler (the test process is the connection): the zone keeps the world
  position, the movement check does not reject the ride, and a platform that is no lift is left alone.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorProtocol.Handler.{CharacterSelectHandler, EntityCommandHandler, WorldEntryHandler}
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, Lifts, Platforms}

  @world 625
  @start {10.0, 20.0, 30.0}
  @lift_guid 0x4000_0F77
  @other_unit 0x4000_0F78
  @platform_guid 0x4000_0F79

  setup do
    {:ok, account} =
      Accounts.create_account("lift#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{
            name: "LiftRealm",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    {x, y, z} = @start

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Lifttester#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: @world,
        world_zone_id: 0,
        location_x: x,
        location_y: y,
        location_z: z
      })

    on_exit(fn -> InstanceSupervisor.stop_instance(@world, 1) end)

    state = %Connection{
      connection_type: :world,
      state: :authenticated,
      buffer: <<>>,
      session_data: %{account_id: account.id}
    }

    {:reply_multi_world_encrypted, _, state} =
      CharacterSelectHandler.handle(<<character.id::little-64>>, state)

    {:reply_multi_world_encrypted, _, state} = WorldEntryHandler.handle(<<>>, state)

    # A lift in the zone (the pit lift's record, standing at the start).
    {:ok, lift} = Lifts.build(@lift_guid, hd(Lifts.for_world(990)))
    lift = %{lift | bottom: @start, top: {x, y + 30.0, z}, yaw: 0.0}

    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(@world, 1)),
      &Map.put(&1, :lifts, %{@lift_guid => lift})
    )

    {:ok, state: state}
  end

  defp packet(commands) do
    writer =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_uint32(length(commands))

    commands
    |> Enum.reduce(writer, fn
      {:platform, id}, w ->
        w |> PacketWriter.write_bits(1, 5) |> PacketWriter.write_uint32(id)

      {:position, {x, y, z}}, w ->
        w
        |> PacketWriter.write_bits(2, 5)
        |> PacketWriter.write_vector3({x, y, z})
        |> PacketWriter.write_bits(0, 1)
    end)
    |> PacketWriter.to_binary()
  end

  defp send_packet(state, commands) do
    {:ok, state} = EntityCommandHandler.handle(packet(commands), state)
    state
  end

  defp zone_position(state) do
    {:ok, entity} = Instance.get_entity({@world, 1}, state.session_data.entity_guid)
    entity.position
  end

  test "a rider's relative position is the lift's place plus the offset; stepping off gives the world back",
       %{state: state} do
    state = send_packet(state, [{:platform, @lift_guid}, {:position, {1.0, 0.5, 0.0}}])
    {x, y, z} = zone_position(state)
    {sx, sy, sz} = @start
    # The lift's yaw is 0: the offset is added as it is.
    assert_in_delta x, sx + 1.0, 1.0e-3
    assert_in_delta y, sy + 0.5, 1.0e-3
    assert_in_delta z, sz, 1.0e-3

    # Off: SetPlatform 0 and a world position.
    state = send_packet(state, [{:platform, 0}, {:position, {12.0, 20.0, 31.0}}])
    assert zone_position(state) == {12.0, 20.0, 31.0}
  end

  # A moving platform (Zone.Platforms): Exo-Site N22's lift, standing still here (its clock starts in an hour),
  # 20 m from where the player is.
  defp with_platform(state) do
    {x, y, z} = @start

    {:ok, spline} = Platforms.build(%{spline_id: 9978, mode: 6, speed: -1.0})
    started = System.monotonic_time(:millisecond) + 3_600_000
    platform = %{spline: spline, started: started, yaw: 0.0}
    {px, py, pz} = Platforms.position(platform, started)

    :sys.replace_state(
      GenServer.whereis(Instance.via_tuple(@world, 1)),
      &Map.put(&1, :platforms, %{@platform_guid => platform})
    )

    # The player stands beside the platform.
    session = state.session_data
    beside = {px + 10.0, py, pz}

    {put_in(state.session_data[:entity], %{session.entity | position: beside}), {px, py, pz},
     {x, y, z}}
  end

  test "a rider of a moving platform is where it is, plus the offset, and the movement check stands aside",
       %{
         state: state
       } do
    previous = Application.get_env(:bezgelor_protocol, :trust_checks)
    Application.put_env(:bezgelor_protocol, :trust_checks, movement: [mode: :reject])

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_protocol, :trust_checks, previous),
        else: Application.delete_env(:bezgelor_protocol, :trust_checks)
    end)

    {state, {px, py, pz}, _} = with_platform(state)
    state = send_packet(state, [{:platform, @platform_guid}, {:position, {1.0, 0.5, 0.0}}])
    assert state.session_data.riding == {@platform_guid, true}
    {x, y, z} = zone_position(state)
    assert_in_delta x, px + 1.0, 1.0e-2
    assert_in_delta y, py + 0.5, 1.0e-2
    assert_in_delta z, pz, 1.0e-2

    # Off: the next position stands as it is.
    state = send_packet(state, [{:platform, 0}, {:position, {px + 500.0, py, pz}}])
    refute Map.has_key?(state.session_data, :riding)
    assert_in_delta elem(zone_position(state), 0), px + 500.0, 1.0e-2
  end

  # A skyboat of Thermock Lake (Zone.Platforms, a round) in this zone, `into_ms` into its flight up (or down, 6048).
  defp with_skyboat(state, into_ms, legs \\ [{5475, 0}, {6048, 0}]) do
    now = System.monotonic_time(:millisecond)

    zone =
      :sys.replace_state(GenServer.whereis(Instance.via_tuple(@world, 1)), fn zone ->
        spline = %{spline_id: elem(hd(legs), 0), mode: 0, speed: -1.0, legs: legs}
        at = [4445.258, -927.2461, -626.6274]
        boat = %{creature_id: 20_236, position: at, rotation: [0.0, 0.0, 0.0], entity_type: 11, plain: true, keep_height: true, platform_spline: spline}
        {{:ok, _guid}, creatures} = Creatures.spawn_dynamic(zone.zone_creatures, boat)
        {creatures, platforms} = Platforms.index(creatures, now - into_ms)
        zone |> Map.put(:zone_creatures, creatures) |> Map.put(:platforms, platforms)
      end)

    [{guid, boat}] = for {guid, %{legs: _} = boat} <- zone.platforms, do: {guid, boat}
    session = state.session_data
    {put_in(state.session_data[:entity], %{session.entity | position: Platforms.position(boat, now)}), guid}
  end

  defp boat(guid), do: :sys.get_state(GenServer.whereis(Instance.via_tuple(@world, 1))).platforms[guid]

  defp zone_state, do: :sys.get_state(GenServer.whereis(Instance.via_tuple(@world, 1)))
  defp length3({x, y, z}), do: :math.sqrt(x * x + y * y + z * z)
  defp from_to({ax, ay, az}, {bx, by, bz}), do: length3({bx - ax, by - ay, bz - az})

  test "a rider who stands still on a skyboat stays on it as it stands and leaves on its next spline", %{state: state} do
    zone_pid = GenServer.whereis(Instance.via_tuple(@world, 1))
    # 4 s before it leaves the smuggler's ship.
    {state, guid} = with_skyboat(state, 61_876 + 8_000)
    assert boat(guid).spline.spline_id == 5475
    state = send_packet(state, [{:platform, guid}, {:position, {2.0, 1.5, 4.0}}])
    assert state.session_data.riding == {guid, true}
    rider = state.session_data.entity_guid

    # A step on the deck, a place relative to the boat, taken as the boat's.
    state = send_packet(state, [{:position, {3.0, 1.5, 4.0}}])
    from = zone_position(state)
    assert {^guid, aboard} = zone_state().rail_riders[rider]
    assert from_to(aboard, {3.0, 1.5, 4.0}) < 0.01

    # (nothing more from the client)
    wait_until(fn -> boat(guid).spline.spline_id == 6048 end, 10_000)
    wait_until(fn -> from_to(from, zone_position(state)) > 10.0 end, 10_000)
    # One tick places both, the boat's unit and its rider.
    zone = zone_state()
    at = zone.entities[rider].position
    assert_in_delta from_to(at, zone.zone_creatures.creatures[guid].entity.position), length3(aboard), 0.01

    # What the connection was told, and does with it.
    assert_received {:ridden, ^guid, _}
    {:noreply, told} = Connection.handle_info({:ridden, guid, at}, state)
    assert told.session_data.entity.position == at
    # Not once off the boat, nor in a teleport.
    off = %{state | session_data: Map.delete(state.session_data, :riding)}
    assert Connection.handle_info({:ridden, guid, at}, off) == {:noreply, off}
    pending = put_in(state.session_data[:pending_teleport], %{})
    assert Connection.handle_info({:ridden, guid, at}, pending) == {:noreply, pending}
    flying = put_in(state.session_data[:taxi_flight], %{})
    assert Connection.handle_info({:ridden, guid, at}, flying) == {:noreply, flying}
    assert GenServer.whereis(Instance.via_tuple(@world, 1)) == zone_pid
  end

  test "who leaves the game or is set down by a taxi rides no more", %{state: state} do
    {state, guid} = with_skyboat(state, 10_000)
    state = send_packet(state, [{:platform, guid}, {:position, {2.0, 1.5, 4.0}}])
    rider = state.session_data.entity_guid
    zone = zone_state()
    assert is_map_key(zone.rail_riders, rider)

    # The zone's own steps on its state, with no tick in between: the same guid may be back before the next one.
    {:reply, _, left} = Instance.handle_call({:leave_status, rider}, {self(), make_ref()}, zone)
    refute is_map_key(left.rail_riders, rider)

    down = {100.0, 20.0, 100.0}
    zone = put_in(zone.entities[rider].position, down)
    {:noreply, zone} = Instance.handle_cast({:player_grounded, rider}, zone)
    zone = Platforms.tick(zone, System.monotonic_time(:millisecond))
    assert zone.entities[rider].position == down
    assert {:reply, {:ok, _, :here}, _} = Instance.handle_call({:leave_status, rider}, {self(), make_ref()}, zone)
  end

  test "a player who stands at the dock is shown the skyboat as it comes", %{state: state} do
    dock = {4458.2, -933.1, -737.7}
    test = self()

    conn =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:remember_creature, guid} -> send(test, {:shown, guid})
            _ -> :ok
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %BezgelorCore.Entity{guid: BezgelorCore.EntityId.player(77_991), type: :player, name: "Waiter", level: 1, position: dock, rotation: {0.0, 0.0, 0.0}, health: 600, max_health: 600}
    :ok = Instance.enter({@world, 1}, player, %{id: 77_991, class: 1, race: 1, sex: 0, level: 1, total_xp: 0, faction_id: 167}, conn)

    # 216 m off, on its way down; within the view range of 200 m some 2 s later.
    {_state, guid} = with_skyboat(state, 38_500, [{6048, 0}, {5475, 0}])
    refute_receive {:shown, ^guid}, 500
    assert_receive {:shown, ^guid}, 12_000
    # Once.
    refute_receive {:shown, ^guid}, 2_500
  end

  test "a player who comes into view is shown a standing rider on the platform", %{state: state} do
    {state, guid} = with_skyboat(state, 10_000)
    rider = state.session_data.entity_guid

    # Aboard for a while already: put there in the zone's own state, for a boarding by the client is told to all.
    :sys.replace_state(GenServer.whereis(Instance.via_tuple(@world, 1)), fn zone ->
      now = System.monotonic_time(:millisecond)
      at = Platforms.to_world(zone.platforms[guid], now, {2.0, 1.5, 4.0})
      zone.entities[rider].position |> put_in(at) |> Platforms.platform_changed(rider, guid, now)
    end)

    test = self()
    other = spawn_link(fn -> forward(test) end)
    viewer = BezgelorCore.EntityId.player(77_990)
    player = %BezgelorCore.Entity{guid: viewer, type: :player, name: "Viewer", level: 1, position: zone_state().entities[rider].position, rotation: {0.0, 0.0, 0.0}, health: 600, max_health: 600}
    :ok = Instance.enter({@world, 1}, player, %{id: 77_990, class: 1, race: 1, sex: 0, level: 1, total_xp: 0, faction_id: 167}, other)

    {_, place} = zone_state().rail_riders[rider]
    expected = BezgelorProtocol.CreatureMovement.encode(rider, [%{type: :set_platform, unit_id: guid}, %{type: :set_position, position: place, blend: false}])
    timeless = fn <<unit::binary-size(4), _time::binary-size(4), rest::binary>> -> {unit, rest} end
    wanted = timeless.(expected)
    assert wait_until(fn -> Enum.any?(shown(), &(timeless.(&1) == wanted)) end, 5_000)
  end

  defp forward(test) do
    receive do
      {:"$gen_cast", {:send_packet, :server_entity_command, data}} -> send(test, {:viewer_sent, data})
      _ -> :ok
    end

    forward(test)
  end

  defp shown do
    receive do
      {:viewer_sent, data} -> [data | shown()]
    after
      0 -> []
    end
  end

  test "a rider whose platform has left the zone stays where they were until their client steps off",
       %{state: state} do
    {state, {px, py, pz}, _} = with_platform(state)
    state = send_packet(state, [{:platform, @platform_guid}, {:position, {1.0, 0.5, 0.0}}])
    there = zone_position(state)
    assert_in_delta elem(there, 0), px + 1.0, 1.0e-2

    :sys.replace_state(GenServer.whereis(Instance.via_tuple(@world, 1)), &Map.put(&1, :platforms, %{}))

    # Positions still under way, relative to a platform the zone no longer has.
    state = send_packet(state, [{:position, {1.5, 0.5, 0.0}}])
    state = send_packet(state, [{:position, {2.0, 0.5, 0.0}}])
    assert zone_position(state) == there

    state = send_packet(state, [{:platform, 0}, {:position, {px + 2.0, py, pz}}])
    assert_in_delta elem(zone_position(state), 0), px + 2.0, 1.0e-2

    # Not for good: a client that never steps off is believed again.
    state = send_packet(state, [{:platform, 0}])
    late = System.monotonic_time(:millisecond) - 3_000
    session = Map.merge(state.session_data, %{platform: {@platform_guid, :lift}, platform_gone: {@platform_guid, late}})
    state = send_packet(%{state | session_data: session}, [{:position, {3.0, 0.5, 0.0}}])
    assert_in_delta elem(zone_position(state), 0), 3.0, 1.0e-2
  end

  test "a player who lands on a platform that has just left the zone stays where they were", %{state: state} do
    # The player as the zone and the connection hold them, some hundred metres from the map's origin.
    there = {412.0, 20.0, 330.0}
    state = send_packet(state, [{:position, there}])
    assert zone_position(state) == there

    # The first packet that names the platform comes after the platform went.
    state = send_packet(state, [{:platform, @platform_guid}, {:position, {-2.4, 2.4, 2.4}}])
    state = send_packet(state, [{:position, {-2.3, 2.4, 2.5}}])
    assert zone_position(state) == there
    assert %{platform_gone: {@platform_guid, _}} = state.session_data

    state = send_packet(state, [{:platform, 0}, {:position, {413.0, 20.0, 330.0}}])
    assert zone_position(state) == {413.0, 20.0, 330.0}
    refute Map.has_key?(state.session_data, :platform_gone)
  end

  test "a ride does not start from far away", %{state: state} do
    {state, {px, py, pz}, _} = with_platform(state)
    state = put_in(state.session_data[:entity].position, {px + 300.0, py, pz})
    state = send_packet(state, [{:platform, @platform_guid}, {:position, {1.0, 0.5, 0.0}}])
    refute Map.has_key?(state.session_data, :riding)
  end

  test "a platform that is no lift (a mount, a vehicle) is left alone", %{state: state} do
    state = send_packet(state, [{:platform, @other_unit}, {:position, {2.0, 20.0, 31.0}}])
    assert zone_position(state) == {2.0, 20.0, 31.0}
  end

  test "a position too large to be relative is the world's, even while the client's platform is a lift",
       %{state: state} do
    state = send_packet(state, [{:platform, @lift_guid}, {:position, {0.5, 0.0, 0.5}}])
    state = send_packet(state, [{:position, {11.0, 20.0, 30.0}}])
    assert zone_position(state) == {11.0, 20.0, 30.0}
  end
end
