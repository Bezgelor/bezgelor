defmodule BezgelorWorld.Quest.FirefightingTest do
  @moduledoc """
  "Firefighting" (Quest2 6673, Celestion), GitHub #1296: the quest was done as its vehicle was boarded, or beside it, and
  nothing on the ride put a fire out.

  As two recordings of the whole retail ride have it (https://www.youtube.com/watch?v=-dg_t2Me-fA, 17:44 to 19:19, and
  https://www.youtube.com/watch?v=nzL05sQgl4Y, 27:46 to 29:21): the rider has the Fire Suppressor's two buttons, Repair and
  Spray Water; each Spray Water puts out one fire; water runs from the vehicle's arms all the way and puts out a group of
  fires at each of eleven numbered nodes of the route, fourteen groups in all; at four others the vehicle overheats, and
  Repair counts then and only then.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.{Connection, PacketReader, PacketWriter, TaxiFlight}
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}

  @moduletag timeout: 120_000

  @quest 6673
  @fire_suppressor 30_875
  @bar 294
  @repair 35_293
  @spray 35_409
  @arms_water 34_525
  @overheating 35_315
  @route 9_066
  # Where the Fire Suppressor stands (the marker of the first step), and the two wide markers of the fires.
  @parked {1559.467, -871.551, -3148.209}
  @forest [{1515.1, -878.2, -3133.8}, {1269.9, -868.3, -3139.2}]
  @overheating_text 279_288
  @nothing_to_repair "There is nothing to repair here."
  @datachron 23

  setup_all do
    # (the scripts of a live server: what they bind to counts too)
    zone = start_zone(world_id: 51, instance_id: 866_730, scripts: nil, load_timeout: 240_000)

    # One ride before the tests. What a first boarding loads takes half a second and more, between the script's clock and
    # the flight's start: at ten times the speed the zone has the rider over 100 m behind then, and a fire is put out for
    # a rider within 200 m of it only. (At the ride's own pace every group has room for 5 s.)
    id = 66_730_000 + System.unique_integer([:positive])
    guid = beside_it(zone, id, [0, 0, 0, 0])
    zone |> ride(guid) |> fly_to_end()
    Instance.leave(zone, guid)
    MemoryStore.reset(id)
    {:ok, zone: zone}
  end

  setup do
    id = 66_730_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "before the ride" do
    test "nothing counts beside the vehicle or in the burning forest", %{zone: zone, id: id} do
      guid = beside_it(zone, id, [0, 0, 0, 0])

      for {x, y, z} <- [@parked | @forest], step <- 0..3 do
        Instance.player_moved(zone, guid, {x + step, y, z}, nil)
        Process.sleep(20)
      end

      Process.sleep(300)
      assert objectives(id) == [0, 0, 0, 0]
    end

    test "the vehicle's buttons are the rider's only", %{zone: zone, id: id} do
      guid = beside_it(zone, id, [0, 0, 0, 0])
      assert BezgelorData.Store.action_bar_shortcut(@bar, 0) == {7, @repair}
      assert BezgelorData.Store.action_bar_shortcut(@bar, 1) == {7, @spray}
      assert press(zone, guid, :spray) == :none

      state = ride(zone, guid)
      assert {:server_show_action_bar, bar_payload(@bar, guid)} in collect_packets(300)
      assert objectives(id) == [1, 0, 0, 0], "boarding does its own step and no other"

      fly_to_end(state)
      assert {:server_show_action_bar, bar_payload(0, 0)} in collect_packets(1_000)
      assert press(zone, guid, :spray) == :none
    end
  end

  describe "the ride" do
    test "sets off at once at the pace of the recordings, and sets its rider down on the ground",
         %{zone: zone, id: id} do
      guid = beside_it(zone, id, [0, 0, 0, 0])
      flight = board(zone, guid)

      assert %{splines: [%{spline_id: @route, cycle_ms: ms}], destination: %{position: {x, y, z}}} =
               flight

      # 93.9 s and 94.3 s.
      assert_in_delta ms, 94_000, 500

      {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)

      assert [%{kind: :hold, ms: 0}, %{kind: :spline}, %{landing: true} = descent] =
               state.session_data.taxi_flight.legs

      # 8.3 m in 0.6 s: 19:18.2 to 19:18.8.
      assert_in_delta descent.ms, 600, 100
      # Point Firestorm, whose ground there is at -878.81: 0.27 m lower, the player stood in it.
      assert_in_delta x, 1572.42, 0.1
      assert_in_delta z, -3036.70, 0.1
      assert_in_delta y, -878.81, 0.05

      # (the tests' own waits are short: a vehicle that waited for its rider or stayed parked would show)
      for key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms] do
        old = Application.get_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, 5_000)
        on_exit(fn -> Application.put_env(:bezgelor_world, key, old) end)
      end

      collect_packets(200)
      fly_to_end(state)
      ops = 1_200 |> collect_packets() |> Enum.map(&elem(&1, 0))
      assert :server_vehicle_passenger_remove in ops
      assert :server_entity_destroy in ops
    end

    test "each Spray Water puts out one fire, wherever it falls", %{zone: zone, id: id} do
      guid = beside_it(zone, id, [0, 0, 0, 0])
      state = ride(zone, guid)
      assert press(zone, guid, :spray) == :cast
      assert eventually(fn -> objectives(id) == [1, 1, 0, 0] end, 1_500)
      # Its cooldown is 5 s: a press in between is none.
      press(zone, guid, :spray)
      Process.sleep(1_500)
      assert objectives(id) == [1, 1, 0, 0]
      fly_to_end(state)
    end

    test "Repair counts nothing when nothing is wrong, and says so", %{zone: zone, id: id} do
      guid = beside_it(zone, id, [0, 0, 0, 0])
      state = ride(zone, guid)
      collect_packets(200)
      assert press(zone, guid, :repair) == :cast
      assert datachron(@nothing_to_repair) in collect_packets(1_500)
      assert objectives(id) == [1, 0, 0, 0]
      fly_to_end(state)
    end

    test "the arms' water puts out the fourteen groups of fires on the way, and leaves the rest to the rider",
         %{
           zone: zone,
           id: id
         } do
      times_as_fast(10)
      guid = beside_it(zone, id, [0, 0, 0, 0])
      {packets, _state} = zone |> ride(guid) |> fly()

      assert objectives(id) == [1, 14, 0, 14]
      assert quest_state(id) == 1
      # Every group once, in the order of the route: each is out for the player as its turn comes.
      assert put_out(id) == Enum.to_list(0..13)

      # The four overheatings, and nothing repaired.
      panels =
        for {:server_story_panel_custom_show, <<text::little-32, _::binary>>} <- packets, do: text

      assert panels == List.duplicate(@overheating_text, 4)

      # The arms' water and the smoke are the vehicle's, not the rider's.
      starts = for {:server_spell_start, data} <- packets, do: spell_start(data)
      water = for {@arms_water, caster} <- starts, do: caster
      smoke = for {@overheating, caster} <- starts, do: caster
      assert [vehicle] = Enum.uniq(water)
      assert vehicle != guid
      assert smoke == List.duplicate(vehicle, 4)
    end

    test "a group goes out at its own node of the route", %{zone: zone, id: id} do
      # Four times only: the 2.5 s below are 0.6 s of the clock then, for a zone whose timers come late.
      times_as_fast(4)
      guid = beside_it(zone, id, [0, 0, 0, 0])
      # Seconds of the ride the counts came at in the recordings, those with no press.
      seen = [11.7, 18.6, 21.4, 35.6, 44.3, 44.3, 44.3, 44.3, 52.8, 56.3, 58.9, 60.2, 72.6, 78.0]
      times = for ms <- zone |> ride(guid) |> fly_and_note(zone, guid), do: ms * 4 / 1000
      assert length(times) == 14

      for {time, recorded} <- Enum.zip(times, seen),
          do: assert(abs(time - recorded) < 2.5, inspect(Enum.zip(times, seen)))

      assert objectives(id) == [1, 14, 0, 14]
    end

    test "Repair counts one while the vehicle overheats, and ends it", %{zone: zone, id: id} do
      times_as_fast(4)
      guid = beside_it(zone, id, [0, 0, 0, 0])
      state = ride(zone, guid)

      {_, state} =
        fly_until(state, fn packets ->
          List.keymember?(packets, :server_story_panel_custom_show, 0)
        end)

      # From here on the script's own timers stand still: it neither cools down by itself nor overheats again 3 s later,
      # so only the repair can end this, however long the presses below take.
      hold_the_ride(zone)
      assert press(zone, guid, :repair) == :cast
      assert eventually(fn -> Enum.at(objectives(id), 2) == 1 end, 5_000)

      # Mended: a second Repair has nothing to do (its cooldown is 4 s).
      collect_packets(100)
      reset_cooldowns(zone, guid)
      {_, state} = fly_for(state, 200)
      collect_packets(100)
      press(zone, guid, :repair)
      {packets, state} = fly_for(state, 1_500)
      assert datachron(@nothing_to_repair) in packets
      assert Enum.at(objectives(id), 2) == 1
      fly_to_end(state)
    end

    test "the eighteenth fire is the quest's last, and the ride goes on to its end", %{
      zone: zone,
      id: id
    } do
      times_as_fast(10)
      guid = beside_it(zone, id, [1, 13, 0, 0])
      {_, state} = zone |> ride(guid) |> fly_until(fn _ -> quest_state(id) == 2 end)
      assert objectives(id) == [1, 18, 3, 20]
      assert is_map_key(state.session_data, :taxi_flight)
      {_packets, state} = fly(state)
      refute is_map_key(state.session_data, :taxi_flight)
      assert quest_state(id) == 2
    end
  end

  describe "a saved quest" do
    test "a player who logs out on the way is at Point Firestorm, and rides again for what is left",
         %{zone: zone, id: id} do
      times_as_fast(10)
      guid = beside_it(zone, id, [0, 0, 0, 0])
      # (eight, or more when the machine is slow to look: the next group follows 0.9 s later)
      {_, state} = zone |> ride(guid) |> fly_until(fn _ -> length(put_out(id)) >= 8 end)
      state = TaxiFlight.land(state)
      assert {x, _, z} = state.session_data.entity.position
      assert_in_delta x, 1572.42, 0.1
      assert_in_delta z, -3036.70, 0.1
      Instance.leave(zone, guid)
      collect_packets(300)
      out = length(put_out(id))
      assert out in 8..13
      assert objectives(id) == [1, out, 0, out]

      # The timers of the ride they left are none of theirs.
      guid = come_back(zone, id)
      Process.sleep(1_000)
      assert objectives(id) == [1, out, 0, out]

      # A fire is put out once: the second ride has the groups that are left, and the rider's own.
      {_packets, _state} = zone |> ride(guid) |> fly()
      assert objectives(id) == [1, 14, 0, 14]
      guid = come_back(zone, id, guid)
      state = ride(zone, guid)

      for n <- 15..18 do
        assert press(zone, guid, :spray) == :cast
        assert eventually(fn -> Enum.at(objectives(id), 1) == n end, 1_500)
        reset_cooldowns(zone, guid)
        Process.sleep(50)
      end

      assert quest_state(id) == 2
      fly_to_end(state)
    end

    test "one the old counting achieved, or completed with nothing counted, stays so", %{
      zone: zone,
      id: id
    } do
      for {objectives, state} <- [{[1, 18, 3, 20], 2}, {[0, 18, 3, 20], 2}, {[0, 0, 0, 0], 3}] do
        guid = beside_it(zone, id, objectives, state)
        Instance.player_moved(zone, guid, @parked, nil)
        Process.sleep(200)
        assert quest_state(id) == state, inspect(objectives)
        Instance.leave(zone, guid)
        collect_packets(100)
      end
    end
  end

  # -- helpers

  defp times_as_fast(times) do
    old = Application.get_env(:bezgelor_world, :vehicle_route_speed)
    Application.put_env(:bezgelor_world, :vehicle_route_speed, 19.7 * times)

    on_exit(fn ->
      if old,
        do: Application.put_env(:bezgelor_world, :vehicle_route_speed, old),
        else: Application.delete_env(:bezgelor_world, :vehicle_route_speed)
    end)
  end

  defp beside_it(zone, id, objectives, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    come_back(zone, id)
  end

  defp come_back(zone, id, guid \\ nil) do
    if guid, do: Instance.leave(zone, guid)
    {x, y, z} = @parked

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 3.0, y, z},
        character: [level: 7],
        health: 1_000
      )

    collect_packets(200)
    guid
  end

  # The client's ClientVehicleBoard on the parked Fire Suppressor: the flight the zone asks of the player's connection.
  defp board(zone, guid) do
    [parked] = creatures_of(zone, @fire_suppressor, @parked, 30.0)
    Instance.board_vehicle(zone, guid, parked.entity.guid, 3, 0)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 1_000
    flight
  end

  defp ride(zone, guid) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), board(zone, guid))
    state
  end

  # The flight's legs at once, to its end.
  defp fly_to_end(state) do
    case state.session_data do
      %{taxi_flight: %{ref: ref}} ->
        {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
        fly_to_end(state)

      _ ->
        state
    end
  end

  # The flight by its own clock, the player's place followed every 20 ms, until it is over: `{packets, state}`.
  defp fly(state), do: fly(state, fn _ -> false end, :infinity, [])

  defp fly_until(state, done?) do
    {packets, state} = fly(state, done?, :infinity, [])
    assert is_map_key(state.session_data, :taxi_flight), "the ride was over first"
    {packets, state}
  end

  defp fly_for(state, ms),
    do: fly(state, fn _ -> false end, System.monotonic_time(:millisecond) + ms, [])

  defp fly(%{session_data: %{taxi_flight: %{ref: ref}}} = state, done?, until, packets) do
    packets = packets ++ collect_packets_for(20)

    if done?.(packets) or System.monotonic_time(:millisecond) >= until do
      {packets, state}
    else
      {_, state} = TaxiFlight.handle({:taxi_flight, ref, :tick}, state)
      state |> timers() |> fly(done?, until, packets)
    end
  end

  defp fly(state, _done?, _until, packets), do: {packets ++ collect_packets(700), state}

  defp timers(state) do
    receive do
      {:taxi_flight, _ref, :tick} ->
        timers(state)

      {:taxi_flight, _ref, _event} = message ->
        message |> TaxiFlight.handle(state) |> elem(1) |> timers()
    after
      0 -> state
    end
  end

  # The ride to its end, and when each group of fires went out on it: ms since the activation the script counts its nodes
  # from, both by the zone's own clock. (By the test's clock a ride looks early by all that keeps the test
  # from starting the flight: a first ride by 2 to 4 s.)
  defp fly_and_note(state, zone, guid) do
    began = began(zone, guid)
    outs = fly_and_note(state, zone, guid, %{})
    Enum.sort(for {_fire, at} <- outs, do: at - System.time_offset(:millisecond) - began)
  end

  # (second by second: the zone keeps its last hundred script actions only)
  defp fly_and_note(state, zone, guid, outs) do
    flying? = is_map_key(state.session_data, :taxi_flight)
    {_packets, state} = if flying?, do: fly_for(state, 1_000), else: {[], state}

    outs =
      for %{action: {:use_unit, ^guid, fire}, at: at} <- Instance.scripts(zone, :log),
          into: outs,
          do: {fire, at}

    if flying?, do: fly_and_note(state, zone, guid, outs), else: outs
  end

  # When the script was told of the boarding: its first node's timer is due the node's time after that.
  defp began(zone, guid) do
    timers =
      for %{action: {:timer, {:node, ^guid}, ms, [{due, _} | _]}} <- Instance.scripts(zone, :log),
          do: due - ms

    # (newest first)
    List.last(timers)
  end

  # The quest's map script starts no timer any more, and those that run are cancelled, until the test ends.
  defp hold_the_ride(zone) do
    %{id: script} =
      Enum.find(script_list(zone), &(&1.module == BezgelorWorld.Scripts.Firefighting))

    on_exit(fn -> release_timers(zone, script) end)
    hold_timers(zone, script, 0)
  end

  # A button of the vehicle's bar (ClientGameCommand): the client names the vehicle as its target.
  defp press({world_id, instance_id} = zone, guid, button) do
    info = :sys.get_state(Instance.via_tuple(world_id, instance_id)).player_info[guid]
    vehicle = get_in(info, [:taxi, :guid]) || 0

    Instance.bar_button(zone, guid, %{
      set: 0,
      index: %{repair: 0, spray: 1}[button],
      target: vehicle,
      position: nil,
      client_cast_id: System.unique_integer([:positive])
    })
  end

  defp reset_cooldowns({world_id, instance_id}, guid) do
    :sys.replace_state(Instance.via_tuple(world_id, instance_id), fn state ->
      update_in(
        state.player_info[guid].caster,
        &%{&1 | cooldowns: %{}, global_cooldowns: %{}, shared_cooldowns: %{}}
      )
    end)
  end

  # The groups of fires the player has put out: the bits the client reads in the hidden checklist 11527.
  defp put_out(id) do
    quest = saved(id)
    {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
    objective = Enum.at(info.objectives, 3)
    for bit <- 0..31, QuestLog.checklist_bit?(quest, objective, 3, bit), do: bit
  end

  defp datachron(text) do
    {:ok, writer} =
      World.Chat.ServerChat.write(
        %World.Chat.ServerChat{channel_type: @datachron, text: text, unit_id: 0},
        PacketWriter.new()
      )

    {World.Chat.ServerChat.opcode(), PacketWriter.to_binary(writer)}
  end

  # `{spell4_id, caster_id}` of a ServerSpellStart.
  defp spell_start(data) do
    {:ok, _id, reader} = PacketReader.read_uint32(PacketReader.new(data))
    {:ok, spell, reader} = PacketReader.read_bits(reader, 18)
    {:ok, _root, reader} = PacketReader.read_bits(reader, 18)
    {:ok, _parent, reader} = PacketReader.read_bits(reader, 18)
    {:ok, caster, _reader} = PacketReader.read_bits(reader, 32)
    {spell, caster}
  end

  defp objectives(id), do: saved(id)[:objectives]
  defp quest_state(id), do: saved(id)[:state]
  defp saved(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{}

  defp bar_payload(set_id, unit_id) do
    {:ok, writer} =
      World.Housing.ServerShowActionBar.write(
        %World.Housing.ServerShowActionBar{
          shortcut_set: 0,
          shortcut_set_id: set_id,
          unit_id: unit_id
        },
        PacketWriter.new()
      )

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
end
