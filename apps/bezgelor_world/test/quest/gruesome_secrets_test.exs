defmodule BezgelorWorld.Quest.GruesomeSecretsTest do
  @moduledoc """
  "Gruesome Secrets" (5630, Hycrest Cemetery, #2062): investigating the corpse beside Agent Marcus starts a holdout
  of four waves (PathSoldierEvent 156). Its marker did the step, so walking up to him was enough and nobody came.
  The rules every quest holdout shares are in `BezgelorWorld.Quest.QuestHoldoutsTest`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.{Caster, Unit}

  @quest 5630
  @step 8314
  @event 156

  @marcus 24_351
  @corpse 24_398
  @masked 24_367
  @mysterious 24_368
  @rodaeus 24_369
  # Master Rodaeus after the victory, and who comes for him
  @prisoner 24_369
  @guard 13_028

  @points %{
    northeast: 17_939,
    southeast: 17_940,
    northwest: 17_941,
    southwest: 17_942
  }

  @waves [
    [{@masked, :northeast}, {@masked, :southeast}, {@mysterious, :southwest}],
    [{@masked, :northeast}, {@mysterious, :northwest}, {@mysterious, :southeast}],
    [
      {@masked, :northeast},
      {@masked, :southeast},
      {@mysterious, :northwest},
      {@mysterious, :southwest}
    ],
    [{@masked, :southeast}, {@mysterious, :northeast}, {@rodaeus, :northwest}]
  ]

  @success 9
  @patience 30_000

  setup do
    id = 89_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 22), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 22,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  test "the points are the client's own, round the step's marker" do
    h = QuestHoldouts.get(@step)
    assert h.event == @event and h.world == 22

    for {%{from: from}, expected} <- Enum.zip(h.waves, @waves), {x, z} <- from do
      assert Enum.any?(expected, fn {_, side} -> near_point?({x, z}, side) end)
    end
  end

  test "walking up to Marcus does not do the step; the corpse brings four waves, and their end does",
       %{
         id: id,
         zone: zone
       } do
    scale_time(0.2)
    # (a place is credited to who comes to it: from outside its 15 m, on foot)
    {x, y, z} = place()
    guid = arrive(zone, id, {x + 25.0, y, z + 1.0})
    Instance.player_moved(zone, guid, {x + 2.0, y, z + 1.0}, {0.0, 0.0, 0.0})
    Process.sleep(3_000)
    assert Enum.at(objectives(id), 2) == 0
    refute_received {:sent, :server_path_soldier_holdout_status, _, _}

    investigate(zone, guid)

    for {expected, index} <- Enum.with_index(@waves) do
      assert next_wave() == {@event, index}
      units = attackers(zone, length(expected))
      assert Enum.sort(for u <- units, do: {u.entity.creature_id, side(u)}) == Enum.sort(expected)
      # (at Agent Marcus nobody strikes)
      assert Enum.uniq(for u <- units, do: u.ai.target_guid) == [guid]
      assert Enum.at(objectives(id), 2) == 0, "wave #{index}"
      # (read while it runs: the victory completes every optional step)
      assert Enum.at(objectives(id), 1) == 1, "the corpse is investigated"
      for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
    end

    assert ending() == {@event, @success}

    assert eventually(fn -> Enum.at(objectives(id), 2) == 1 end, @patience),
           inspect(objectives(id))

    assert [%{entity: %{health: health}}] = creatures_of(zone, @marcus, place(), 5.0)
    assert health > 0
    assert script_errors(zone) == []
  end

  # (9:37.0 "Incoming!", 9:37.4 the first of them, 9:38.6 Master Rodaeus)
  test "their leader comes 1.2 s after the two others of his wave, who can be dead by then", %{id: id, zone: zone} do
    h = QuestHoldouts.get(@step)
    assert for(n <- 0..3, do: Holdout.late_ms(h, n)) == [[0, 0, 0], [0, 0, 0], [0, 0, 0, 0], [0, 0, 1_200]]
    assert for(n <- 0..3, do: Holdout.wave_delay_ms(h, n)) == [1_000, 750, 500, 500]

    scale_time(0.2)
    guid = arrive(zone, id)
    investigate(zone, guid)

    for {expected, index} <- Enum.with_index(Enum.take(@waves, 3)) do
      assert next_wave() == {@event, index}
      units = attackers(zone, length(expected))
      # (the clock is held from here, so that he comes only when he is sent: the two are dead by then)
      if index == 2, do: hold_timers(zone, run(zone).id, 200)
      for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
    end

    trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
    assert next_wave() == {@event, 3}
    assert_action(zone, {:timer, {:attackers, 3, 100}, 100, [_, _]}, @patience)
    assert_action(zone, {:timer, {:attackers, 3, 340}, 340, [_]}, @patience)
    [leader] = for {_, {:timer, {:attackers, 3, 340}, _, [leader]}} <- actions(zone), do: leader
    two = attackers(zone, 2)
    assert Enum.sort(for u <- two, do: u.entity.creature_id) == [@masked, @mysterious]
    for u <- two, do: damage(zone, u.entity.guid, guid, 10_000_000)
    refute_receive {:sent, :server_path_soldier_holdout_end, _, _}, 1_000
    assert Enum.at(objectives(id), 2) == 0

    trigger(zone, "PathHoldout", :on_timer, [{:attackers, 3, 340}, [leader]])
    [rodaeus] = attackers(zone, 1)
    assert rodaeus.entity.creature_id == @rodaeus
    damage(zone, rodaeus.entity.guid, guid, 10_000_000)
    assert ending() == {@event, @success}
  end

  test "Marcus speaks as the recording has him: in bubbles, and of their leader in the chat too",
       %{
         id: id,
         zone: zone
       } do
    scale_time(0.2)
    guid = arrive(zone, id)
    assert_action(zone, {:say, {:creature_id, @marcus}, {:line, 204_836}}, @patience)
    investigate(zone, guid)
    assert_action(zone, {:say, {:creature_id, @marcus}, {:line, 618_054}}, @patience)
    assert_action(zone, {:say, {:creature_id, @marcus}, {:line, 618_055}}, @patience)

    for {expected, index} <- Enum.with_index(@waves) do
      assert next_wave() == {@event, index}

      if index == 1,
        do: assert_action(zone, {:say, {:creature_id, @marcus}, {:line, 217_869}}, @patience)

      if index == 3,
        do: assert_action(zone, {:say, {:creature_id, @marcus}, {:text_id, 217_872}}, @patience)

      for u <- attackers(zone, length(expected)),
          do: damage(zone, u.entity.guid, guid, 10_000_000)
    end
  end

  test "Marcus looks at the corpse", %{zone: zone} do
    [marcus] = creatures_of(zone, @marcus, place(), 5.0)
    [corpse] = creatures_of(zone, @corpse, place(), 5.0)
    {mx, _, mz} = marcus.entity.position
    {cx, _, cz} = corpse.entity.position
    # (a unit's forward is -Z at yaw 0)
    assert_in_delta elem(marcus.entity.rotation, 0), :math.atan2(mx - cx, mz - cz), 0.1
  end

  # Creature2ActionText 227 (the assassins) and 228 (Master Rodaeus), which the extracted tables do not have.
  test "what is shouted, and how often, is the client's" do
    assert for(
             c <- QuestHoldouts.get(@step).cries,
             do: {c.on, c.creature_ids, c.chance, c.text_ids}
           ) == [
             {:fight, [@masked, @mysterious], 40, [303_389, 303_390, 303_391, 303_392]},
             {:death, [@masked, @mysterious], 50, [303_393, 303_394, 303_395, 303_396]},
             {:kill, [@masked, @mysterious], 60, [303_397, 303_398, 303_399, 303_400]},
             {:fight, [@rodaeus], 100, [303_401]},
             {:kill, [@rodaeus], 100, [303_402]}
           ]
  end

  test "a player who has not met Marcus yet is taken in once that is done, not before", %{
    id: id,
    zone: zone
  } do
    scale_time(0.2)
    on_exit(fn -> MemoryStore.reset(id + 1) end)
    first = arrive(zone, id)
    {x, y, z} = place()
    second = arrive(zone, id + 1, {x + 30.0, y, z}, [0, 0, 0, 0])
    investigate(zone, first)
    assert next_wave() == {@event, 0}
    refute MapSet.member?(script_state(zone, "PathHoldout").participants, second)

    # (coming to Marcus does the first step)
    Instance.player_moved(zone, second, {x + 1.0, y, z + 2.0}, {0.0, 0.0, 0.0})

    assert eventually(
             fn -> MapSet.member?(script_state(zone, "PathHoldout").participants, second) end,
             @patience
           )
  end

  test "after the victory Rodaeus gets up where he fell, a guard comes for him, and both walk off",
       %{
         id: id,
         zone: zone
       } do
    scale_time(0.2)
    guid = arrive(zone, id)
    # (somebody else is there, an Exile)
    {x, y, z} = place()
    {at_other, faction} = {{x + 4.0, y, z + 4.0}, 167}
    enter(zone, listener(:other), id: id + 1, position: at_other, character: [level: 14, faction_id: faction])
    body = win(zone, guid)

    assert_action(zone, {:spawn, @prisoner, _, %{only_for: ^guid, faction: 219}}, @patience)

    # Nobody can fight him, though his row is an attacker's.
    [him] = eventually(fn -> living_prisoner(zone) end, @patience)
    unit = Unit.from_creature(him)

    for faction <- [166, 167],
        do: refute(Caster.damageable?(unit, %{type: :player, faction: faction, reputation: %{}}))

    [at] = for {_, {:spawn, @prisoner, at, %{only_for: ^guid}}} <- actions(zone), do: at
    # (he stands bent, as a wounded man, and puts his claws away: the emote does both)
    assert_action(
      zone,
      {:emote, {:spawned, {:leaver, @step, @prisoner, ^guid}}, 101, :silent},
      @patience
    )

    refute at == hd(QuestHoldouts.get(@step).leavers).at
    # (his body goes as he gets up)
    assert_action(zone, {:despawn, ^body}, @patience)

    assert_action(zone, {:spawn, @guard, _, %{only_for: ^guid, faction: 219}}, @patience)
    # (their player's own copies say it)
    assert_action(zone, {:say, [{:spawned, {:leaver, @step, @guard, ^guid}}], {:text_id, 120_400}}, @patience)
    assert_action(zone, {:say, [{:spawned, {:leaver, @step, @prisoner, ^guid}}], {:text_id, 219_352}}, @patience)

    for who <- [@prisoner, @guard] do
      assert eventually(fn -> creatures_of(zone, who, place(), 60.0) == [] end, @patience),
             "#{who}"
    end

    # (the others who fell stay dead)
    assert for(id <- [@masked, @mysterious], c <- creatures_of(zone, id, place(), 70.0), c.entity.health > 0, do: id) == []

    # Each speaks after he has come.
    log = for {_, action} <- actions(zone), do: action

    for {who, text} <- [{@guard, 120_400}, {@prisoner, 219_352}] do
      came = Enum.find_index(log, &match?({:spawn, ^who, _, %{only_for: _}}, &1))
      said = Enum.find_index(log, &match?({:say, [{:spawned, {:leaver, @step, ^who, ^guid}}], {:text_id, ^text}}, &1))
      assert came < said, "#{who}"
    end

    # Each goes to his place and stops there: the way at his speed, and the stop (8.9 s and 5.9 s) at a fifth.
    assert {to, 5.0, ms} = first_leg(log, @guard)
    [from] = for {:spawn, @guard, from, _} <- log, do: from
    assert_in_delta ms, 1_000 * distance(from, to) / 5.0 + 1_180, 2

    assert {to, 3.0, ms} = first_leg(log, @prisoner)
    walk = 1_000 * distance(at, to) / 3.0
    assert_in_delta ms, walk + 1_780, 2

    # He walks bent: an effect on him while he walks, sent to his player alone; the guard walks as he is.
    assert [{first_walk, [handle]}, {second_walk, [handle]}] =
             for {:timer, {:gait_over, {:leaver, _, @prisoner, ^guid}}, ms, handles} <- log, do: {ms, handles}

    assert_in_delta first_walk, walk, 2
    assert_in_delta second_walk, 5_003, 2
    [prisoner, prisoner] = bent(for {:sent, :server_spell_visual_list_add, data, _} <- mailbox(), do: data)
    assert prisoner == him.entity.guid
    assert bent(for {:other, :server_spell_visual_list_add, data} <- mailbox(), do: data) == []

    # (the end of the last walk can reach the player a moment after the prisoner has gone)
    ends = fn -> for {:sent, :server_spell_visual_effect_remove_list, data, _} <- mailbox(), do: taken_off(data) end
    assert eventually(fn -> length(ends.()) >= 2 end, @patience)
    assert ends.() == [[handle], [handle]]

    assert script_errors(zone) == []
  end

  test "a body too far off is not where the prisoner gets up: he would come late for the rest", %{
    id: id,
    zone: zone
  } do
    # (from the record's own distance he is at his place no more than 0.1 s after his line begins)
    [%{body_within_m: far, path: [%{speed: speed} | _]} = leaver | _] = QuestHoldouts.get(@step).leavers
    [line] = for %{on: :won, creature_id: @prisoner} = l <- QuestHoldouts.get(@step).lines, do: l
    assert leaver.appear_ms + leaver.leave_ms + 1_000 * far / speed <= line.at_ms + 100

    # (any body lies too far here)
    change_plan(fn h ->
      %{h | leavers: for(l <- h.leavers, do: if(l.body, do: %{l | body_within_m: 0.0}, else: l))}
    end)

    scale_time(0.2)
    body = win(zone, arrive(zone, id))
    at = hd(QuestHoldouts.get(@step).leavers).at
    assert_action(zone, {:spawn, @prisoner, ^at, _}, @patience)
    assert_action(zone, {:despawn, ^body}, @patience)
  end

  describe "what the attackers shout" do
    # Every chance certain, so that who shouts is not a matter of luck; or none, with the tag.
    setup context do
      chance = context[:chance] || 100
      plan = change_plan(fn h -> %{h | cries: for(c <- h.cries, do: %{c | chance: chance})} end)
      {:ok, plan: plan}
    end

    @tag chance: 0
    test "nothing where the chance is none", %{id: id, zone: zone, plan: plan} do
      scale_time(0.2)
      guid = arrive(zone, id)
      investigate(zone, guid)
      assert next_wave() == {@event, 0}
      units = attackers(zone, 3)
      for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
      assert next_wave() == {@event, 1}
      attackers(zone, 3)

      ours =
        for {_, {:say, who, {:line, text}}} <- actions(zone), text in all_texts(plan), do: who

      assert ours == []
    end

    test "nobody twice when the next wave comes while they live", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      scale_time(0.2)
      guid = arrive(zone, id)
      investigate(zone, guid)
      assert next_wave() == {@event, 0}
      first = for u <- attackers(zone, 3), do: u.entity.guid
      # (the clock is held: the next wave is sent by hand)
      trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
      assert next_wave() == {@event, 1}
      all = for u <- attackers(zone, 6), do: u.entity.guid

      assert eventually(fn -> all -- shouted(zone, all, texts(plan, :fight)) == [] end, @patience)
      assert Enum.sort(shouted(zone, first, texts(plan, :fight))) == Enum.sort(first)
    end

    test "the very last to die has its last words too", %{id: id, zone: zone, plan: plan} do
      scale_time(0.2)
      guid = arrive(zone, id)
      investigate(zone, guid)

      for {expected, index} <- Enum.with_index(@waves) do
        assert next_wave() == {@event, index}

        units =
          Enum.sort_by(attackers(zone, length(expected)), &(&1.entity.creature_id != @rodaeus))

        for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
        last = List.last(units).entity.guid

        assert eventually(
                 fn -> shouted(zone, [last], texts(plan, :death)) == [last] end,
                 @patience
               ),
               "wave #{index}"
      end
    end

    test "each once as it comes, and all but their leader as they die", %{
      id: id,
      zone: zone,
      plan: plan
    } do
      scale_time(0.2)
      guid = arrive(zone, id)
      investigate(zone, guid)

      for {expected, index} <- Enum.with_index(@waves) do
        assert next_wave() == {@event, index}
        units = attackers(zone, length(expected))
        ours = for u <- units, do: u.entity.guid

        assert eventually(
                 fn -> Enum.sort(shouted(zone, ours, texts(plan, :fight))) == Enum.sort(ours) end,
                 @patience
               ),
               "wave #{index}"

        for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
        mortal = for u <- units, u.entity.creature_id != @rodaeus, do: u.entity.guid

        assert eventually(
                 fn ->
                   Enum.sort(shouted(zone, ours, texts(plan, :death))) == Enum.sort(mortal)
                 end,
                 @patience
               ),
               "wave #{index}"
      end
    end

    test "who kills a player says so", %{id: id, zone: zone, plan: plan} do
      scale_time(0.2)
      guid = arrive(zone, id)
      investigate(zone, guid)
      assert next_wave() == {@event, 0}
      units = attackers(zone, 3)
      ours = for u <- units, do: u.entity.guid
      # (his health goes to 1: the next blow is the last)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert eventually(fn -> length(shouted(zone, ours, texts(plan, :kill))) == 1 end, @patience)
    end
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp place, do: QuestHoldouts.get(@step).position

  # On the quest, beside Agent Marcus, whom coming here met (8313).
  defp arrive(zone, id), do: arrive(zone, id, beside())

  defp beside do
    {x, y, z} = place()
    {x + 2.0, y, z + 1.0}
  end

  defp arrive(zone, id, at, objectives \\ [1, 0, 0, 0]) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 14, faction_id: 166]
      )

    :ok = Instance.update_entity(zone, guid, &%{&1 | health: 5_000_000, max_health: 5_000_000})
    guid
  end

  defp investigate(zone, guid) do
    [corpse] = creatures_of(zone, @corpse, place(), 5.0)
    Instance.activate_unit(zone, guid, corpse.entity.guid)
    # (the clock's next wave comes 6 s after the last here: a slow machine must not meet it)
    hold_timers(zone, run(zone).id, 3_000)
  end

  # The step's plan changed for one test.
  defp change_plan(change) do
    plan = change.(QuestHoldouts.get(@step))
    key = {QuestHoldouts, :index}
    index = :persistent_term.get(key)
    on_exit(fn -> :persistent_term.put(key, index) end)

    :persistent_term.put(key, %{
      index
      | all: [plan | Enum.reject(index.all, &(&1.objective_id == @step))],
        by_objective: Map.put(index.by_objective, @step, plan)
    })

    plan
  end

  # All four waves killed: the body of Master Rodaeus.
  defp win(zone, guid) do
    investigate(zone, guid)

    bodies =
      for {expected, index} <- Enum.with_index(@waves) do
        assert next_wave() == {@event, index}
        units = attackers(zone, length(expected))
        for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
        for u <- units, u.entity.creature_id == @rodaeus, do: u.entity.guid
      end

    assert ending() == {@event, @success}
    [body] = List.flatten(bodies)
    body
  end

  # Where somebody who leaves goes first, how fast, and the time until he goes on.
  defp first_leg(log, who) do
    at = Enum.find_index(log, &match?({:move_to, {:spawned, {:leaver, _, ^who, _}}, _, _}, &1))
    {:move_to, {:spawned, tag}, to, speed} = Enum.at(log, at)
    {:timer, ^tag, ms, _} = log |> Enum.drop(at) |> Enum.find(&match?({:timer, ^tag, _, _}, &1))
    {to, speed, ms}
  end

  defp living_prisoner(zone) do
    case for(c <- creatures_of(zone, @prisoner, place(), 70.0), c.entity.health > 0, do: c) do
      [] -> nil
      units -> units
    end
  end

  # The units a list of effects puts VisualEffect 7019 on.
  defp bent(packets) do
    for data <- packets,
        r = PacketReader.new(data),
        {:ok, 1, r} <- [PacketReader.read_bits(r, 32)],
        {:ok, _handle, r} = PacketReader.read_bits(r, 32),
        {:ok, unit, r} = PacketReader.read_bits(r, 32),
        {:ok, 7019, _} <- [PacketReader.read_bits(r, 17)],
        do: unit
  end

  # The handles of the effects a packet takes off.
  defp taken_off(data) do
    {:ok, count, r} = PacketReader.read_bits(PacketReader.new(data), 32)

    {handles, _} =
      Enum.map_reduce(1..count//1, r, fn _, r ->
        {:ok, handle, r} = PacketReader.read_bits(r, 32)
        {handle, r}
      end)

    handles
  end

  defp mailbox do
    {:messages, messages} = Process.info(self(), :messages)
    messages
  end

  # A connection whose packets come to the test as `{name, opcode, data}`.
  defp listener(name) do
    test = self()
    spawn_link(fn -> listen(test, name) end)
  end

  defp listen(test, name) do
    receive do
      {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {name, opcode, data})
      _ -> :ok
    end

    listen(test, name)
  end

  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)

  defp run(zone) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    run
  end

  defp attackers(zone, count) do
    living = fn ->
      for id <- [@masked, @mysterious, @rodaeus],
          c <- creatures_of(zone, id, place(), 70.0),
          c.entity.health > 0,
          do: c
    end

    assert eventually(fn -> length(living.()) == count end, @patience),
           "#{length(living.())} of #{count}"

    living.()
  end

  defp side(unit) do
    {x, _, z} = unit.spawn_position
    Enum.find_value(@points, fn {side, _} -> if near_point?({x, z}, side), do: side end)
  end

  defp near_point?({x, z}, side) do
    {:ok, w} = BezgelorData.Store.get_world_location(@points[side])
    abs(w.position0 - x) < 0.1 and abs(w.position2 - z) < 0.1
  end

  defp texts(plan, on), do: for(%{on: ^on} = c <- plan.cries, t <- c.text_ids, do: t)

  defp all_texts(plan), do: for(c <- plan.cries, t <- c.text_ids, do: t)

  # Those of `guids` who said one of `texts` in a bubble, once for each time.
  defp shouted(zone, guids, texts),
    do:
      for(
        {_, {:say, guid, {:line, text}}} <- actions(zone),
        guid in guids,
        text in texts,
        do: guid
      )

  defp objectives(id) do
    with %{objectives: objectives} <- Enum.find(MemoryStore.load(id), &(&1.id == @quest)),
         do: objectives
  end

  defp next_wave, do: numbers(await_packet(:server_path_soldier_hold_out_next_wave, @patience))
  defp ending, do: numbers(await_packet(:server_path_soldier_holdout_end, @patience))

  # The event (14 bits) and the number after it: the wave, or the result.
  defp numbers(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, number, _} = PacketReader.read_bits(r, 32)
    {event, number}
  end

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end
end
