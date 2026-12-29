defmodule BezgelorWorld.Zone.MovementViewersTest do
  @moduledoc """
  Who is sent the movement of a player, its mount, its ghost and its taxi (GitHub #2445). The client drops a
  ServerEntityCommand for a unit it does not have and writes an error report, so one goes only to players who
  have the unit: none for a player who has left or a mount that is gone, and a taxi flight's commands go to the
  players the taxi was created for, not to the whole zone.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.{Taxi, VisibilityBroadcaster}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  # [PMOUNT] Summon Spell - Hoverboard - Flux.
  @flux 38_544
  @near {100.0, 10.0, 0.0}
  @far {1_000.0, 10.0, 0.0}
  @home {0.0, 10.0, 0.0}

  setup do
    saved =
      for key <- [:player_view, :death_ghost],
          do: {key, Application.get_env(:bezgelor_world, key)}

    on_exit(fn ->
      for {key, value} <- saved do
        if value == nil,
          do: Application.delete_env(:bezgelor_world, key),
          else: Application.put_env(:bezgelor_world, key, value)
      end
    end)

    Application.put_env(:bezgelor_world, :player_view, range: 200.0, forget: 220.0)

    world_id = 970_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}}
  end

  defp guid(id), do: EntityId.player(id)

  defp entity(id, position) do
    %Entity{
      guid: guid(id),
      type: :player,
      name: "P#{id}",
      level: 3,
      position: position,
      rotation: {0.5, 0.0, 0.0},
      health: 100,
      max_health: 100
    }
  end

  defp enter(zone, id, position) do
    character = %{id: id, name: "P#{id}", race: 1, sex: 0, class: 1, level: 3, faction_id: 167}
    :ok = Instance.enter(zone, entity(id, position), character, connection(id))
  end

  # A connection that tells the test what the zone sent it: {:sent, id, opcode, data}.
  defp connection(id) do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, id, opcode, data})
          _ -> :ok
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  defp drain(acc \\ []) do
    receive do
      {:sent, _, _, _} = message -> drain([message | acc])
    after
      200 -> Enum.reverse(acc)
    end
  end

  defp info({world_id, instance_id}, id),
    do:
      GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid(id)]

  # What was sent to `id` about `unit`, in order: :create, :destroy or :command.
  defp about(sent, id, unit) do
    kinds = %{
      server_entity_create: :create,
      server_entity_destroy: :destroy,
      server_entity_command: :command
    }

    for {:sent, ^id, opcode, <<^unit::little-32, _::bitstring>>} <- sent,
        kind = kinds[opcode],
        do: kind
  end

  # How many entity commands for `unit` each player was sent.
  defp commands(sent, unit, ids),
    do: Map.new(ids, fn id -> {id, Enum.count(about(sent, id, unit), &(&1 == :command))} end)

  # The client of player `id` moves `unit`: as EntityCommandHandler relays it.
  defp moves({world_id, instance_id}, id, unit) do
    data =
      BezgelorProtocol.CreatureMovement.encode(unit, [
        %{type: :set_position, position: @home, blend: true}
      ])

    VisibilityBroadcaster.broadcast_player_movement(guid(id), data, world_id, instance_id)
  end

  defp mount_up(zone, id) do
    Instance.cast_spell(zone, guid(id), %{spell4_id: @flux})
    wait_until(fn -> match?(%{mount: %{}}, info(zone, id)) end)
    info(zone, id).mount.guid
  end

  defp wait_until(check, left \\ 5_000) do
    cond do
      check.() -> :ok
      left <= 0 -> flunk("the condition never held")
      true -> Process.sleep(20) && wait_until(check, left - 20)
    end
  end

  defp three_players(zone) do
    enter(zone, 1, @home)
    enter(zone, 2, @near)
    enter(zone, 3, @far)
  end

  # The client's movement packet: SetTime 250 ms ahead, as it stamps its keys, and one position.
  defp movement(client_time, x) do
    alias BezgelorProtocol.PacketWriter

    PacketWriter.new()
    |> PacketWriter.write_uint32(client_time)
    |> PacketWriter.write_uint32(2)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_uint32(client_time + 250)
    |> PacketWriter.write_bits(2, 5)
    |> PacketWriter.write_vector3({x, 10.0, 0.0})
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  # The watching client keeps one clock per unit, from the time in its create on, and drops a time before the
  # newest one (WildStar64.exe 0x14079ab90): a mover's own clock, which counts from its client's start,
  # left every key in the past.
  test "a player's movement reaches the others on the clock its unit was created with", %{
    zone: zone
  } do
    alias BezgelorCore.EntityClock
    alias BezgelorProtocol.Handler.EntityCommandHandler

    {world_id, instance_id} = zone
    enter(zone, 1, @home)
    enter(zone, 2, @near)
    drain()
    # The unit was created for player 2 before this.
    created = EntityClock.now()

    state = %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid(1),
        entity: entity(1, @home)
      }
    }

    # A client that started 5 ms ago.
    {:ok, state} = EntityCommandHandler.handle(movement(5, 0.5), state)
    {:ok, _state} = EntityCommandHandler.handle(movement(130, 1.0), state)

    unit = guid(1)

    assert [{first, first_key}, {second, second_key}] =
             for(
               {:sent, 2, :server_entity_command,
                <<^unit::little-32, time::little-32, commands::binary>>} <- drain(),
               # TimeReset, ServerControlled, CommandCount and SetTime's kind are 12 bits.
               do:
                 {time,
                  commands
                  |> :binary.decode_unsigned(:little)
                  |> Bitwise.bsr(12)
                  |> Bitwise.band(0xFFFF_FFFF)}
             )

    assert first in created..EntityClock.now()
    assert first_key == first + 250
    assert second_key == second + 250
    # The second packet came sooner than 125 ms after the first: the faster one sets the offset.
    assert second in first..EntityClock.now()
  end

  test "a movement packet far longer than any the client sends is not relayed", %{zone: zone} do
    {world_id, instance_id} = zone
    enter(zone, 1, @home)
    enter(zone, 2, @near)
    drain()

    state = %{
      session_data: %{
        world_id: world_id,
        instance_id: instance_id,
        entity_guid: guid(1),
        entity: entity(1, @home)
      }
    }

    relayed = fn payload ->
      {:ok, _state} = BezgelorProtocol.Handler.EntityCommandHandler.handle(payload, state)
      length(for {:sent, 2, :server_entity_command, _} = sent <- drain(), do: sent)
    end

    packet = movement(5, 0.5)
    assert relayed.(packet <> :binary.copy(<<0>>, 8_192 - byte_size(packet))) == 1
    assert relayed.(packet <> :binary.copy(<<0>>, 8_193 - byte_size(packet))) == 0
  end

  describe "a player's own unit and its mount" do
    test "movement that arrives after the player has left the zone reaches nobody", %{zone: zone} do
      three_players(zone)
      mount = mount_up(zone, 1)
      {:ok, _} = Instance.leave(zone, guid(1))
      drain()

      moves(zone, 1, guid(1))
      moves(zone, 1, mount)
      sent = drain()

      assert commands(sent, guid(1), [2, 3]) == %{2 => 0, 3 => 0}
      assert commands(sent, mount, [2, 3]) == %{2 => 0, 3 => 0}
    end

    test "the same with the view range off: the whole zone, but not for a player it does not know",
         %{zone: zone} do
      Application.put_env(:bezgelor_world, :player_view, range: 0.0)
      three_players(zone)
      drain()

      moves(zone, 1, guid(1))
      assert commands(drain(), guid(1), [1, 2, 3]) == %{1 => 0, 2 => 1, 3 => 1}

      {:ok, _} = Instance.leave(zone, guid(1))
      drain()
      moves(zone, 1, guid(1))
      assert commands(drain(), guid(1), [2, 3]) == %{2 => 0, 3 => 0}
    end

    test "movement for the mount after the dismount reaches nobody, the player's own does", %{
      zone: zone
    } do
      three_players(zone)
      mount = mount_up(zone, 1)
      drain()

      moves(zone, 1, mount)
      assert commands(drain(), mount, [1, 2, 3]) == %{1 => 0, 2 => 1, 3 => 0}

      Instance.dismount(zone, guid(1))
      # Still stamped with the mount: the connection has not been told yet.
      moves(zone, 1, mount)
      moves(zone, 1, guid(1))
      sent = drain()

      assert List.last(about(sent, 2, mount)) == :destroy
      assert commands(sent, mount, [1, 2, 3]) == %{1 => 0, 2 => 0, 3 => 0}
      assert List.last(about(sent, 2, guid(1))) == :command
      assert about(sent, 3, guid(1)) == []
    end

    test "a rider who leaves with nobody in range: no command to the rest of the zone", %{
      zone: zone
    } do
      enter(zone, 1, @home)
      enter(zone, 3, @far)
      mount = mount_up(zone, 1)
      drain()

      {:ok, _} = Instance.leave(zone, guid(1))
      sent = drain()
      assert about(sent, 3, guid(1)) == []
      assert about(sent, 3, mount) == []
    end

    test "a rider who leaves is taken off the mount for the players who have it", %{zone: zone} do
      three_players(zone)
      mount = mount_up(zone, 1)
      drain()

      {:ok, _} = Instance.leave(zone, guid(1))
      sent = drain()
      assert about(sent, 2, guid(1)) == [:command, :destroy]
      assert about(sent, 2, mount) == [:destroy]
      assert about(sent, 3, guid(1)) == []
    end

    test "a player who comes into view of a rider has the mount before its movement", %{
      zone: zone
    } do
      three_players(zone)
      mount = mount_up(zone, 1)
      drain()

      Instance.player_moved(zone, guid(3), @near, nil)
      :ok = Instance.sync_player_views(zone)
      moves(zone, 1, mount)

      assert about(drain(), 3, mount) == [:create, :command]
    end

    test "a dead player's ghost moves for the players who have the player", %{zone: zone} do
      Application.put_env(:bezgelor_world, :death_ghost, true)
      three_players(zone)
      {:ok, :killed} = Instance.death_admin(zone, guid(1), :kill)
      wait_until(fn -> match?(%{ghost: %{guid: g}} when is_integer(g), info(zone, 1)) end)
      ghost = info(zone, 1).ghost.guid
      drain()

      moves(zone, 1, ghost)
      assert commands(drain(), ghost, [1, 2, 3]) == %{1 => 0, 2 => 1, 3 => 0}
    end
  end

  describe "a taxi flight" do
    # The connection of player 1 starts a flight of two hops. Its timers come to the test, which ends the legs itself.
    defp fly({world_id, instance_id}, vehicle) do
      state = %Connection{
        connection_type: :world,
        session_data: %{
          world_id: world_id,
          instance_id: instance_id,
          entity_guid: guid(1),
          entity: entity(1, @home)
        }
      }

      hop = fn from, to -> %{points: [from, to], speed: 10.0} end

      {_packets, state} =
        TaxiFlight.start(state, %{
          splines: [
            hop.({0.0, 40.0, 0.0}, {50.0, 40.0, 0.0}),
            hop.({50.0, 40.0, 0.0}, {90.0, 40.0, 0.0})
          ],
          destination: %{position: {90.0, 10.0, 0.0}, rotation: nil},
          vehicle: vehicle
        })

      state
    end

    defp leg_end(state) do
      %{ref: ref} = state.session_data.taxi_flight
      {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
      state
    end

    test "each leg goes to the passenger and the players who have it, not to the zone", %{
      zone: zone
    } do
      three_players(zone)
      drain()

      state = fly(zone, Taxi.vehicle(elem(zone, 0)))
      taxi = state.session_data.taxi_flight.vehicle
      assert is_integer(taxi)

      assert [:hold, :path, :path, :path, :path] =
               Enum.map(state.session_data.taxi_flight.legs, & &1.kind)

      # The climb and the two hops.
      state |> leg_end() |> leg_end() |> leg_end()
      sent = drain()

      assert commands(sent, taxi, [1, 2, 3]) == %{1 => 3, 2 => 3, 3 => 0}
      assert hd(about(sent, 1, taxi)) == :create
      assert hd(about(sent, 2, taxi)) == :create
      assert about(sent, 3, taxi) == []
    end

    # A flight path's route (Spline2 9066): a climb of a metre, the route and a short descent, as a client out of
    # range reported it: one error for each of the three.
    test "the climb, the route and the descent: all for a player in range, none out of range", %{
      zone: {world_id, instance_id} = zone
    } do
      {:ok, spline} = Taxi.spline(9066)
      {x, y, z} = hd(spline.points)
      {end_x, end_y, end_z} = List.last(spline.points)
      pad = {x, y - 1.0, z}

      enter(zone, 1, pad)
      enter(zone, 2, {x + 100.0, y, z})
      enter(zone, 3, {x + 1_000.0, y, z})
      drain()

      state = %Connection{
        connection_type: :world,
        session_data: %{
          world_id: world_id,
          instance_id: instance_id,
          entity_guid: guid(1),
          entity: entity(1, pad)
        }
      }

      {_packets, state} =
        TaxiFlight.start(state, %{
          splines: [spline],
          destination: %{position: {end_x, end_y - 8.5, end_z}, rotation: nil},
          vehicle: Taxi.vehicle(world_id)
        })

      %{vehicle: taxi, legs: legs} = state.session_data.taxi_flight
      assert [%{kind: :hold}, %{kind: :path}, %{kind: :spline}, %{landing: true}] = legs
      assert commands(drain(), taxi, [1, 2, 3]) == %{1 => 0, 2 => 0, 3 => 0}

      Enum.reduce(["climb", "route", "descent"], state, fn leg, state ->
        state = leg_end(state)
        assert {leg, commands(drain(), taxi, [1, 2, 3])} == {leg, %{1 => 1, 2 => 1, 3 => 0}}
        state
      end)
    end

    test "a player who comes into view during a leg gets the taxi, then the next leg", %{
      zone: zone
    } do
      three_players(zone)
      state = fly(zone, Taxi.vehicle(elem(zone, 0)))
      taxi = state.session_data.taxi_flight.vehicle
      state = leg_end(state)
      drain()

      Instance.player_moved(zone, guid(3), @near, nil)
      :ok = Instance.sync_player_views(zone)
      assert about(drain(), 3, taxi) == [:create]

      leg_end(state)
      assert about(drain(), 3, taxi) == [:command]
    end

    test "a player left behind by the flight is sent the taxi's destroy and nothing after it", %{
      zone: zone
    } do
      three_players(zone)
      state = fly(zone, Taxi.vehicle(elem(zone, 0)))
      taxi = state.session_data.taxi_flight.vehicle
      drain()

      Instance.player_moved(zone, guid(1), {-500.0, 40.0, 0.0}, nil)
      :ok = Instance.sync_player_views(zone)
      leg_end(state)
      sent = drain()

      assert about(sent, 2, taxi) == [:destroy]
      assert about(sent, 1, taxi) == [:command]
    end

    test "a passenger who leaves with nobody in range: nothing to the rest of the zone", %{
      zone: zone
    } do
      enter(zone, 1, @home)
      enter(zone, 3, @far)
      state = fly(zone, Taxi.vehicle(elem(zone, 0)))
      taxi = state.session_data.taxi_flight.vehicle
      drain()

      {:ok, _} = Instance.leave(zone, guid(1))
      sent = drain()
      assert about(sent, 3, guid(1)) == []
      assert about(sent, 3, taxi) == []
    end

    test "a flight on the player's own unit goes to the players who have the player", %{
      zone: zone
    } do
      three_players(zone)
      drain()

      # (Its own client gets the command from the connection.)
      fly(zone, nil)
      assert commands(drain(), guid(1), [1, 2, 3]) == %{1 => 0, 2 => 1, 3 => 0}
    end

    test "with the view range off a flight's commands go to the whole zone", %{zone: zone} do
      Application.put_env(:bezgelor_world, :player_view, range: 0.0)
      three_players(zone)
      state = fly(zone, Taxi.vehicle(elem(zone, 0)))
      taxi = state.session_data.taxi_flight.vehicle
      drain()

      leg_end(state)
      assert commands(drain(), taxi, [1, 2, 3]) == %{1 => 1, 2 => 1, 3 => 1}
    end
  end
end
