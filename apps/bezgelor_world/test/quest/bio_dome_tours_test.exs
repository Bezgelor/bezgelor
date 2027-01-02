defmodule BezgelorWorld.Quest.BioDomeToursTest do
  @moduledoc """
  "Touring Bio-Dome 3" and "Touring Bio-Dome 4" (Quest2 8787 and 8789 of the Exiles, 8788 and 8790 of the Dominion;
  Farside), GitHub #4434: the observation platform stood on its own panel and did not move, and the step counted at the
  yes to the panel's question.

  As recordings of the retail quests have it (8788 and 8790: https://www.youtube.com/watch?v=bt0WaOUo8I8; 8790:
  https://www.youtube.com/watch?v=Zx1CipDk2UY; 8789: https://www.youtube.com/watch?v=vj4W0_Z50KA; none shows 8787), a yes
  to the panel's question puts the player on a platform of their own at the start of a flight round the dome. The Caretaker
  calls at the numbered nodes of the route, and the step counts at the last of them, a few seconds before the platform is
  gone and its rider stands on the ledge.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate
  import BezgelorWorld.TestHelpers, only: [soon?: 1]

  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 120_000

  @farside 1421
  @exile 167
  @dominion 166

  # `calls`: the CommunicatorMessages rows in the order of the ride. `seen`: when their windows are
  # up on the recording, in its own seconds (nil: no recording), and `counted` the step. `ends`:
  # where the ride ends, on the ledge's floor.
  @exile_3 %{
    quest: 8787,
    faction: @exile,
    panel: 45_490,
    question: 44_552,
    platform: 45_469,
    at: {1794.0, -726.5, -1033.0},
    spline: 13_767,
    calls: [4524, 4525, 4526, 4527, 4528, 4529],
    seen: nil,
    counted: nil,
    ends: {2023.4, -726.66, -1233.1}
  }
  @dominion_3 %{
    quest: 8788,
    faction: @dominion,
    panel: 45_644,
    question: 44_552,
    platform: 45_642,
    at: {1797.0, -719.5, -2041.0},
    spline: 13_795,
    calls: [4543, 4527, 4526, 4525, 4546, 4529],
    seen: [4.3, 23.3, 42.8, 73.0, 95.7, 148.6],
    counted: 163.0,
    ends: {2021.7, -720.02, -1830.8}
  }
  @exile_4 %{
    quest: 8789,
    faction: @exile,
    panel: 45_652,
    question: 44_622,
    platform: 45_649,
    at: {4188.0, -723.5, -1036.0},
    spline: 13_796,
    calls: [4532, 4534, 4535, 4536, 4537, 4533, 4538],
    seen: [17.12, 33.13, 70.47, 100.5, 122.02, 146.05, 187.79],
    counted: 191.75,
    ends: {3946.6, -723.03, -1249.0}
  }
  @dominion_4 %{
    quest: 8790,
    faction: @dominion,
    panel: 45_651,
    question: 44_622,
    platform: 45_650,
    at: {4189.0, -725.5, -2035.0},
    spline: 13_797,
    calls: [4532, 4537, 4552, 4551, 4536, 4534, 4538],
    seen: [186.5, 194.2, 206.5, 249.2, 274.6, 300.8, 355.3],
    counted: 365.0,
    ends: {3924.5, -725.42, -1804.6}
  }
  @tours [@exile_3, @dominion_3, @exile_4, @dominion_4]

  # Units a second, on all three recordings.
  @pace 15.0

  setup_all do
    # (the scripts of a live server: what they bind to counts too)
    {:ok,
     zone:
       start_zone(world_id: @farside, instance_id: 844_340, scripts: nil, load_timeout: 240_000)}
  end

  setup do
    id = 44_340_000 + 2 * System.unique_integer([:positive])
    for i <- [id, id + 1], do: MemoryStore.reset(i)
    on_exit(fn -> for i <- [id, id + 1], do: MemoryStore.reset(i) end)
    {:ok, id: id}
  end

  describe "at the panel" do
    test "the panel stands there, and no platform on it", %{zone: zone} do
      for tour <- @tours do
        assert [_] = creatures_of(zone, tour.panel, tour.at, 3.0), "#{tour.quest}"
        assert creatures_of(zone, tour.platform, tour.at, 400.0) == [], "#{tour.quest}"
      end
    end

    test "it asks; a no is no ride and counts nothing, and it asks again", %{zone: zone, id: id} do
      for tour <- @tours do
        guid = beside_it(zone, id, tour)
        answer(zone, guid, ask(zone, guid, tour), 0)
        refute_receive {:connection_message, {:vehicle_route, _}}, 300
        assert saved(id, tour) == {1, [0]}, "#{tour.quest}"

        answer(zone, guid, ask(zone, guid, tour), 1)
        assert_receive {:connection_message, {:vehicle_route, _}}, 1_000
        leave(zone, guid)
      end
    end

    test "a yes is a platform of the player's own at the start of the route, and counts nothing",
         %{
           zone: zone,
           id: id
         } do
      for %{platform: platform, spline: spline_id} = tour <- @tours do
        guid = beside_it(zone, id, tour)
        flight = board(zone, guid, tour)

        assert %{
                 taken_in_air: true,
                 splines: [%{spline_id: ^spline_id, speed: @pace, points: [start | _]}],
                 origin: %{position: start},
                 vehicle: %{
                   creature_id: ^platform,
                   display_info: 30_219,
                   set_down_ms: 0,
                   park_ms: 0
                 },
                 destination: %{position: ends}
               } = flight

        for {a, b} <- Enum.zip(Tuple.to_list(ends), Tuple.to_list(tour.ends)),
            do: assert_in_delta(a, b, 0.1, "#{tour.quest}")

        # Beside the panel: 13 to 20 m from it.
        assert distance(start, tour.at) < 25.0

        state = start(zone, guid, flight)
        Process.sleep(200)
        assert saved(id, tour) == {1, [0]}, "#{tour.quest}: boarding counts nothing"
        fly_to_end(state)
        leave(zone, guid)
      end
    end

    test "two players at one panel each have a platform and a count of their own", %{
      zone: zone,
      id: id
    } do
      times_as_fast(20)
      tour = @exile_3
      [one, two] = for i <- [id, id + 1], do: beside_it(zone, i, tour)

      # The first is off before the second asks.
      first = start(zone, one, board(zone, one, tour))
      second = start(zone, two, board(zone, two, tour))
      assert first.session_data.taxi_flight.vehicle != second.session_data.taxi_flight.vehicle

      fly(first)
      assert saved(id, tour) == {2, [1]}
      # (its time has passed as well)
      fly_to_end(second)
      assert saved(id + 1, tour) == {2, [1]}
    end
  end

  describe "the ride" do
    test "the Caretaker calls when the recordings have it, and the step comes last", %{
      zone: zone,
      id: id
    } do
      for tour <- @tours do
        guid = beside_it(zone, id, tour)
        {step, calls} = zone |> marks(guid, tour) |> List.pop_at(-1)

        assert Enum.map(calls, & &1.call) == tour.calls, "#{tour.quest}"
        assert step.call == nil, "#{tour.quest}: the last numbered node is the step's"

        if tour.seen do
          # One start of the ride in the recording fits all of them.
          pairs = Enum.zip(for(%{ms: ms} <- calls, do: ms / 1_000), tour.seen)
          start = Enum.sum(for {at, seen} <- pairs, do: seen - at) / length(pairs)

          for {at, seen} <- pairs,
              do: assert_in_delta(start + at, seen, 0.4, "#{tour.quest}")

          assert_in_delta start + step.ms / 1_000, tour.counted, 0.8, "#{tour.quest}: the step"
        end

        leave(zone, guid)
      end
    end

    for {tour, index} <- Enum.with_index([8787, 8788, 8789, 8790]) do
      test "#{tour}: round the dome, the step at the last node, and down on the ledge", %{
        zone: zone,
        id: id
      } do
        tour = Enum.at(@tours, unquote(index))
        # (8790 has 1.8 s between the step and the end, the others 3.6 and more)
        times_as_fast(if tour == @dominion_4, do: 10, else: 20)

        # (the tests' own waits are short: a platform that waited for its rider or stayed parked would show)
        waits_of(5_000)
        guid = beside_it(zone, id, tour)
        state = start(zone, guid, board(zone, guid, tour))
        vehicle = state.session_data.taxi_flight.vehicle

        # Nothing counts until the last call has been made.
        {packets, state} = fly_until(state, &(List.last(tour.calls) in calls(&1)))
        assert calls(packets) == tour.calls
        assert saved(id, tour) == {1, [0]}

        # The step counts with its rider still on the way.
        {_, state} = fly_until(state, fn _ -> saved(id, tour) == {2, [1]} end)

        {packets, state} = fly(state)
        refute is_map_key(state.session_data, :taxi_flight)
        assert calls(packets) == []
        assert :server_vehicle_passenger_remove in ops(packets)

        assert vehicle in for(
                 {:server_entity_destroy, <<unit::little-32, _::bits>>} <- packets,
                 do: unit
               )

        assert {:ok, %{position: at}} = Instance.get_entity(zone, guid)
        # (the rider drops from the platform: 2.1 to 6.5 m)
        assert_in_delta elem(at, 0), elem(tour.ends, 0), 0.1
        assert_in_delta elem(at, 2), elem(tour.ends, 2), 0.1
        assert saved(id, tour) == {2, [1]}
        assert script_errors(zone) == []
      end
    end

    test "the client's way off a vehicle does not leave the platform", %{zone: zone, id: id} do
      times_as_fast(20)
      tour = @dominion_3
      guid = beside_it(zone, id, tour)
      state = start(zone, guid, board(zone, guid, tour))
      {_, state} = fly_for(state, 1_000)
      Instance.dismount(zone, guid)
      {packets, state} = fly_for(state, 500)
      refute :server_vehicle_passenger_remove in ops(packets)
      assert is_map_key(state.session_data, :taxi_flight)
      fly(state)
      assert saved(id, tour) == {2, [1]}
    end

    test "the panel used again on the way starts no second ride and no second row of calls", %{
      zone: zone,
      id: id
    } do
      times_as_fast(20)
      tour = @exile_4
      guid = beside_it(zone, id, tour)

      # Two windows, both answered: the client lets a quick player press again before the first yes is through.
      first = ask(zone, guid, tour)
      state = start(zone, guid, board(zone, guid, first))
      {before, state} = fly_for(state, 1_500)
      again = ask(zone, guid, tour, _far = true)
      answer(zone, guid, again, 1)
      {packets, state} = fly(state)

      refute_received {:connection_message, {:vehicle_route, _}}
      refute is_map_key(state.session_data, :taxi_flight)
      assert calls(before ++ packets) == tour.calls
      assert saved(id, tour) == {2, [1]}
    end

    test "a quest dropped on the way: the ride goes on to its end, and nothing counts", %{
      zone: zone,
      id: id
    } do
      times_as_fast(20)
      tour = @exile_3
      guid = beside_it(zone, id, tour)
      state = start(zone, guid, board(zone, guid, tour))
      {before, state} = fly_until(state, &(length(calls(&1)) == 2))
      Instance.quest_abandon(zone, guid, tour.quest)
      {packets, _state} = fly(state)
      assert calls(before ++ packets) == tour.calls
      assert saved(id, tour) in [nil, {0, [0]}]
      assert {:ok, %{position: {x, _, _}}} = Instance.get_entity(zone, guid)
      assert_in_delta x, elem(tour.ends, 0), 0.1
      assert script_errors(zone) == []
    end
  end

  describe "a ride cut short" do
    test "who logs out on the way comes back on the ledge with the step open, and can ride again",
         %{
           zone: zone,
           id: id
         } do
      times_as_fast(20)
      tour = @dominion_4
      guid = beside_it(zone, id, tour)
      state = start(zone, guid, board(zone, guid, tour))
      {_, state} = fly_until(state, &(length(calls(&1)) == 2))
      state = TaxiFlight.land(state)
      {x, _, z} = state.session_data.entity.position
      assert_in_delta x, elem(tour.ends, 0), 0.1
      assert_in_delta z, elem(tour.ends, 2), 0.1
      leave(zone, guid)
      assert saved(id, tour) == {1, [0]}

      # The marks of the ride they left are none of theirs: a whole ride's time beside the panel, and then their second.
      guid = come_back(zone, id, tour)
      assert calls(collect_packets_for(10_000)) == []
      assert saved(id, tour) == {1, [0]}
      {packets, _} = fly(start(zone, guid, board(zone, guid, tour)))
      assert calls(packets) == tour.calls
      assert saved(id, tour) == {2, [1]}
    end

    test "who leaves the zone on the way and is back on a second ride hears that one only", %{
      zone: zone,
      id: id
    } do
      times_as_fast(20)
      tour = @exile_3
      guid = beside_it(zone, id, tour)
      state = start(zone, guid, board(zone, guid, tour))
      fly_until(state, &(length(calls(&1)) == 1))
      # (taken out of the zone in the air: a teleport, a summon)
      leave(zone, guid)
      flush_flights()

      guid = come_back(zone, id, tour)
      {packets, _} = fly(start(zone, guid, board(zone, guid, tour)))
      assert calls(packets) == tour.calls
      assert saved(id, tour) == {2, [1]}
    end
  end

  describe "a player whose tour is behind them" do
    # The old fault made the step count at the yes to the panel's question.
    test "one the old fault achieved keeps it, and hands in over the Datachron", %{
      zone: zone,
      id: id
    } do
      for tour <- @tours do
        guid = beside_it(zone, id, tour, 2, [1])
        Process.sleep(100)
        assert saved(id, tour) == {2, [1]}, "#{tour.quest}"
        Instance.quest_complete(zone, guid, tour.quest, 0, true)
        assert soon?(fn -> match?({3, _}, saved(id, tour)) end), "#{tour.quest}"
        leave(zone, guid)
      end
    end

    # The panels' only gate in the client is the player's side (Prerequisite 30785, 30786), and the Caretaker's calls have
    # none: only those of the player's companion ask for the open step (30774 to 30777).
    test "the tour is offered again with the quest handed in, or none at all, and changes no quest",
         %{
           zone: zone,
           id: id
         } do
      times_as_fast(20)

      for {tour, state, objectives} <- [{@exile_3, 3, [1]}, {@dominion_4, nil, nil}] do
        guid =
          if state,
            do: beside_it(zone, id, tour, state, objectives),
            else: come_back(zone, id, tour)

        before = saved(id, tour)
        {packets, _} = fly(start(zone, guid, board(zone, guid, tour)))
        assert calls(packets) == tour.calls, "#{tour.quest}"
        assert saved(id, tour) == before, "#{tour.quest}"
        leave(zone, guid)
        MemoryStore.reset(id)
      end
    end

    test "a second tour right after the first: the panel is not used up", %{zone: zone, id: id} do
      times_as_fast(20)
      tour = @dominion_3
      guid = beside_it(zone, id, tour)

      for _ride <- 1..2 do
        {packets, _} = fly(start(zone, guid, board(zone, guid, tour)))
        assert calls(packets) == tour.calls
        Instance.player_moved(zone, guid, beside(tour), nil)
        collect_packets(200)
      end

      assert saved(id, tour) == {2, [1]}
    end

    test "the other side's panel offers them nothing", %{zone: zone, id: id} do
      for {tour, other} <- [{@exile_3, @dominion_3}, {@dominion_4, @exile_4}] do
        guid = beside_it(zone, id, %{tour | at: other.at})
        [panel] = creatures_of(zone, other.panel, other.at, 3.0)
        refute_offered(zone, guid, panel)
        leave(zone, guid)
      end
    end
  end

  # -- helpers

  defp times_as_fast(times), do: set_env(:vehicle_route_speed, @pace * times)

  defp waits_of(ms),
    do: for(key <- [:vehicle_route_set_down_ms, :vehicle_route_park_ms], do: set_env(key, ms))

  defp set_env(key, value) do
    old = Application.fetch_env(:bezgelor_world, key)
    Application.put_env(:bezgelor_world, key, value)

    on_exit(fn ->
      case old do
        {:ok, old} -> Application.put_env(:bezgelor_world, key, old)
        :error -> Application.delete_env(:bezgelor_world, key)
      end
    end)
  end

  defp beside(%{at: {x, y, z}}), do: {x + 2.0, y, z}

  defp beside_it(zone, id, tour, state \\ 1, objectives \\ [0]) do
    MemoryStore.save_quest(id, %{
      id: tour.quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })

    come_back(zone, id, tour)
  end

  defp come_back(zone, id, tour) do
    guid =
      enter(zone, connection(),
        id: id,
        position: beside(tour),
        character: [level: 33, faction_id: tour.faction],
        health: 1_000
      )

    collect_packets(200)
    guid
  end

  defp leave(zone, guid) do
    Instance.leave(zone, guid)
    collect_packets(100)
  end

  # The client's use of the panel: the cast id of the window it opens. `far`: the player has flown off meanwhile.
  defp ask(zone, guid, tour, far \\ false) do
    [panel] = creatures_of(zone, tour.panel, tour.at, 3.0)

    unless far do
      assert_offered(zone, guid, panel)
      # (the window of another player beside them, which they see open too)
      collect_packets(50)
    end

    Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)
    <<cast_id::little-32, _::binary>> = await_spell_start(tour.question)
    cast_id
  end

  defp answer(zone, guid, cast_id, response) do
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, response)
  end

  defp board(zone, guid, %{} = tour), do: board(zone, guid, ask(zone, guid, tour))

  defp board(zone, guid, cast_id) do
    answer(zone, guid, cast_id, 1)
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    flight
  end

  # What the script has planned for the ride: `[%{ms: ms from the yes, call: a CommunicatorMessages row or nil}]`.
  defp marks(zone, guid, tour) do
    state = start(zone, guid, board(zone, guid, tour))

    marks =
      for %{action: {:timer, {:tour, ^guid, _event}, ms, {quest, call}}} <-
            Instance.scripts(zone, :log),
          quest == tour.quest,
          do: %{ms: ms, call: call}

    fly_to_end(state)
    assert marks != [], "#{tour.quest}: nothing is planned for the ride"
    Enum.sort_by(marks, & &1.ms)
  end

  defp calls(packets) do
    for {:server_communicator_message, <<bits::little-16>>} <- packets,
        do: Bitwise.band(bits, 0x7FFF)
  end

  defp ops(packets), do: Enum.map(packets, &elem(&1, 0))

  defp start(zone, guid, flight) do
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    state
  end

  # The flight's legs at once, to its end.
  defp fly_to_end(%{session_data: %{taxi_flight: %{ref: ref}}} = state) do
    {_packets, state} = TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state)
    fly_to_end(state)
  end

  defp fly_to_end(state), do: state

  # The flight by its own clock, until it is over: `{packets, state}`.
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

  defp fly(state, _done?, _until, packets), do: {packets ++ collect_packets(500), state}

  defp timers(%{session_data: %{taxi_flight: %{ref: ref}}} = state) do
    receive do
      {:taxi_flight, ^ref, :tick} ->
        timers(state)

      {:taxi_flight, ^ref, _event} = message ->
        message |> TaxiFlight.handle(state) |> elem(1) |> timers()
    after
      0 -> state
    end
  end

  defp timers(state), do: state

  # The timers of a flight that nobody flies any more.
  defp flush_flights do
    receive do
      {:taxi_flight, _ref, _event} -> flush_flights()
    after
      0 -> :ok
    end
  end

  defp saved(id, %{quest: quest}) do
    case id |> MemoryStore.dump() |> get_in([:quests, quest]) do
      nil -> nil
      %{state: state, objectives: objectives} -> {state, objectives}
    end
  end

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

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
