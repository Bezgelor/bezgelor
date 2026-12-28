defmodule BezgelorWorld.Quest.WhatGoesUpTest do
  @moduledoc """
  "What Goes Up..." (Quest2 7414, Malgrave; GitHub #2561, report 3093): "Leap from the top of Scourwind Peak"
  (QuestObjective 13779, a VirtualCollect of item 4284) was never done, and the leap killed the player.

  A recording of the retail quest (Kirsti, Let's Play WildStar, Part 118, 2015, 8:49 to 9:43) shows Whirlygig leap
  first, then the player caught by a whirl 23 m under the edge and carried down to Area 77 in 25.6 s.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World.ServerEntityDestroy
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.WhatGoesUp
  alias BezgelorWorld.VehicleRoutes
  alias BezgelorWorld.Zone.{TaxiVehicle, VisibilityGates}

  @quest 7414
  @before 7413
  @whirlygig 43_059
  @head 43_061
  @body 43_062
  @freefall 58_809
  # Spell4 "Q7414 - Freefall": the white whirl round the rider.
  @whirl 69_791
  # Whirlygig on the peak (WorldLocation2 34882) and his head in Area 77 (28766).
  @giver_at {1821.441, -385.873, 3183.037}
  @head_at {1663.78, -818.608, 2916.15}
  # Just over the edge, by the step's marker (28774), and in the air under it.
  @edge {1786.0, -391.0, 3147.0}
  @falling {1780.0, -420.0, 3140.0}
  # The ledge under the edge (the client's rock), where players walk.
  @ledge {1794.0, -456.0, 3154.0}

  setup do
    id = 74_140_000 + System.unique_integer([:positive])

    for i <- [id, id + 1] do
      MemoryStore.reset(i)
      on_exit(fn -> MemoryStore.reset(i) end)
    end

    {:ok, id: id}
  end

  describe "the leap" do
    setup do
      {:ok, zone: malgrave()}
    end

    test "a player who falls from the edge is caught: the step is done and the whirl flies them to Area 77",
         %{id: id, zone: zone} do
      pid = zone_pid(zone)
      accepted(id)
      guid = enter_at(zone, id, @edge)
      collect_packets(300)
      refute_received {:connection_message, {:vehicle_route, _}}
      assert objectives(id) == [0]

      Instance.player_moved(zone, guid, @falling, nil)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000

      assert %{
               splines: [%{spline_id: 20_031, speed: -1.0} = spline],
               taken_in_air: true,
               destination: %{world_id: 1061, position: to},
               vehicle: %{
                 creature_id: @freefall,
                 vehicle_id: 537,
                 display_info: 27_492,
                 park_ms: 0,
                 set_down_ms: 1_000,
                 passenger_spell4_id: @whirl
               }
             } = flight

      assert_in_delta spline.cycle_ms, 25_573, 2
      assert distance(flight.origin.position, hd(spline.points)) < 0.01
      assert distance(to, @head_at) < 6.0
      assert eventually(fn -> objectives(id) == [1] end, 1_000)
      assert %{state: 2} = saved(id)

      # Off at once, along the spline to its end: no takeoff, no turn, no descent.
      legs = flight |> Map.put(:pad, flight.origin.position) |> TaxiFlight.legs(0)
      assert [%{kind: :hold, ms: 0}, %{kind: :spline} = ride] = legs
      refute Map.has_key?(ride, :turn)

      # Once: the next looks find the step done.
      refute_receive {:connection_message, {:vehicle_route, _}}, 700
      assert zone_pid(zone) == pid
    end

    test "both players of a leap get a whirl of their own", %{id: id, zone: zone} do
      for i <- [id, id + 1], do: accepted(i)
      one = enter_at(zone, id, @edge)
      two = enter_at(zone, id + 1, @edge)
      for guid <- [one, two], do: Instance.player_moved(zone, guid, @falling, nil)
      for _ <- [one, two], do: assert_receive({:connection_message, {:vehicle_route, _}}, 2_000)
      assert eventually(fn -> objectives(id) == [1] and objectives(id + 1) == [1] end, 1_000)
    end

    test "a player who leaves the zone on the ride takes the whirl along", %{id: id, zone: zone} do
      pid = zone_pid(zone)
      accepted(id)
      guid = enter_at(zone, id, @edge)
      watcher = enter_at(zone, id + 1, @edge)
      Instance.player_moved(zone, guid, @falling, nil)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000

      assert {:ok, whirl} = Instance.board_taxi(zone, guid, flight.vehicle, flight.origin)
      assert %{taxi: %{guid: ^whirl, creature_id: @freefall}} = player_info(zone, guid)
      collect_packets(300)

      Instance.leave(zone, guid)
      packets = collect_packets(500)
      assert player_info(zone, guid) == nil

      assert encode(%ServerEntityDestroy{guid: whirl}) in for(
               {:server_entity_destroy, data} <- packets,
               do: data
             )

      assert %{taxi: nil} = player_info(zone, watcher)
      assert zone_pid(zone) == pid
    end

    test "nobody else is caught: without the quest, with the step done, or on the desert below",
         %{id: id, zone: zone} do
      guid = enter_at(zone, id, @edge)
      Instance.player_moved(zone, guid, @falling, nil)

      MemoryStore.save_quest(id + 1, %{
        id: @quest,
        state: 2,
        flags: 2,
        objectives: [1],
        reset: nil
      })

      done = enter_at(zone, id + 1, @edge)
      Instance.player_moved(zone, done, @falling, nil)
      refute_receive {:connection_message, {:vehicle_route, _}}, 1_000
      assert objectives(id) == nil

      refute WhatGoesUp.falling?({1786.0, -655.0, 3147.0})
      refute WhatGoesUp.falling?(@edge)
      refute WhatGoesUp.falling?(@giver_at)
      assert WhatGoesUp.falling?({1786.0, -435.0, 3147.0})
      # 60 m from the marker, at a height that counts beside it.
      refute WhatGoesUp.falling?({1786.0, -435.0, 3207.0})
    end

    test "who walks the trail round the peak with the step open is not taken", %{
      id: id,
      zone: zone
    } do
      # On the patrol of a Dust Devil (Spline2 11004), beside a Secure-A-Lock, and on the patrol again.
      refute WhatGoesUp.falling?({1791.3, -506.9, 3188.7})
      refute WhatGoesUp.falling?({1807.7, -452.4, 3185.0})
      accepted(id)
      enter_at(zone, id, {1817.4, -516.6, 3148.3})
      refute_receive {:connection_message, {:vehicle_route, _}}, 1_000
      assert objectives(id) == [0]
    end

    test "who walks the ledge under the edge is not taken; who falls past a late look down to its height is",
         %{id: id, zone: zone} do
      refute WhatGoesUp.falling?(@ledge)
      # A walk down the ledge, and the nearest ground to the volume.
      refute WhatGoesUp.falling?(@ledge, -452.0)
      refute WhatGoesUp.falling?({1786.0, -444.0, 3147.0}, -443.0)
      refute WhatGoesUp.falling?({1786.0, -510.0, 3147.0}, -400.0)

      accepted(id)
      guid = enter_at(zone, id, @ledge)
      refute_receive {:connection_message, {:vehicle_route, _}}, 1_000

      Instance.player_moved(zone, guid, @edge, nil)

      assert eventually(
               fn -> script_state(zone, "WhatGoesUp") |> Map.get(guid) == elem(@edge, 1) end,
               2_000
             )

      Instance.player_moved(zone, guid, @ledge, nil)
      assert_receive {:connection_message, {:vehicle_route, _}}, 2_000
    end

    test "looks that stopped start again with the next player", %{id: id, zone: zone} do
      %{id: script} = script(zone, "WhatGoesUp")
      hold_timers(zone, script, 0)
      release_timers(zone, script)
      accepted(id)
      guid = enter_at(zone, id, @edge)
      Instance.player_moved(zone, guid, @falling, nil)
      assert_receive {:connection_message, {:vehicle_route, _}}, 2_000
    end

    test "the ride: off at once, down the spline, the rider set down and the whirl gone with it",
         %{id: id, zone: zone} do
      before = Application.fetch_env!(:bezgelor_world, :vehicle_route_park_ms)
      Application.put_env(:bezgelor_world, :vehicle_route_park_ms, 5_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, :vehicle_route_park_ms, before) end)

      accepted(id)
      guid = enter_at(zone, id, @edge)
      Instance.player_moved(zone, guid, @falling, nil)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
      # (the connection drops a flight that does not name the map it was offered on)
      assert is_map_key(flight, :map_entry_ref)
      collect_packets(300)

      {[{:server_movement_control_remove, _}], state} =
        TaxiFlight.start(connection_state(zone, guid), flight)

      assert %{vehicle: whirl, legs: [%{kind: :hold, ms: 0}, %{kind: :spline}]} =
               state.session_data.taxi_flight

      assert is_integer(whirl)

      assert %{taxi: %{set_down_ms: 1_000, park_ms: 0, passenger_spell4_id: @whirl}} =
               player_info(zone, guid)

      {[], state} = leg_end(state)
      collect_packets(300)
      {[], state} = leg_end(state)
      refute is_map_key(state.session_data, :taxi_flight)

      landing = collect_packets_for(2_000)
      gone = encode(%ServerEntityDestroy{guid: whirl})

      assert [:server_vehicle_passenger_remove, :server_movement_control, :server_entity_destroy] =
               for(
                 {op, data} <- landing,
                 op in [:server_vehicle_passenger_remove, :server_movement_control] or
                   data == gone,
                 do: op
               )

      assert {:ok, %{position: at, rotation: {yaw, _, _}}} = Instance.get_entity(zone, guid)
      assert distance(at, flight.destination.position) < 0.01
      assert_in_delta yaw, elem(flight.destination.rotation, 0), 0.001
      assert %{taxi: nil} = player_info(zone, guid)
    end

    test "Whirlygig's head and body are there for who has leapt, and for nobody before", %{
      zone: zone
    } do
      assert [_] = creatures_of(zone, @head, @head_at, 1.0)
      assert [body] = creatures_of(zone, @body, @head_at, 8.0)
      assert body.entity.display_info == 21_366

      # Prerequisite 17008: 7414 achieved or completed.
      for creature_id <- [@head, @body] do
        gate = VisibilityGates.gate(creature_id)
        refute VisibilityGates.shown?(gate, log(1, [0]))
        assert VisibilityGates.shown?(gate, log(2, [1]))
        assert VisibilityGates.shown?(gate, log(3, [1]))
      end
    end
  end

  describe "Whirlygig leaps first" do
    setup %{id: id} do
      zone = malgrave()

      MemoryStore.save_quest(id, %{
        id: @before,
        state: 3,
        flags: 2,
        objectives: [1, 1],
        reset: nil
      })

      {x, y, z} = @giver_at
      guid = enter_at(zone, id, {x + 2.0, y, z + 2.0})
      collect_packets(300)
      [giver] = creatures_of(zone, @whirlygig, @giver_at, 5.0)
      Instance.quest_accept(zone, guid, @quest)
      assert eventually(fn -> match?(%{state: 1}, saved(id)) end, 2_000)
      {:ok, zone: zone, guid: guid, giver: giver.entity.guid}
    end

    test "his lines, his run to the edge, the leap; the giver is out of the player's view until they leap too",
         %{id: id, zone: zone, guid: guid, giver: giver} do
      leaper = {:spawned, {:leaper, guid}}
      assert_action(zone, {:say, ^leaper, {:text_id, 396_785}})
      assert_action(zone, {:hide_from, ^guid, ^giver})
      assert_action(zone, {:pose, ^leaper, [{0, _, _}, {2_500, {1826.9, -382.8, 3158.9}, _}]})

      # A copy for this player alone, and the giver stays in the zone.
      assert [_, _] = all = creatures_of(zone, @whirlygig, @giver_at, 60.0)
      assert [copy] = Enum.reject(all, &(&1.entity.guid == giver))
      assert copy.spawn_def.only_for == guid

      assert_action(zone, {:say, ^leaper, {:text_id, 396_786}}, 7_000)
      assert_action(zone, {:emote, ^leaper, 60, :silent}, 3_000)
      # (the arms end as he leaps)
      assert_action(zone, {:stand_state, ^leaper, 0}, 4_000)

      assert_action(
        zone,
        {:pose, ^leaper,
         [{0, {1810.5, -386.4, 3149.1}, _}, _, _, _, {1_300, {1800.0, -392.0, 3147.0}, _}],
         :off_ground},
        4_000
      )

      assert eventually(
               fn -> length(creatures_of(zone, @whirlygig, @giver_at, 60.0)) == 1 end,
               4_000
             )

      refute {:show_to, guid, giver} in Enum.map(actions(zone), &elem(&1, 1))

      Instance.player_moved(zone, guid, @falling, nil)
      assert eventually(fn -> objectives(id) == [1] end, 2_000)
      assert_action(zone, {:show_to, ^guid, ^giver})
      assert script_errors(zone) in [[], %{}]
    end

    test "a player quicker than he is sees him leap to the end, and then the giver again",
         %{id: id, zone: zone, guid: guid, giver: giver} do
      assert_action(zone, {:hide_from, ^guid, ^giver})
      Instance.player_moved(zone, guid, @falling, nil)
      assert eventually(fn -> objectives(id) == [1] end, 2_000)
      assert length(creatures_of(zone, @whirlygig, @giver_at, 60.0)) == 2
      refute {:show_to, guid, giver} in Enum.map(actions(zone), &elem(&1, 1))

      assert_action(zone, {:show_to, ^guid, ^giver}, 13_000)

      assert eventually(
               fn -> length(creatures_of(zone, @whirlygig, @giver_at, 60.0)) == 1 end,
               2_000
             )
    end

    test "the next player's scene starts from the giver, not from the first player's copy", %{
      id: id,
      zone: zone,
      guid: guid,
      giver: giver
    } do
      MemoryStore.save_quest(id + 1, %{
        id: @before,
        state: 3,
        flags: 2,
        objectives: [1, 1],
        reset: nil
      })

      # 26 m from the giver, nearer to where the copy runs to.
      second = enter_at(zone, id + 1, {1818.0, -384.0, 3157.0})
      assert_action(zone, {:say, {:spawned, {:leaper, ^guid}}, {:text_id, 396_786}}, 8_000)
      Instance.quest_accept(zone, second, @quest)
      assert_action(zone, {:hide_from, ^second, ^giver})
    end

    test "a player who leaves the zone in the middle of it leaves no Whirlygig behind",
         %{zone: zone, guid: guid, giver: giver} do
      assert_action(zone, {:hide_from, ^guid, ^giver})
      Instance.leave(zone, guid)

      assert eventually(
               fn ->
                 Enum.map(creatures_of(zone, @whirlygig, @giver_at, 60.0), & &1.entity.guid) == [
                   giver
                 ]
               end,
               2_000
             )

      assert script_errors(zone) in [[], %{}]
    end

    test "a player who drops the quest finds him where he was, and his copy is gone",
         %{id: id, zone: zone, guid: guid, giver: giver} do
      assert_action(zone, {:hide_from, ^guid, ^giver})
      Instance.quest_abandon(zone, guid, @quest)
      assert eventually(fn -> saved(id) == nil end, 2_000)
      assert_action(zone, {:show_to, ^guid, ^giver})

      assert eventually(
               fn -> length(creatures_of(zone, @whirlygig, @giver_at, 60.0)) == 1 end,
               2_000
             )
    end
  end

  describe "the vehicle" do
    test "is taken in the air only where its route is, and only by a route that says so" do
      assert %{vehicle: %{creature_id: @freefall}} = VehicleRoutes.taken_in_air(1061, @freefall)
      refute VehicleRoutes.taken_in_air(51, @freefall)
      # The Stinger of 4767 stands somewhere: it is boarded.
      refute VehicleRoutes.taken_in_air(51, 20_169)
    end

    test "is gone as its rider gets off, where another quest vehicle stays parked" do
      assert TaxiVehicle.vanish_ms(%{kind: :quest_vehicle, park_ms: 0}) == 0
      assert TaxiVehicle.vanish_ms(%{kind: :quest_vehicle, park_ms: nil}) > 0

      assert TaxiVehicle.landing_waits(%{kind: :quest_vehicle, set_down_ms: 1_000}, 0) ==
               {0, 1_000}

      assert TaxiVehicle.landing_waits(%{kind: :quest_vehicle, set_down_ms: nil}, 0) ==
               {0, TaxiVehicle.route_set_down_ms()}
    end
  end

  # -- helpers

  defp malgrave do
    start_zone(
      world_id: 1061,
      instance_id: 874_000 + System.unique_integer([:positive]),
      scripts: [{:map, [1061], WhatGoesUp, nil}],
      load_timeout: 240_000
    )
  end

  defp accepted(id),
    do: MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

  defp objectives(id) do
    with %{objectives: objectives} <- saved(id), do: objectives
  end

  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp log(state, objectives),
    do: QuestLog.new([%{id: @quest, state: state, flags: 2, objectives: objectives, reset: nil}])

  defp player_info({world_id, instance_id}, guid),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]

  defp encode(packet) do
    {:ok, writer} = packet.__struct__.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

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

  # The flight's next leg: as when the current one's timer fires.
  defp leg_end(state) do
    %{ref: ref} = state.session_data.taxi_flight
    TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
  end

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  defp enter_at(zone, id, position),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 45],
        health: 100_000
      )

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
