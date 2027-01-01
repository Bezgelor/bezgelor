defmodule BezgelorWorld.Quest.JunctionSnowshadowTest.Mounter do
  @moduledoc false
  use BezgelorWorld.Script, map: 0

  # A Flank Tank (`BezgelorWorld.Quest.FlankTanks`): any ride of the player's own does.
  @impl true
  def on_timer(:mount, {guid, vehicle}, _ctx), do: [{:mount, guid, vehicle}]
end

defmodule BezgelorWorld.Quest.JunctionSnowshadowTest do
  @moduledoc """
  The Black Hoods' raid on Junction Snowshadow (Whitevale, Exile). "High Level Infiltration" (Quest2 5108; GitHub #3833,
  report 4176): the chopper took nobody anywhere, and "Base jump into the ICI base" (7320) was never done. "Escape from
  Junction Snowshadow" (5112; GitHub #3835, report 4178): the Info Column stood under the floor, the back door led nowhere and
  the chopper on the roof stayed there.

  Recordings of the quests: `BezgelorWorld.Scripts.JunctionSnowshadow`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.Cinematic.EscapeFromICIBase
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.JunctionSnowshadow
  alias BezgelorWorld.VehicleRoutes
  alias BezgelorWorld.Zone.TaxiVehicle

  @infiltration 5108
  @escape 5112
  @chopper_in 20_221
  @chopper_out 20_367
  @roof_chopper 52_811
  @column 20_626
  @door 20_368

  @pad {4538.5, -939.4, -660.0}
  # On the dais, before the column.
  @dais {6367.0, -887.9, -80.0}
  @back_room {6283.0, -887.7, -127.0}
  @roof {6370.8, -692.1, -83.8}
  # The floor of the pads at Thermock Hold, in the client's geometry.
  @pads -946.9

  setup do
    id = 51_080_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 51,
        instance_id: 838_000 + System.unique_integer([:positive]),
        scripts: [{:map, [51], JunctionSnowshadow, nil}, {:map, [51], __MODULE__.Mounter, nil}],
        load_timeout: 240_000
      )

    {:ok, id: id, zone: zone, pid: zone_pid(zone)}
  end

  describe "High Level Infiltration" do
    test "the chopper flies its rider to the base, lets them out over it, and the rocket pack takes over",
         %{id: id, zone: zone, pid: pid} do
      save(id, @infiltration, [0, 0])
      guid = enter_at(zone, id, @pad)
      [chopper] = creatures_of(zone, @chopper_in, @pad, 6.0)
      Instance.board_vehicle(zone, guid, chopper.entity.guid)

      assert_receive {:connection_message, {:vehicle_route, flight}}, 3_000
      assert eventually(fn -> objectives(id, @infiltration) == [1, 0] end, 2_000)
      assert flight.vehicle.creature_id == @chopper_in
      assert_action(zone, {:talking_head, ^guid, {:text, 173_901, 20_096, _}}, 3_000)

      {_, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      assert %{taxi: %{creature_id: @chopper_in}} = player_info(zone, guid)
      # Not let out while it flies.
      Process.sleep(600)
      refute_action(zone, {:apply_aura, guid, 29_137})

      state = to_the_end(state)
      refute is_map_key(state.session_data, :taxi_flight)

      assert_action(zone, {:apply_aura, ^guid, 29_137}, 3_000)
      assert_action(zone, {:talking_head, ^guid, {:text, 407_335, 20_096, _}}, 1_000)
      assert_action(zone, {:apply_aura, ^guid, 28_444}, 3_000)

      # The step comes on the way down, not with the jump.
      assert objectives(id, @infiltration) == [1, 0]
      assert [10_800] = for({_, {:timer, {:jumped, ^guid}, ms}} <- actions(zone), do: ms)
      assert %{taxi: nil} = player_info(zone, guid)

      # High over the base, at the end of the path.
      {:ok, %{position: {x, y, z}}} = Instance.get_entity(zone, guid)
      assert y > -720.0
      assert_in_delta x, 5437.4, 1.0
      assert_in_delta z, 112.5, 1.0

      assert_action(zone, {:talking_head, ^guid, {:text, 407_334, 20_096, _}}, 20_000)
      assert eventually(fn -> state(id, @infiltration) == 2 end, 10_000), inspect(saved(id))
      assert script_errors(zone) in [[], %{}]
      assert zone_pid(zone) == pid
    end

    for {what, state, steps} <- [
          {"with the step done before (report 4176)", 1, [1, 0]},
          {"with the quest completed", 3, [1, 1]}
        ] do
      test "one who boards again #{what} is let out with the rocket pack too", %{
        id: id,
        zone: zone
      } do
        MemoryStore.save_quest(id, %{
          id: @infiltration,
          state: unquote(state),
          flags: 2,
          objectives: unquote(steps),
          reset: nil
        })

        guid = enter_at(zone, id, @pad)
        [chopper] = creatures_of(zone, @chopper_in, @pad, 6.0)
        Instance.board_vehicle(zone, guid, chopper.entity.guid)
        assert_receive {:connection_message, {:vehicle_route, flight}}, 3_000
        {_, state} = TaxiFlight.start(connection_state(zone, guid), flight)

        assert eventually(
                 fn -> script_state(zone, "JunctionSnowshadow") == %{guid => :in} end,
                 2_000
               )

        Process.sleep(600)
        _state = to_the_end(state)
        assert_action(zone, {:apply_aura, ^guid, 29_137}, 3_000)
        assert_action(zone, {:apply_aura, ^guid, 28_444}, 3_000)
      end
    end

    test "a rider who leaves the zone in the middle leaves nothing of it behind",
         %{id: id, zone: zone, pid: pid} do
      save(id, @infiltration, [0, 0])
      guid = enter_at(zone, id, @pad)
      [chopper] = creatures_of(zone, @chopper_in, @pad, 6.0)
      Instance.board_vehicle(zone, guid, chopper.entity.guid)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 3_000
      {_, _state} = TaxiFlight.start(connection_state(zone, guid), flight)

      assert eventually(
               fn -> script_state(zone, "JunctionSnowshadow") == %{guid => :in} end,
               2_000
             )

      Instance.leave(zone, guid)
      assert eventually(fn -> script_state(zone, "JunctionSnowshadow") == %{} end, 2_000)
      Process.sleep(600)
      refute_action(zone, {:apply_aura, guid, 28_444})
      assert script_errors(zone) in [[], %{}]
      assert zone_pid(zone) == pid
    end
  end

  test "a player who left in the air does the jump by walking to its marker", %{
    id: id,
    zone: zone
  } do
    save(id, @infiltration, [1, 0])

    enter_at(zone, id, {5437.4, -946.2, 112.5})
    |> then(&Instance.player_moved(zone, &1, {5415.0, -941.0, 124.0}, nil))

    assert eventually(fn -> state(id, @infiltration) == 2 end, 2_000)
  end

  describe "Escape from Junction Snowshadow" do
    test "the column stands on the dais, the panel on the wall and the chopper over the roof", %{
      zone: zone
    } do
      assert [%{entity: %{position: {_, y, _}}}] = creatures_of(zone, @column, @dais, 5.0)
      assert_in_delta y, elem(@dais, 1), 0.1
      assert [door] = creatures_of(zone, @door, @back_room, 5.0)
      assert [chopper] = creatures_of(zone, @roof_chopper, @roof, 12.0)
      assert {elem(door.entity.position, 1), door.spawn_def[:keep_height]} == {-885.2, true}

      assert {elem(chopper.entity.position, 1), chopper.spawn_def[:keep_height]} ==
               {-693.25, true}
    end

    test "the column takes the code and stays in view", %{id: id, zone: zone} do
      save(id, @escape, [0, 0, 0, 0, 0])
      guid = enter_at(zone, id, @dais)
      [column] = creatures_of(zone, @column, @dais, 5.0)
      Instance.activate_unit(zone, guid, column.entity.guid, :cast, 1)
      assert_receive {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _}, 5_000
      Instance.client_side_interaction(zone, guid, cast_id, 3)
      Instance.client_side_interaction(zone, guid, cast_id, 1)
      assert eventually(fn -> hd(objectives(id, @escape)) == 1 end, 6_000)
      Process.sleep(500)
      refute column.entity.guid in Instance.hidden_units(zone, guid)
    end

    test "the back door leads onto the roof", %{id: id, zone: zone} do
      save(id, @escape, [1, 0, 0, 0, 0])
      guid = enter_at(zone, id, @back_room)
      use_unit(zone, guid, @door, @back_room)
      assert eventually(fn -> hd(tl(objectives(id, @escape))) == 1 end, 6_000)
      assert_receive {:teleport_to, %{world_id: 51, position: {x, y, z}}}, 6_000
      # WorldLocation2 14960, which faces the hatch and the chopper.
      assert_in_delta x, 6376.0, 0.1
      assert_in_delta y, -696.5, 0.1
      assert_in_delta z, -90.9, 0.1
    end

    test "the chopper plays the scene, then flies home, hovers over the pads and lets its rider out",
         %{id: id, zone: zone, pid: pid} do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 6_000)
      assert Enum.at(objectives(id, @escape), 2) == 1
      refute_received {:connection_message, {:vehicle_route, _}}

      # The scene has a chopper of its own: the one on the roof is out of the player's view until it is over.
      [%{entity: %{guid: chopper}}] = creatures_of(zone, @roof_chopper, @roof, 14.0)

      # Used again while it plays: once is enough.
      unit = %{creature_id: @roof_chopper, guid: chopper}
      trigger(zone, "JunctionSnowshadow", :on_activate, [%{guid: guid}, unit, :activate])
      assert count_actions(zone, {:fade, guid}) == 1
      assert_action(zone, {:hide_from, ^guid, ^chopper})
      refute_action(zone, {:show_to, guid, chopper})

      Instance.cinematic_state(zone, guid, 3)
      assert_action(zone, {:show_to, ^guid, ^chopper})
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
      assert flight.vehicle.creature_id == @chopper_out
      assert_action(zone, {:talking_head, ^guid, {:text, 302_900, 20_096, _}}, 20_000)

      {_, state} = TaxiFlight.start(connection_state(zone, guid), flight)
      _state = to_the_end(state)
      assert eventually(fn -> player_info(zone, guid).taxi == nil end, 3_000)
      {:ok, %{position: {x, y, z}}} = Instance.get_entity(zone, guid)
      assert_in_delta x, 4536.1, 0.5
      assert_in_delta z, -610.9, 0.5
      assert_in_delta y, -925.0, 0.5

      # Where they are kept until they are down: the floor under it.
      assert_in_delta elem(flight.destination.position, 1), @pads, 0.1
      assert script_errors(zone) in [[], %{}]
      assert zone_pid(zone) == pid
    end

    test "the flight home begins in the dark of the scene's end, and once", %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 6_000)

      # In the last second of the scene.
      assert [ms] = for({_, {:timer, {:home, ^guid}, ms}} <- actions(zone), do: ms)
      assert ms in 21_000..22_000
      trigger(zone, "JunctionSnowshadow", :on_timer, [{:home, guid}, nil])
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
      {_, _state} = TaxiFlight.start(connection_state(zone, guid), flight)
      Instance.cinematic_state(zone, guid, 3)
      refute_receive {:connection_message, {:vehicle_route, _}}, 500
      assert script_errors(zone) in [[], %{}]
    end

    test "a player who left in the middle has the chopper's step open again on the roof, and is taken again",
         %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 1, 0, 0])
      guid = enter_at(zone, id, @roof)
      Instance.zone_entered(zone, guid, 138)
      assert eventually(fn -> objectives(id, @escape) == [1, 1, 0, 0, 0] end, 2_000)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 6_000)
    end

    test "one who leaves in the black before the scene gets the end of it, and no scene", %{
      id: id,
      zone: zone
    } do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:fade, ^guid}, 6_000)
      Instance.leave(zone, guid)
      assert_action(zone, {:fade_end, ^guid})
      Process.sleep(2_500)
      refute_action(zone, {:cinematic, guid, EscapeFromICIBase})
      assert script_state(zone, "JunctionSnowshadow") == %{}
    end

    test "one who leaves in the scene comes back to the roof with the step open, and sees it again",
         %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 8_000)
      Instance.leave(zone, guid)
      assert eventually(fn -> script_state(zone, "JunctionSnowshadow") == %{} end, 2_000)
      refute_action(zone, {:fade_end, guid})

      again = enter_at(zone, id, @roof)
      Instance.zone_entered(zone, again, 138)
      assert eventually(fn -> objectives(id, @escape) == [1, 1, 0, 0, 0] end, 2_000)
      use_unit(zone, again, @roof_chopper, @roof)

      assert eventually(
               fn -> count_actions(zone, {:cinematic, again, EscapeFromICIBase}) == 2 end,
               8_000
             )
    end

    test "one who is dead at the end of the scene has the step open again once up", %{
      id: id,
      zone: zone
    } do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 8_000)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 0})
      Instance.cinematic_state(zone, guid, 3)
      assert eventually(fn -> script_state(zone, "JunctionSnowshadow") == %{} end, 2_000)
      refute_received {:connection_message, {:vehicle_route, _}}

      # Open at once, for one who is raised where they lie and stays in the subzone.
      assert eventually(fn -> objectives(id, @escape) == [1, 1, 0, 0, 0] end, 2_000)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 100_000})
      Instance.zone_entered(zone, guid, 138)
      assert eventually(fn -> objectives(id, @escape) == [1, 1, 0, 0, 0] end, 2_000)
    end

    test "a log from before: the door done, which led nowhere, is open again for who stands in the bunker",
         %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @back_room)
      Instance.zone_entered(zone, guid, 1145)
      assert eventually(fn -> objectives(id, @escape) == [1, 0, 0, 0, 0] end, 2_000)
      use_unit(zone, guid, @door, @back_room)
      assert_receive {:teleport_to, %{world_id: 51}}, 6_000
      assert objectives(id, @escape) == [1, 1, 0, 0, 0]
    end

    test "one on a mount is flown home too, off it", %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 0, 0, 0])
      guid = enter_at(zone, id, @roof)
      trigger(zone, "Mounter", :on_timer, [:mount, {guid, 38_378}])
      assert eventually(fn -> player_info(zone, guid).mount != nil end, 2_000)
      use_unit(zone, guid, @roof_chopper, @roof)
      assert_action(zone, {:cinematic, ^guid, EscapeFromICIBase}, 8_000)
      Instance.cinematic_state(zone, guid, 3)
      assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
      {_, _state} = TaxiFlight.start(connection_state(zone, guid), flight)
      assert %{mount: nil, taxi: %{creature_id: @chopper_out}} = player_info(zone, guid)
    end

    test "one who comes back to the bunker has the door's step open again, one with Boyd behind them nothing",
         %{id: id, zone: zone} do
      save(id, @escape, [1, 1, 1, 0, 0])
      guid = enter_at(zone, id, @back_room)
      Instance.zone_entered(zone, guid, 1145)
      assert eventually(fn -> objectives(id, @escape) == [1, 0, 0, 0, 0] end, 2_000)

      other = id + 1
      MemoryStore.reset(other)
      on_exit(fn -> MemoryStore.reset(other) end)

      # (a log play does not make: with every step done the quest would be achieved as they come in)
      save(other, @escape, [0, 1, 1, 0, 1])

      second = enter_at(zone, other, @back_room)
      Instance.zone_entered(zone, second, 1145)
      Process.sleep(500)
      assert objectives(other, @escape) == [0, 1, 1, 0, 1]
    end

    test "nobody else is taken: a player without the quest", %{id: id, zone: zone} do
      guid = enter_at(zone, id, @roof)
      use_unit(zone, guid, @roof_chopper, @roof)
      Process.sleep(3_000)
      refute_action(zone, {:cinematic, guid, EscapeFromICIBase})
    end

    test "the scene lasts as long as its models' sequence, and its camera is the ship's own" do
      assert EscapeFromICIBase.duration_ms() == 22_000
      cinematic = EscapeFromICIBase.build(%{guid: 1, position: {0.0, 0.0, 0.0}})
      assert Enum.map(cinematic.actors, & &1.creature_id) == [47_823, 47_825]
      assert [[attach | _]] = cinematic.cameras
      assert %{attach_id: 6, delay: 0} = attach
      assert attach.parent_unit_id == hd(cinematic.actors).unit_id
    end

    test "the flight home hovers for 2 s at the end of its path" do
      flight = VehicleRoutes.taken_in_air(51, @chopper_out)
      [spline] = flight.splines
      assert flight.vehicle.set_down_ms == nil

      assert_in_delta flight.let_off.ms + TaxiVehicle.route_set_down_ms(),
                      spline.cycle_ms + 2_000,
                      1.0
    end
  end

  # -- helpers

  defp save(id, quest, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id), do: MemoryStore.dump(id)[:quests]
  defp objectives(id, quest), do: get_in(saved(id), [quest, :objectives])
  defp state(id, quest), do: get_in(saved(id), [quest, :state])

  defp enter_at(zone, id, at) do
    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 24, faction_id: 167],
        health: 100_000
      )

    collect_packets(200)
    guid
  end

  defp use_unit(zone, guid, creature_id, at) do
    [unit | _] = creatures_of(zone, creature_id, at, 14.0)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 1)
  end

  defp refute_action(zone, action),
    do: refute(action in Enum.map(actions(zone), &elem(&1, 1)))

  defp count_actions(zone, action),
    do: Enum.count(actions(zone), &(elem(&1, 1) == action))

  defp player_info({world_id, instance_id}, guid),
    do: GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state).player_info[guid]

  defp zone_pid({world_id, instance_id}),
    do: GenServer.whereis(Instance.via_tuple(world_id, instance_id))

  # Every leg of the flight, as when the timer of each fires.
  defp to_the_end(%{session_data: %{taxi_flight: %{ref: ref}}} = state) do
    {_, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    to_the_end(state)
  end

  defp to_the_end(state), do: state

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
