defmodule BezgelorWorld.Quest.LightTheSkyTest do
  @moduledoc """
  "Light the Sky" (6181, Farside, and its Dominion twin 6518; GitHub #3901, report 4269): the player could not board, and
  each click on one of the ships that hung along Vicious Vlogg's way counted as a hit.

  Three recordings of the retail quest (named in `BezgelorWorld.Scripts.LightTheSky`) show the flight.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Spline
  alias BezgelorProtocol.{Connection, TaxiFlight}
  alias BezgelorProtocol.Packets.World.ServerSpellVisualListAdd
  alias BezgelorWorld.Handler.GameCommandHandler
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Scripts.LightTheSky
  alias BezgelorWorld.Test.SpellPacketDecode, as: Decode
  alias BezgelorWorld.Zone.{CreatureCombat, VisibilityGates}

  @moduletag timeout: 180_000

  @quest 6181
  @twin 6518
  @before 6180
  @giver 28_239
  @starship 27_757
  @vlogg 27_759
  @wreck 28_470
  @receiver 28_105
  @rocket 32_565
  # (its cooldown is 5 s)
  @cooldown_ms 5_200
  @fire [14_006, 14_010, 14_012, 14_013]
  @ships {3592.0, -735.0, -6036.0}
  @beside {3596.0, -735.0, -6040.0}
  @crash {3963.254, -746.534, -6093.0}

  setup do
    id = 61_810_000 + 10 * System.unique_integer([:positive])

    for i <- [id, id + 1] do
      MemoryStore.reset(i)
      on_exit(fn -> MemoryStore.reset(i) end)
    end

    {:ok, id: id}
  end

  describe "the quest" do
    setup do
      {:ok, zone: farside()}
    end

    test "one ship gives it to both factions, and no ship of Vlogg's stands anywhere", %{
      zone: zone
    } do
      assert [ship] = creatures_of(zone, @giver, @ships, 3_000.0)
      assert distance(ship.entity.position, @ships) < 2.0
      assert creatures_of(zone, @vlogg, @ships, 5_000.0) == []

      for quest <- [@quest, @twin],
          do: assert(@giver in BezgelorWorld.Quest.Relations.givers(quest))
    end

    test "taking it is boarding: the starship flies off with the player, Vlogg ahead, the giver gone for them alone",
         %{
           id: id,
           zone: zone
         } do
      pid = zone_pid(zone)
      other = enter_at(zone, id + 1, @beside)
      {guid, state} = fly(zone, id)

      assert %{taxi: %{creature_id: @starship, park_ms: 0}} = player_info(zone, guid)

      assert [%{kind: :hold, ms: 0}, %{kind: :spline, ms: ms}] =
               state.session_data.taxi_flight.legs

      assert_in_delta ms, 83_000, 1_000

      assert [ship] = vloggs(zone)
      assert ship.spawn_def.only_for == guid
      assert ship.ai.patrol_spline.spline_id == 7893
      refute ship.ai.state == :combat

      [giver] = creatures_of(zone, @giver, @ships, 5.0)
      assert giver.entity.guid in player_info(zone, guid).script_hidden
      refute giver.entity.guid in Map.get(player_info(zone, other), :script_hidden, MapSet.new())
      assert_action(zone, {:talking_head, ^guid, {:text, 254_764, 27_647}})
      assert zone_pid(zone) == pid
    end

    test "Vlogg's Ship keeps as far ahead of its rider as the Kaos recording has it, within the rocket's range",
         %{
           id: id,
           zone: zone
         } do
      {guid, state} = fly(zone, id)
      %{legs: [_hold, %{spline: rider}]} = state.session_data.taxi_flight
      apart = fn s -> distance(at(rider, s), vlogg_at(s)) end

      # (seconds from the start, metres the add-on in the picture shows)
      seen =
        [{1.7, 187}, {2.7, 175}, {3.7, 170}, {11.7, 157}, {21.7, 167}, {24.7, 172}, {28.7, 162}] ++
          [{33.7, 151}, {36.7, 178}, {37.7, 192}, {38.7, 200}, {40.7, 208}]

      for {s, metres} <- seen, do: assert_in_delta(apart.(s), metres, 17.0, "after #{s} s")
      {:ok, rocket} = BezgelorData.Store.get(:spells, @rocket)
      assert Enum.all?(0..76, &(apart.(&1) < rocket.max_range + 3.0))

      # The zone's own ship keeps that pace: at once, and past the first change of it (1.36 s).
      for _ <- 1..2 do
        [ship] = vloggs(zone)
        at = CreatureCombat.current_position(ship, System.monotonic_time(:millisecond))
        # (he sets off a moment before the test has its rider in the seat)
        assert Enum.any?(0..15, &(distance(at, vlogg_at(since(guid) + &1 / 10)) < 12.0))
        Process.sleep(2_500)
      end

      assert [%{spawn_def: %{only_for: ^guid}}] = vloggs(zone)
    end

    test "six rockets are the step: Vlogg's lines at 1, 3, 5 and 6, the fire at 4, and a ship that never dies",
         %{
           id: id,
           zone: zone
         } do
      pid = zone_pid(zone)
      {guid, state} = fly(zone, id)
      collect_packets(300)

      for n <- 1..6 do
        shoot(zone, guid, state)
        assert eventually(fn -> hits(id) == n end, 6_000), inspect({n, hits(id)})
        # (a hit counts one, also while the next rocket cannot be fired yet)
        press(zone, guid, hd(vloggs(zone)).entity.guid)
      end

      for {text, speaker} <- [
            {256_710, @receiver},
            {256_724, @receiver},
            {256_725, @receiver},
            {256_939, @receiver}
          ],
          do: assert_action(zone, {:talking_head, ^guid, {:text, ^text, ^speaker}})

      [ship] = vloggs(zone)

      assert [fire] =
               for(
                 {_, {:packet, ^guid, %ServerSpellVisualListAdd{effects: effects}}} <-
                   actions(zone),
                 do: effects
               )

      assert Enum.map(fire, & &1.visual_effect_id) == @fire
      assert Enum.all?(fire, &(&1.unit_id == ship.entity.guid))

      # (the arrow over it is what the client plays at its birth, until the unit is aware of somebody)
      assert ship.spawn_def.birth

      refute Enum.any?(collect_packets(300), fn {op, _} ->
               op in [:server_unit_aware, :server_unit_tag_owner, :server_unit_entered_combat]
             end)

      assert ship.entity.health >= 1
      assert ship.entity.health < ship.entity.max_health
      refute MapSet.member?(state(zone).players_in_combat, guid)

      # (however hard it is hit, and a seventh rocket counts nothing)
      damage(zone, ship.entity.guid, guid, 10_000_000)
      assert [%{entity: %{health: 1}}] = vloggs(zone)
      shoot(zone, guid, state)
      Process.sleep(4_000)
      assert hits(id) == 6
      assert %{state: 1, objectives: [6, 0]} = saved(id)
      assert zone_pid(zone) == pid
    end

    test "the client is told the starship fires, and at whom", %{id: id, zone: zone} do
      {guid, state} = fly(zone, id)
      [ship] = vloggs(zone)
      %{taxi: %{guid: starship}} = player_info(zone, guid)
      collect_packets(300)
      shoot(zone, guid, state)

      packets = collect_packets_for(1_500)
      assert [start] = for({:server_spell_start, data} <- packets, do: Decode.start(data))
      assert %{spell4_id: @rocket, caster_id: ^starship} = start
      assert start.primary_target_id == ship.entity.guid

      # (the client draws the rockets only with their flight: 90 m/s to the ship)
      assert [%{missiles: [flight]}] = for({:server_spell_go, data} <- packets, do: Decode.go(data))
      assert flight.target_id == ship.entity.guid
      metres = distance(flight.from, flight.to)
      assert metres > 60.0
      assert_in_delta flight.travel_ms, metres / 90 * 1000, 2.0
    end

    test "Vlogg's Ship loses its health as the rocket arrives, not at the press", %{id: id, zone: zone} do
      {guid, state} = fly(zone, id)
      [%{entity: %{guid: ship, health: whole}}] = vloggs(zone)

      # (a rocket it may not deflect: 33, 101, the 5 % that every creature has)
      :ok =
        Instance.update_creature(zone, ship, fn c ->
          %{c | entity: Map.put(c.entity, :properties, %{33 => 0.0, 101 => 0.0})}
        end)

      shoot(zone, guid, state)
      assert [%{entity: %{health: ^whole}}] = vloggs(zone)
      assert eventually(fn -> hits(id) == 1 end, 6_000)
      assert eventually(fn -> hd(vloggs(zone)).entity.health < whole end, 1_000)
    end

    test "two presses at once are one rocket", %{id: id, zone: zone} do
      {guid, state} = fly(zone, id)
      # (the search first: the ship flies on while the rider's place stands)
      [ship] = vloggs(zone)
      pid = zone_pid(zone)
      place(zone, guid, state)

      # (both are in the zone's mailbox before the first one's execution, which starts the cooldown)
      :sys.suspend(pid)
      presses = for _ <- 1..2, do: Task.async(fn -> press(zone, guid, ship.entity.guid) end)
      assert eventually(fn -> presses_waiting(pid) == 2 end, 2_000)
      :sys.resume(pid)
      Task.await_many(presses)

      assert eventually(fn -> hits(id) == 1 end, 6_000)
      Process.sleep(1_500)
      assert hits(id) == 1
      assert zone_pid(zone) == pid
    end

    test "a rocket is judged from where the rider is at the press, not at the zone's last look",
         %{id: id, zone: zone} do
      {guid, state} = fly(zone, id)
      %{legs: [_hold, %{spline: rider} = leg]} = state.session_data.taxi_flight
      hold_timers(zone, script(zone, "LightTheSky").id)

      # (42.9 s on: 215 m apart, and out of reach from where the rider was 0.9 s before)
      s = 42.9
      place_ship(zone, vlogg_at(s))
      Instance.player_moved(zone, guid, at(rider, s - 0.9), nil)
      assert distance(at(rider, s - 0.9), vlogg_at(s)) > 222.0

      [ship] = vloggs(zone)
      behind = at(rider, s - 0.9)

      flight = %{
        state.session_data.taxi_flight
        | legs: [leg],
          leg_started: System.monotonic_time(:millisecond) - round(s * 1_000)
      }

      state = put_in(state.session_data.taxi_flight, flight)

      {:ok, state} =
        GameCommandHandler.handle(
          <<77::little-32, 0::4, 0::4, ship.entity.guid::little-32, 0::96>>,
          state
        )

      assert {:ok, %{position: known}} = Instance.get_entity(zone, guid)
      assert known == state.session_data.entity.position
      assert distance(known, behind) > 30.0
      assert eventually(fn -> hit_timers(zone, guid) == 1 end, 2_000)
    end

    test "who drops the quest on the way is let down without a word, and may take it again", %{
      id: id,
      zone: zone
    } do
      {guid, state} = fly(zone, id)
      [giver] = creatures_of(zone, @giver, @ships, 5.0)
      Instance.quest_abandon(zone, guid, @quest)

      assert eventually(
               fn ->
                 giver.entity.guid not in Map.get(
                   player_info(zone, guid),
                   :script_hidden,
                   MapSet.new()
                 )
               end,
               2_000
             )

      land(zone, guid, state)
      over(zone, guid)
      assert vloggs(zone) == []

      refute Enum.any?(
               actions(zone),
               &match?({_, {:talking_head, ^guid, {:text, 256_956, 27_647}}}, &1)
             )
    end

    test "the Dominion's twin: Vlogg takes off as 6517 is done, and a rocket counts for 6518", %{
      id: id,
      zone: zone
    } do
      MemoryStore.save_quest(id, %{
        id: 6517,
        state: 1,
        flags: 2,
        objectives: [1, 1, 0],
        reset: nil
      })

      guid = enter_at(zone, id, {3700.0, -735.0, -6200.0}, level: 32, faction_id: 166, race: 1)
      Instance.player_moved(zone, guid, @beside, nil)

      assert eventually(
               fn -> match?([%{ai: %{patrol_spline: %{spline_id: 7889}}}], vloggs(zone)) end,
               3_000
             )

      Instance.leave(zone, guid)
      done(id, 6517)
      guid = enter_at(zone, id, @beside, level: 32, faction_id: 166, race: 1)
      collect_packets(300)
      Instance.quest_accept(zone, guid, @twin)
      state = start_flight(zone, guid)
      shoot(zone, guid, state)
      assert eventually(fn -> match?(%{objectives: [1, _]}, saved(id, @twin)) end, 6_000)
    end

    test "who comes back with the ship shot down does not find the giver", %{id: id, zone: zone} do
      accepted(id, [6, 0])
      guid = enter_at(zone, id, @beside)
      [giver] = creatures_of(zone, @giver, @ships, 5.0)

      assert eventually(
               fn ->
                 giver.entity.guid in Map.get(
                   player_info(zone, guid),
                   :script_hidden,
                   MapSet.new()
                 )
               end,
               2_000
             )
    end

    test "a log of 2 hits from before goes on from there", %{id: id, zone: zone} do
      accepted(id, [2, 0])
      guid = enter_at(zone, id, @beside)
      collect_packets(300)
      talk_to_giver(zone, guid)
      state = start_flight(zone, guid)
      shoot(zone, guid, state)
      assert eventually(fn -> hits(id) == 3 end, 6_000)
      assert_action(zone, {:talking_head, ^guid, {:text, 256_724, @receiver}})
    end

    test "two riders hit only their own Vlogg", %{id: id, zone: zone} do
      {one, first} = fly(zone, id)
      {two, _second} = fly(zone, id + 1)
      assert [_, _] = ships = vloggs(zone)
      mine = Enum.find(ships, &(&1.spawn_def.only_for == one))
      theirs = Enum.find(ships, &(&1.spawn_def.only_for == two))

      place(zone, one, first)
      press(zone, one, theirs.entity.guid)
      Process.sleep(@cooldown_ms)
      assert hits(id) == 0 and hits(id + 1) == 0

      place(zone, one, first)
      press(zone, one, mine.entity.guid)
      assert eventually(fn -> hits(id) == 1 end, 6_000)
      assert hits(id + 1) == 0

      assert [%{entity: %{health: h, max_health: h}}] =
               Enum.filter(vloggs(zone), &(&1.spawn_def.only_for == two))
    end

    test "who comes down with the step open keeps the hits and flies again; with it done Spigo calls",
         %{
           id: id,
           zone: zone
         } do
      {guid, state} = fly(zone, id)
      shoot(zone, guid, state)
      assert eventually(fn -> hits(id) == 1 end, 6_000)
      state = land(zone, guid, state)
      {x, y, z} = state.session_data.entity.position
      assert_in_delta y, -735.1, 8.0
      assert distance({x, -735.1, z}, {3644.7, -735.1, -6087.3}) < 1.0

      [giver] = creatures_of(zone, @giver, @ships, 5.0)
      over(zone, guid)
      refute giver.entity.guid in Map.get(player_info(zone, guid), :script_hidden, MapSet.new())
      assert vloggs(zone) == []
      assert hits(id) == 1

      refute Enum.any?(
               actions(zone),
               &match?({_, {:talking_head, ^guid, {:text, 256_956, 27_647}}}, &1)
             )

      Instance.player_moved(zone, guid, @beside, nil)
      talk_to_giver(zone, guid)
      state = start_flight(zone, guid)
      assert [_] = vloggs(zone)

      set_hits(zone, guid, 5)
      assert eventually(fn -> hits(id) == 6 end, 2_000)
      land(zone, guid, state)
      over(zone, guid)
      assert_action(zone, {:talking_head, ^guid, {:text, 256_956, 27_647}})
      assert giver.entity.guid in player_info(zone, guid).script_hidden
    end

    test "who logs out on the way wakes on the ground by the ships, and flies again", %{
      id: id,
      zone: zone
    } do
      pid = zone_pid(zone)
      {guid, state} = fly(zone, id)
      state = TaxiFlight.land(state)
      assert distance(state.session_data.entity.position, {3644.697, -735.125, -6087.332}) < 0.1
      Instance.leave(zone, guid)
      assert eventually(fn -> vloggs(zone) == [] end, 2_000)

      guid = enter_at(zone, id, @beside)
      collect_packets(300)
      assert player_info(zone, guid).taxi == nil
      talk_to_giver(zone, guid)
      start_flight(zone, guid)
      assert zone_pid(zone) == pid
    end

    test "the ship is no ride for who is not on the step", %{id: id, zone: zone} do
      guid = enter_at(zone, id, @beside)
      talk_to_giver(zone, guid)
      refute_receive {:connection_message, {:vehicle_route, _}}, 700
      assert vloggs(zone) == []
    end

    test "who takes it elsewhere, from a friend, boards at the ship", %{id: id, zone: zone} do
      done(id, @before)
      guid = enter_at(zone, id, {3800.0, -735.0, -6036.0})
      assert {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
      refute_receive {:connection_message, {:vehicle_route, _}}, 700
      Instance.player_moved(zone, guid, @beside, nil)
      talk_to_giver(zone, guid)
      start_flight(zone, guid)
    end

    test "Vlogg's Ship takes off as On the Run is done, for its player, and never again", %{
      id: id,
      zone: zone
    } do
      MemoryStore.save_quest(id, %{
        id: @before,
        state: 1,
        flags: 2,
        objectives: [1, 1, 0],
        reset: nil
      })

      guid = enter_at(zone, id, {3700.0, -735.0, -6200.0})
      assert vloggs(zone) == []
      Instance.player_moved(zone, guid, @beside, nil)
      assert eventually(fn -> match?(%{state: 2}, saved(id, @before)) end, 3_000)
      assert eventually(fn -> match?([_], vloggs(zone)) end, 1_000)
      [ship] = vloggs(zone)
      assert ship.spawn_def.only_for == guid
      assert %{spline_id: 7889, speed: -1.0} = ship.ai.patrol_spline

      Instance.leave(zone, guid)
      assert eventually(fn -> vloggs(zone) == [] end, 2_000)
      enter_at(zone, id, @beside)
      collect_packets(700)
      assert vloggs(zone) == []
    end

    test "the wreck from the last hit on, and Vlogg beside it until the next quest is taken from him",
         %{zone: zone} do
      for unit <- [@wreck, @receiver], do: assert([_] = creatures_of(zone, unit, @crash, 25.0))
      # (it stands for the wreck the client's map draws, and brings its smoke)
      assert [%{spawn_def: %{active_prop_id: 5_649_294}}] = creatures_of(zone, @wreck, @crash, 25.0)
      # (on his hands and knees, also for who comes later)
      assert [%{held_stand: {7, 99}}] = creatures_of(zone, @receiver, @crash, 25.0)

      there = fn log ->
        for unit <- [@wreck, @receiver],
            VisibilityGates.shown?(VisibilityGates.gate(unit), log),
            do: unit
      end

      for {quest, next} <- [{@quest, 6182}, {@twin, 6472}] do
        assert there.(log([])) == []
        assert there.(log([{quest, 1, [5, 0]}])) == []

        for {state, objectives} <- [{1, [6, 0]}, {2, [6, 1]}, {3, [6, 1]}],
            do: assert(there.(log([{quest, state, objectives}])) == [@wreck, @receiver])

        assert there.(log([{quest, 3, [6, 1]}, {next, 1, [0, 0, 0]}])) == [@wreck]
        assert there.(log([{quest, 3, [6, 1]}, {next, 3, [1, 1, 1]}])) == [@wreck]
      end
    end
  end

  # -- helpers

  defp farside do
    start_zone(
      world_id: 1421,
      instance_id: 861_810 + System.unique_integer([:positive]),
      scripts: [{:map, [1421], LightTheSky, nil}, {:spell, [@rocket], LightTheSky.Rocket, nil}],
      load_timeout: 240_000
    )
  end

  defp fly(zone, id) do
    done(id, @before)
    guid = enter_at(zone, id, @beside)
    collect_packets(300)
    Instance.quest_accept(zone, guid, @quest)
    assert eventually(fn -> match?(%{state: 1}, saved(id)) end, 2_000)
    {guid, start_flight(zone, guid)}
  end

  defp start_flight(zone, guid) do
    assert_receive {:connection_message, {:vehicle_route, flight}}, 2_000
    {_packets, state} = TaxiFlight.start(connection_state(zone, guid), flight)
    assert player_info(zone, guid).taxi.creature_id == @starship
    Process.put({:started, guid}, System.monotonic_time(:millisecond))
    state
  end

  defp talk_to_giver(zone, guid) do
    [giver] = creatures_of(zone, @giver, @ships, 5.0)
    Instance.entity_interact(zone, guid, giver.entity.guid)
  end

  # Where the connection has the rider by now.
  defp place(zone, guid, state) do
    %{legs: legs} = state.session_data.taxi_flight
    %{spline: spline} = List.last(legs)
    Instance.player_moved(zone, guid, at(spline, since(guid)), nil)
  end

  # One rocket, as soon as the last one's cooldown is over (the bar answers `:cast` to every press).
  defp shoot(zone, guid, state) do
    now = System.monotonic_time(:millisecond)
    Process.sleep(max(Process.get({:ready, guid}, now) - now, 0))
    ship = Enum.find(vloggs(zone), &(&1.spawn_def.only_for == guid))
    place(zone, guid, state)
    assert press(zone, guid, ship.entity.guid) == :cast
    Process.put({:ready, guid}, System.monotonic_time(:millisecond) + @cooldown_ms)
  end

  defp presses_waiting(pid) do
    {:messages, messages} = Process.info(pid, :messages)
    Enum.count(messages, &match?({:"$gen_call", _from, {:bar_button, _guid, _button}}, &1))
  end

  # The bar's one button (ClientGameCommand).
  defp press(zone, guid, target),
    do:
      Instance.bar_button(zone, guid, %{
        set: 0,
        index: 0,
        target: target,
        position: {0.0, 0.0, 0.0},
        client_cast_id: System.unique_integer([:positive])
      })

  defp land(zone, guid, state) do
    state =
      Enum.reduce_while(1..5, state, fn _, state ->
        case state.session_data do
          %{taxi_flight: %{ref: ref}} ->
            {:cont, elem(TaxiFlight.handle({:taxi_flight, ref, :leg_end}, state), 1)}

          _ ->
            {:halt, state}
        end
      end)

    assert eventually(fn -> player_info(zone, guid).taxi == nil end, 3_000)
    state
  end

  # The script's look at the end of the ride, due only when the whole flight's time is over.
  defp over(zone, guid), do: trigger(zone, "LightTheSky", :on_timer, [{:over, guid}, guid])

  defp set_hits(zone, guid, n),
    do:
      for(
        _ <- 1..n,
        do:
          Instance.scripts(
            zone,
            {:trigger, script(zone, "LightTheSky").id, :on_timer,
             [{:hit, guid, make_ref()}, guid]}
          )
      )

  # Seconds since the rider set off.
  defp since(guid),
    do: (System.monotonic_time(:millisecond) - Process.get({:started, guid})) / 1_000

  # Where the script's pace has Vlogg's Ship `s` seconds after the start.
  defp vlogg_at(s) do
    pace = LightTheSky.chase_pace()
    ends = Enum.map(tl(pace), &elem(&1, 0)) ++ [1_000_000]

    {spline, ms} =
      pace
      |> Enum.zip(ends)
      |> Enum.reduce_while(nil, fn {{from, speed}, till}, before ->
        {:ok, spline} = BezgelorWorld.Taxi.spline(7893, speed)

        begun =
          if before,
            do:
              before
              |> then(fn {old, ms} -> Spline.position_at(old, ms) end)
              |> then(&Spline.elapsed_beside(spline, &1)),
            else: 0.0

        if s * 1_000 <= till,
          do: {:halt, {spline, begun + s * 1_000 - from}},
          else: {:cont, {spline, begun + till - from}}
      end)

    Spline.position_at(spline, ms)
  end

  defp at(spline, s), do: Spline.position_at(spline, s * 1_000)

  defp vloggs(zone), do: creatures_of(zone, @vlogg, @ships, 5_000.0)

  defp done(id, quest),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: 3,
        flags: 2,
        objectives: [1, 1, 1],
        reset: nil
      })

  defp accepted(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp saved(id, quest \\ @quest), do: id |> MemoryStore.dump() |> get_in([:quests, quest])
  defp hits(id), do: id |> saved() |> Map.get(:objectives) |> hd()

  defp log(quests),
    do:
      QuestLog.new(
        for {quest, state, objectives} <- quests,
            do: %{id: quest, state: state, flags: 2, objectives: objectives, reset: nil}
      )

  # Vlogg's Ship at a point of its way, standing.
  defp place_ship({world, instance}, at) do
    :sys.replace_state(Instance.via_tuple(world, instance), fn state ->
      [guid] =
        for {guid, %{entity: %{creature_id: @vlogg}}} <- state.zone_creatures.creatures, do: guid

      update_in(state.zone_creatures, fn cs ->
        BezgelorWorld.Zone.Creatures.update(cs, guid, fn c ->
          put_in(%{c | ai: BezgelorCore.AI.new(at, wander_enabled: false)}.entity.position, at)
        end)
      end)
    end)
  end

  # The rockets on their way to the player's Vlogg (their timers are held).
  defp hit_timers(zone, guid),
    do: Enum.count(actions(zone), &match?({_, {:timer, {:hit, ^guid, _}, _, ^guid}}, &1))

  defp state({world, instance}), do: :sys.get_state(Instance.via_tuple(world, instance))
  defp player_info(zone, guid), do: state(zone).player_info[guid]
  defp zone_pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))

  defp enter_at(zone, id, position, character \\ [level: 32, faction_id: 167, race: 1]),
    do:
      enter(zone, connection(), id: id, position: position, character: character, health: 100_000)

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

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
