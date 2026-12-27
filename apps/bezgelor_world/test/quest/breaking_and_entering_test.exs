defmodule BezgelorWorld.Quest.BreakingAndEnteringTest do
  @moduledoc """
  "Breaking and Entering" (Exile 5078, Whitevale, Thermock Hold; GitHub #3743, report 4083): the Data Terminal in the
  informant's house brings the quest's wave defence (`BezgelorData.QuestHoldouts`), and Avra Darkos offers the quest and
  takes it in over the datachron, from nowhere in the town.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorWorld.Quest.{Communicator, Info, MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.{Creatures, Instance, PlayerQuests}

  @moduletag timeout: 300_000

  @world 51
  @quest 5078
  @defence 7425
  @terminal 20_025
  @saboteur 22_128
  @ring 16_585
  @vigor 33_794
  @avra 19_935
  @call 408_302
  # Avra as the generator had her, in the town and in the house
  @avras [19_935, 20_767]
  @terminal_at {4512.805, -910.686, -769.94}
  @floor_at {4513.9, -912.8, -774.0}
  @house {4514.85, -912.64, -781.13}

  setup do
    id = 97_000 + 10 * System.unique_integer([:positive])
    for i <- 0..1, do: MemoryStore.reset(id + i)
    on_exit(fn -> for i <- 0..1, do: MemoryStore.reset(id + i) end)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 892_000 + System.unique_integer([:positive]),
        load_timeout: 240_000,
        scripts:
          for({module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args})
      )

    {:ok, id: id, zone: zone}
  end

  defp on_quest(id, objectives, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp enter_house(zone, id) do
    guid =
      enter(zone, connection(),
        id: id,
        position: @floor_at,
        character: [level: 23, faction_id: 167, race: 1],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp use_terminal(zone, guid) do
    [terminal] = creatures_of(zone, @terminal, @terminal_at, 0.5)
    Instance.activate_unit(zone, guid, terminal.entity.guid)
  end

  defp busy?({world, instance} = zone, guid) do
    [terminal] = creatures_of(zone, @terminal, @terminal_at, 0.5)
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world, instance)))
    Creatures.busy?(state.zone_creatures, terminal.entity.guid, guid)
  end

  # (22128 also stands in the town for "Hot on the Icy Trail", 150 m away)
  defp attackers(zone),
    do: for(c <- creatures_of(zone, @saboteur, @house, 60.0), c.entity.health > 0, do: c)

  defp kill_all(zone, guid),
    do: for(c <- attackers(zone), do: damage(zone, c.entity.guid, guid, 10_000_000))

  defp wave_timers(zone), do: for({_, {:timer, :wave, ms}} <- actions(zone), do: ms)

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  defp faster(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  # The holdout's clock would bring the next wave to a busy machine before the last one is killed: it starts no timer of
  # 3 s or more from here on. (The 10 s after the last kill are 2 s at a fifth.)
  defp stop_clock(zone), do: hold_timers(zone, script(zone, "PathHoldout").id, 3_000)

  defp wave(zone, count), do: eventually(fn -> length(attackers(zone)) == count end, 20_000)

  test "the record has the client's event, and the waves of the recordings" do
    assert %{
             quest_id: @quest,
             event: 100,
             type: 0,
             world: @world,
             start: {:use, @terminal},
             initial_spawn_time: 1_000,
             max_time_between_waves: 35_000,
             max_event_time: 150_000,
             clear_pause_ms: 10_000,
             levels: {23, 23},
             ring: @ring,
             vigor?: true,
             loot?: false,
             through: {4519.0, -913.0, -789.5}
           } = h = QuestHoldouts.get(@defence)

    assert for(w <- h.waves, do: w.spawns) == List.duplicate([{@saboteur, 2}], 3)
    # The health on their plates in the recordings, 7.9k
    assert BezgelorWorld.CreatureProperties.max_health(@saboteur, 23) == 7_911
  end

  test "the terminal starts it: two saboteurs three times, and the last one's death does the step",
       %{
         id: id,
         zone: zone
       } do
    faster(0.2)
    on_quest(id, [0, 0])
    guid = enter_house(zone, id)

    use_terminal(zone, guid)
    assert eventually(fn -> quest(id).objectives == [1, 0] end, 5_000)
    assert_action(zone, {:talking_head, [^guid], {:text, @call, @avra}})
    assert eventually(fn -> creatures_of(zone, @ring, @house, 2.0) != [] end, 5_000)
    assert_action(zone, {:apply_aura, ^guid, @vigor})

    assert wave(zone, 2)
    stop_clock(zone)

    for left <- 2..0//-1 do
      assert wave(zone, 2), "#{left} waves to come after this one"

      for c <- attackers(zone) do
        assert c.entity.level == 23
        assert c.spawn_def[:no_loot]
        refute c.spawn_def[:experience] == false
      end

      assert quest(id).objectives == [1, 0]
      kill_all(zone, guid)
    end

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1]}, quest(id)) end, 5_000)
    assert eventually(fn -> creatures_of(zone, @ring, @house, 2.0) == [] end, 5_000)
    # The terminal stays for the next player.
    assert [_] = creatures_of(zone, @terminal, @terminal_at, 0.5)
    assert script_errors(zone) == []
  end

  test "they run through the door side by side, and at the player from there", %{
    id: id,
    zone: zone
  } do
    on_quest(id, [0, 0])
    guid = enter_house(zone, id)
    use_terminal(zone, guid)
    assert wave(zone, 2)
    came = Enum.sort(for c <- attackers(zone), do: c.entity.guid)

    ways = fn ->
      for {_, {:move_to, unit, {x, _, z}, _}} when is_integer(unit) <- actions(zone),
          unit in came,
          do: {unit, x, z}
    end

    assert eventually(fn -> length(ways.()) == 2 end, 5_000)
    assert Enum.sort(for {unit, _, _} <- ways.(), do: unit) == came
    [west, east] = Enum.sort(for {_, x, _} <- ways.(), do: x)
    # (the opening is some 2.5 m wide, about x 4519)
    assert west > 4518.0 and east < 4520.0 and east - west > 0.8
    for {_, _, z} <- ways.(), do: assert_in_delta(z, -789.5, 0.6)

    for unit <- came,
        do:
          assert(
            eventually(
              fn -> Enum.any?(actions(zone), &match?({_, {:engage, ^unit, [^guid]}}, &1)) end,
              5_000
            )
          )

    assert eventually(fn -> Enum.all?(attackers(zone), &(&1.ai.state == :combat)) end, 5_000)
  end

  test "nobody in the middle of the house draws them through the wall: they fight from the doorway on",
       %{id: id, zone: zone} do
    on_quest(id, [0, 0])
    guid = enter_house(zone, id)
    use_terminal(zone, guid)

    # (12 m is how far one notices a player of its level: from here that is some metres before the door)
    Instance.player_moved(zone, guid, @house, nil)
    assert wave(zone, 2)
    # Each is in a fight only once it was sent on from the doorway.
    sent_on? = fn unit ->
      Enum.any?(actions(zone), &match?({_, {:clear_flags, ^unit, [:passive]}}, &1))
    end

    fighting = fn -> for %{ai: %{state: :combat}} = c <- attackers(zone), do: c.entity.guid end

    assert eventually(
             fn ->
               now = fighting.()
               assert Enum.all?(now, sent_on?)
               length(now) == 2
             end,
             5_000
           )
  end

  test "one who is hit on the way to the door fights at once", %{id: id, zone: zone} do
    on_quest(id, [0, 0])
    guid = enter_house(zone, id)
    use_terminal(zone, guid)

    # (a timer of 1 s or more is held: the way to the door is some 1.05 s, so nobody is sent on at its end)
    run = eventually(fn -> script(zone, "PathHoldout") end, 5_000)
    assert wave(zone, 2)
    hold_timers(zone, run.id, 500)
    [one | _] = attackers(zone)
    damage(zone, one.entity.guid, guid, 10)
    hit = fn -> Enum.find(attackers(zone), &(&1.entity.guid == one.entity.guid)) end

    assert eventually(
             fn -> hit.().ai.state == :combat and hit.().ai.target_guid == guid end,
             3_000
           )
  end

  # The marker used to do the step for a player who had used the terminal and stood in the house.
  test "being in the house after the terminal does not do the quest: the attackers come, as after a lost run",
       %{
         id: id,
         zone: zone
       } do
    on_quest(id, [1, 0])
    enter_house(zone, id)
    assert wave(zone, 2)
    assert %{state: 1, objectives: [1, 0]} = quest(id)
  end

  test "the first wave comes 1 s after the start, the next 10 s after the last kill", %{
    id: id,
    zone: zone
  } do
    on_quest(id, [0, 0])
    guid = enter_house(zone, id)
    use_terminal(zone, guid)
    assert wave(zone, 2)
    assert 1_000 in wave_timers(zone)
    refute 10_000 in wave_timers(zone)
    kill_all(zone, guid)
    assert eventually(fn -> 10_000 in wave_timers(zone) end, 5_000)
    assert wave(zone, 2)
  end

  test "two players who both use the terminal share one run of two attackers a wave, and both have the quest",
       %{
         id: id,
         zone: zone
       } do
    faster(0.2)
    for i <- 0..1, do: on_quest(id + i, [0, 0])
    first = enter_house(zone, id)
    second = enter_house(zone, id + 1)
    use_terminal(zone, first)
    use_terminal(zone, second)

    for i <- 0..1,
        do: assert(eventually(fn -> quest(id + i).objectives == [1, 0] end, 5_000), "player #{i}")

    assert wave(zone, 2)
    stop_clock(zone)

    for _ <- 1..3 do
      assert wave(zone, 2)
      kill_all(zone, first)
    end

    for i <- 0..1,
        do: assert(eventually(fn -> quest(id + i).objectives == [1, 1] end, 8_000), "player #{i}")
  end

  test "a player who uses the terminal during another's run is in it", %{id: id, zone: zone} do
    for i <- 0..1, do: on_quest(id + i, [0, 0])
    first = enter_house(zone, id)
    use_terminal(zone, first)
    assert wave(zone, 2)
    second = enter_house(zone, id + 1)

    # The terminal is busy with who used it (its activate spell's SetBusy row), then free for the next.
    assert busy?(zone, second)
    use_terminal(zone, second)
    assert eventually(fn -> not busy?(zone, second) end, 10_000)
    assert quest(id + 1).objectives == [0, 0]
    use_terminal(zone, second)
    assert eventually(fn -> quest(id + 1).objectives == [1, 0] end, 8_000)
    # Avra Darkos' call is theirs too.
    assert eventually(
             fn ->
               Enum.any?(
                 actions(zone),
                 &match?({_, {:talking_head, [^second], {:text, @call, @avra}}}, &1)
               )
             end,
             5_000
           )

    faster(0.2)
    stop_clock(zone)

    for _ <- 1..3 do
      assert wave(zone, 2)
      kill_all(zone, first)
    end

    assert eventually(fn -> quest(id + 1).objectives == [1, 1] end, 8_000)
  end

  test "nobody stands in for Avra Darkos, and an achieved quest is handed in over the datachron",
       %{
         id: id,
         zone: zone
       } do
    for creature <- @avras, at <- [@house, {4534.357, -946.875, -630.253}] do
      assert creatures_of(zone, creature, at, 30.0) == []
    end

    on_quest(id, [1, 1], 2)
    guid = enter_house(zone, id)
    [reward | _] = for r <- Store.list(:quest_rewards), r.quest2Id == @quest, do: r.id
    Instance.quest_complete(zone, guid, @quest, reward, true)
    assert eventually(fn -> quest(id).state == 3 end, 5_000)
  end

  # Her spot in the town was the giver or the receiver of these too.
  test "every quest of hers is offered by a call, and handed in over the datachron or at another unit" do
    Relations.warm()

    for quest <- [5070, 5078, 5079, 5080, 5108, 5315] do
      {:ok, info} = Info.get(quest)
      calls = Communicator.delivering(quest)

      # (a server-started call has to have a zone to ring in)
      assert Enum.any?(
               calls,
               &(Bitwise.band(Map.get(&1, :flags, 0), 1) == 0 or Communicator.call_zone(&1) != nil)
             ),
             "#{quest} is offered"

      assert Info.communicator_received?(info) or Relations.receivers(quest) -- @avras != [],
             "#{quest} is handed in"
    end
  end

  test "Avra Darkos calls about Freedom at Snowshadow in the Junction Snowshadow Cave" do
    character = %{id: 9, level: 23, race: 1, class: 1, faction_id: 167}

    ring =
      &elem(
        PlayerQuests.zone_entered(%{character: character, quests: QuestLog.new(&1)}, @world, &2),
        1
      )

    assert 2201 in calls(ring.([], 1365))
    refute 2201 in calls(ring.([], 240))
    refute 2201 in calls(ring.([%{id: 5315, state: 1}], 1365))
  end

  defp calls(out) do
    for {:player, :server_communicator_message, data} <- out do
      {:ok, id, _} =
        BezgelorProtocol.PacketReader.read_bits(BezgelorProtocol.PacketReader.new(data), 15)

      id
    end
  end
end
