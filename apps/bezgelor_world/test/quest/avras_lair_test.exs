defmodule BezgelorWorld.Quest.AvrasLairTest do
  @moduledoc """
  "The Emissary" (5263, Whitevale, Exile; GitHub #3576, #2473, #2558, #2880): each of three agents took the player to
  Avra's Lair, but only that agent's step was done, so "Meet with Avra Darkos" never opened and nothing led out. In a
  recording of the live game one agent is enough, and the player is carried back after Avra's speech
  (`BezgelorWorld.Scripts.AvrasLair`). The hand-in of "Escape from Junction Snowshadow" (5112) goes the same way.
  """
  use BezgelorWorld.ScriptCase, async: false

  # A zone of world 51 can take minutes to load on a loaded machine, and one test waits out a way in for each agent.
  @moduletag timeout: 300_000

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.AvrasLair

  @quest 5263
  @go 40_565
  @leave 32_349
  @entrance 15_903
  @avra_place 15_949
  @avra 21_678
  @lair 1117
  @thermock_hold 240

  # {agent, his step, the quest that opens The Emissary there, where the player comes back to}
  @hubs [
    {21_688, 0, 5260, 15_882},
    {27_100, 1, 5162, 15_881},
    {27_101, 2, 5054, 15_883}
  ]

  # What Avra says to a player of each hub (LocalizedText).
  @speech %{
    15_882 => [186_680, 186_682, 186_687, 186_690, 186_691, 186_693, 186_694],
    15_881 => [186_698, 186_699, 186_700, 186_701, 186_702, 186_693, 186_694],
    15_883 => [186_719, 186_720, 186_721, 186_725, 186_726, 186_718, 186_727]
  }
  @blow 35_622
  @blackjacked 28_992
  @disable 12

  describe "one agent is enough" do
    for {_agent, step, opener, _back} <- @hubs do
      test "opened by #{opener}, the other two agents' steps are done with the accept" do
        {:ok, info} = Info.get(@quest)
        log = QuestLog.new([completed(unquote(opener))])
        {:ok, log, events} = QuestLog.add(log, info)

        expected = [1, 1, 1, 0, 0, 0] |> List.replace_at(unquote(step), 0)
        assert log.quests[@quest].objectives == expected

        # The client is told of the quest first, then of the steps.
        sent = for {:send, %module{} = p} <- events, do: {module, Map.get(p, :objective_index)}
        others = [0, 1, 2] |> List.delete(unquote(step))
        assert [{_state_change, nil} | steps] = sent
        assert Enum.map(steps, &elem(&1, 1)) == others
      end
    end

    test "with two of them completed one agent is left" do
      {:ok, info} = Info.get(@quest)
      {:ok, log, _} = QuestLog.add(QuestLog.new([completed(5054), completed(5162)]), info)
      assert log.quests[@quest].objectives == [1, 0, 1, 0, 0, 0]
    end

    test "a save with one agent done and the other two open goes on to Avra" do
      log = QuestLog.new([held([1, 0, 0, 0, 0, 0]), completed(5260)])
      assert log.quests[@quest].objectives == [1, 1, 1, 0, 0, 0]
      assert QuestLog.objective_active?(log, @quest, 3)
    end

    test "a save without any of the three quests keeps all three open" do
      log = QuestLog.new([held([0, 0, 0, 0, 0, 0])])
      assert log.quests[@quest].objectives == [0, 0, 0, 0, 0, 0]
    end

    test "a save with all three open keeps the agent of the quest that opened it" do
      log = QuestLog.new([held([0, 0, 0, 0, 0, 0]), completed(5162)])
      assert log.quests[@quest].objectives == [1, 0, 1, 0, 0, 0]
    end

    test "a save with two agents done and the third open goes on to Avra" do
      log = QuestLog.new([held([1, 1, 0, 0, 0, 0]), completed(5260)])
      assert log.quests[@quest].objectives == [1, 1, 1, 0, 0, 0]
    end

    test "a quest completed after the accept leaves the player's agent as it was" do
      log = QuestLog.new([held([1, 0, 1, 0, 0, 0]), completed(5162), completed(5260)])
      assert log.quests[@quest].objectives == [1, 0, 1, 0, 0, 0]

      log = QuestLog.new([held([1, 1, 0, 0, 0, 0]), completed(5054), completed(5260)])
      assert log.quests[@quest].objectives == [1, 1, 0, 0, 0, 0]
    end

    test "a save with one agent left stays as it is" do
      log = QuestLog.new([held([1, 0, 1, 0, 0, 0]), completed(5162)])
      assert log.quests[@quest].objectives == [1, 0, 1, 0, 0, 0]
    end
  end

  test "coming up to Avra does not do the step by itself" do
    refute ObjectiveRules.approach_unit?(@avra)
  end

  describe "in the zone" do
    setup do
      id = 72_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 51,
          instance_id: 848_000 + System.unique_integer([:positive]),
          load_timeout: 240_000,
          scripts: [{:map, :all, AvrasLair, nil}, {:creature, [@avra], AvrasLair.Avra, nil}]
        )

      {:ok, id: id, zone: zone}
    end

    test "every agent takes the player in and leads back to his own hub; Avra's speech does the steps",
         ctx do
      zone_pid = pid(ctx.zone)

      for {agent, step, _opener, back} <- @hubs do
        id = ctx.id + step + 1
        MemoryStore.reset(id)
        on_exit(fn -> MemoryStore.reset(id) end)
        MemoryStore.save_quest(id, held([1, 1, 1, 0, 0, 0] |> List.replace_at(step, 0)))

        guid = go_in(ctx.zone, id, agent)
        assert objectives(id) == [1, 1, 1, 0, 0, 0]
        arrive(ctx.zone, guid, @entrance, @lair)
        assert_action(ctx.zone, {:say, {:creature_id, 21_971}, _}, 5_000)
        refute Enum.any?(said(ctx.zone), &String.contains?(&1, "$("))
        assert [_avra] = spawned(ctx.zone, guid)

        # (Her speech lasts 46 s: the timers are held, and what the script asked for is read from its log.)
        asked = talk(ctx.zone, guid)
        assert objectives(id) == [1, 1, 1, 0, 0, 0]
        assert for({{:line, _, _}, _, text} <- asked, do: text) == @speech[back]

        assert [last_line] =
                 for({{:line, _, _}, ms, text} <- asked, text == List.last(@speech[back]), do: ms)

        assert [{_, ^last_line, _}] = for({{:met, _}, _, _} = t <- asked, do: t)
        assert [{_, _, ^back}] = for({{:move, _}, _, _} = t <- asked, do: t)

        fire(ctx.zone, {:met, guid}, nil)
        assert eventually(fn -> objectives(id) == [1, 1, 1, 1, 0, 0] end, 3_000)
        fire(ctx.zone, {:move, guid}, back)
        assert_receive {:teleport_to, location}, 3_000
        assert distance(location.position, at(back)) < 0.1

        arrive(ctx.zone, guid, back, @thermock_hold)
        assert eventually(fn -> quest(id).state == 2 end, 3_000), inspect(quest(id))
        assert eventually(fn -> spawned(ctx.zone, guid) == [] end, 3_000)
        release_timers(ctx.zone, script(ctx.zone, "AvrasLair").id)
        Instance.leave(ctx.zone, guid)
      end

      assert pid(ctx.zone) == zone_pid, "the zone went down on the way"
      assert script_errors(ctx.zone) == []
    end

    test "another hub's agent does the step that is open", ctx do
      MemoryStore.save_quest(ctx.id, held([0, 1, 1, 0, 0, 0]))
      go_in(ctx.zone, ctx.id, 27_100)
      assert objectives(ctx.id) == [1, 1, 1, 0, 0, 0]
    end

    test "the blow holds the player, until they are awake again", ctx do
      guid = in_lair(ctx, [1, 1, 1, 0, 0, 0])
      fire(ctx.zone, {:daze, guid}, nil)
      assert eventually(fn -> disabled?(ctx.zone, guid) end, 2_000), "the daze did not land"
      fire(ctx.zone, {:wake, guid}, nil)
      assert eventually(fn -> not disabled?(ctx.zone, guid) end, 2_000)
    end

    test "what follows the arrival waits for the client's loading screen", ctx do
      # (the test configuration has no such grace)
      Application.put_env(:bezgelor_world, :arrival_grace_ms, 60_000)
      on_exit(fn -> Application.put_env(:bezgelor_world, :arrival_grace_ms, 0) end)

      guid = in_lair(ctx, [1, 1, 1, 0, 0, 0])
      hold_timers(ctx.zone, script(ctx.zone, "AvrasLair").id, 0)
      # (a move within the world: the zone takes the player as arriving)
      Instance.player_relocated(ctx.zone, guid, at(@entrance), {0.0, 0.0, 0.0})
      fire(ctx.zone, {:come_to, guid}, :in)
      assert_action(ctx.zone, {:timer, {:come_to, ^guid}, 250, :in})
      refute Enum.any?(actions(ctx.zone), &match?({_, {:timer, {:boyd, ^guid}, _}}, &1))

      # They walk: the loading screen is gone.
      Instance.player_moved(ctx.zone, guid, shift(at(@entrance), -0.5), nil)
      Instance.player_moved(ctx.zone, guid, shift(at(@entrance), -5.0), nil)
      fire(ctx.zone, {:come_to, guid}, :in)
      assert_action(ctx.zone, {:timer, {:boyd, ^guid}, 3_000})
      assert_action(ctx.zone, {:timer, {:wake, ^guid}, 9_000})
    end

    # The client gives the lair's corridor and Thermock Hold one zone: no change of zone tells of the arrival.
    test "coming to in the hub ends the visit without a change of zone too", ctx do
      guid = in_lair(ctx, [1, 1, 1, 0, 0, 0])
      talk(ctx.zone, guid)
      fire(ctx.zone, {:met, guid}, nil)
      fire(ctx.zone, {:move, guid}, 15_882)
      assert_receive {:teleport_to, _}, 3_000
      Instance.player_relocated(ctx.zone, guid, at(15_882), {0.0, 0.0, 0.0})
      # (held, so fired by hand: the move has to have asked for it)
      assert_action(ctx.zone, {:timer, {:look, ^guid}, 4_000, :out})
      fire(ctx.zone, {:look, guid}, :out)

      assert eventually(fn -> quest(ctx.id).state == 2 end, 3_000), inspect(quest(ctx.id))
      refute is_map_key(script_state(ctx.zone, "AvrasLair"), guid)
      assert eventually(fn -> spawned(ctx.zone, guid) == [] end, 3_000)
    end

    test "a way in that arrives nowhere can be begun again", ctx do
      MemoryStore.save_quest(ctx.id, held([1, 1, 1, 0, 0, 0]))
      {x, y, z} = at(15_884)

      guid =
        enter(ctx.zone, connection(),
          id: ctx.id,
          position: {x, y, z + 3.0},
          character: [level: 24]
        )

      hold_timers(ctx.zone, script(ctx.zone, "AvrasLair").id)
      fire(ctx.zone, {:move, guid}, @entrance)
      assert scene(ctx.zone, guid) == :in
      assert_action(ctx.zone, {:timer, {:look, ^guid}, 12_000, :in})
      fire(ctx.zone, {:look, guid}, :in)
      assert %{^guid => %{scene: nil}} = script_state(ctx.zone, "AvrasLair")

      [boyd] = creatures_of(ctx.zone, 21_688, {x, y, z}, 6.0)
      say_yes(ctx.zone, guid, boyd.entity.guid, @go)
      assert eventually(fn -> scene(ctx.zone, guid) == :in end, 3_000)
    end

    test "a recall in the middle of her speech ends it", ctx do
      guid = in_lair(ctx, [1, 1, 1, 0, 0, 0])
      talk(ctx.zone, guid)
      # Thayd, on the same map.
      Instance.player_relocated(ctx.zone, guid, at(49_939), {0.0, 0.0, 0.0})
      Instance.zone_entered(ctx.zone, guid, 2548)

      assert eventually(
               fn -> not is_map_key(script_state(ctx.zone, "AvrasLair"), guid) end,
               3_000
             )

      assert eventually(fn -> spawned(ctx.zone, guid) == [] end, 3_000)
      assert_action(ctx.zone, {:cancel_timer, {:move, ^guid}})
      assert_action(ctx.zone, {:cancel_timer, {:met, ^guid}})
      assert objectives(ctx.id) == [1, 1, 1, 0, 0, 0]
    end

    test "a recall that changes no zone ends her speech with her next line", ctx do
      for hook <- [{:line, 5_500, 186_682}, {:met, nil, nil}] do
        MemoryStore.reset(ctx.id)
        guid = in_lair(ctx, [1, 1, 1, 0, 0, 0])
        talk(ctx.zone, guid)
        Instance.player_relocated(ctx.zone, guid, at(15_882), {0.0, 0.0, 0.0})

        case hook do
          {:line, ms, text} -> fire(ctx.zone, {:line, guid, ms}, text)
          {:met, _, _} -> fire(ctx.zone, {:met, guid}, nil)
        end

        assert eventually(
                 fn -> not is_map_key(script_state(ctx.zone, "AvrasLair"), guid) end,
                 3_000
               )

        assert eventually(fn -> spawned(ctx.zone, guid) == [] end, 3_000)
        assert objectives(ctx.id) == [1, 1, 1, 0, 0, 0]
        release_timers(ctx.zone, script(ctx.zone, "AvrasLair").id)
        Instance.leave(ctx.zone, guid)
      end
    end

    test "the Exit Guide leads out a player who has handed in 5112", ctx do
      MemoryStore.save_quest(ctx.id, %{id: 5112, state: 3, flags: 0, objectives: [], reset: nil})
      guide = {4459.5, -1066.7, -1183.5}

      guid =
        enter(ctx.zone, connection(),
          id: ctx.id,
          position: shift(guide, -3.0),
          character: [level: 24]
        )

      [unit] = creatures_of(ctx.zone, 33_465, guide, 3.0)
      say_yes(ctx.zone, guid, unit.entity.guid, @leave)
      assert_receive {:teleport_to, location}, 6_000
      assert distance(location.position, at(15_882)) < 0.1
    end

    test "after a new login in the lair Avra is there, for that player alone, and speaks", ctx do
      MemoryStore.save_quest(ctx.id, held([1, 1, 1, 0, 0, 0]))
      near = shift(at(@avra_place), 12.0)
      guid = enter(ctx.zone, connection(), id: ctx.id, position: near, character: [level: 24])
      # (the client reports Thermock Hold for some of the lair's rooms)
      Instance.zone_entered(ctx.zone, guid, @thermock_hold)
      assert eventually(fn -> length(spawned(ctx.zone, guid)) == 1 end, 3_000)
      Instance.player_moved(ctx.zone, guid, shift(at(@avra_place), 3.0), nil)
      assert_action(ctx.zone, {:say, {:spawned, {:avra, ^guid}}, {:text_id, 186_680}}, 3_000)

      # One who leaves the world takes her with them.
      Instance.leave(ctx.zone, guid)
      assert eventually(fn -> spawned(ctx.zone, guid) == [] end, 3_000)
    end

    test "a save with one agent's step open, in the lair: her last line does it with her own",
         ctx do
      # (saved with two agents done and the quest of the third completed)
      MemoryStore.save_quest(ctx.id, completed(5054))
      guid = in_lair(ctx, [1, 1, 0, 0, 0, 0])
      talk(ctx.zone, guid)
      fire(ctx.zone, {:met, guid}, nil)
      assert eventually(fn -> objectives(ctx.id) == [1, 1, 1, 1, 0, 0] end, 3_000)
    end

    test "one who met no agent has nothing done by her", ctx do
      guid = in_lair(ctx, [0, 0, 0, 0, 0, 0])
      talk(ctx.zone, guid)
      fire(ctx.zone, {:met, guid}, nil)
      Process.sleep(300)
      assert objectives(ctx.id) == [0, 0, 0, 0, 0, 0]
      assert script_errors(ctx.zone) == []
    end

    test "5112: Boyd's Yes does his step and takes the player to the Avra who takes the quest in",
         ctx do
      MemoryStore.save_quest(ctx.id, %{
        id: 5112,
        state: 1,
        flags: 2,
        objectives: [1, 1, 1, 1, 0],
        reset: nil
      })

      {x, y, z} = at(16_115)

      guid =
        enter(ctx.zone, connection(),
          id: ctx.id,
          position: {x, y, z + 3.0},
          character: [level: 24]
        )

      [boyd] = creatures_of(ctx.zone, 21_969, {x, y, z}, 5.0)
      say_yes(ctx.zone, guid, boyd.entity.guid, @go)
      assert_receive {:teleport_to, location}, 12_000
      assert distance(location.position, at(@entrance)) < 0.1

      assert eventually(fn -> MemoryStore.dump(ctx.id).quests[5112].state == 2 end, 3_000),
             inspect(MemoryStore.dump(ctx.id).quests[5112])

      arrive(ctx.zone, guid, @entrance, @lair)
      assert_action(ctx.zone, {:say, {:creature_id, 21_971}, _}, 5_000)
      assert [_] = creatures_of(ctx.zone, 21_972, at(@avra_place), 3.0)
      # (no Avra of The Emissary's beside her)
      assert creatures_of(ctx.zone, @avra, at(@avra_place), 40.0) == []
      assert [_] = creatures_of(ctx.zone, 33_465, {4459.5, -1066.7, -1183.5}, 3.0)
      assert script_errors(ctx.zone) == []
    end
  end

  test "the scripts are bound to Whitevale's map and to Avra" do
    assert Enum.any?(
             BezgelorWorld.Script.Registry.lookup(:map, 51),
             &(inspect(&1) =~ "AvrasLair")
           )

    assert Enum.any?(
             BezgelorWorld.Script.Registry.lookup(:creature, @avra),
             &(inspect(&1) =~ "AvrasLair.Avra")
           )
  end

  # -- helpers ---------------------------------------------------------------------------------------

  defp completed(id), do: %{id: id, state: 3, flags: 0, objectives: [], reset: nil}
  defp held(objectives), do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp go_in(zone, id, agent) do
    {:ok, info} = Info.get(@quest)
    step = Enum.find(info.objectives, &(&1.data == agent))
    {x, y, z} = at(hd(step.locations))
    guid = enter(zone, connection(), id: id, position: {x, y, z + 3.0}, character: [level: 24])
    [boyd] = creatures_of(zone, agent, {x, y, z}, 6.0)
    say_yes(zone, guid, boyd.entity.guid, @go)
    # Struck down first, by an agent who is still there, and only then taken in.
    assert_action(zone, {:cast, _, @blow, ^guid})
    refute MapSet.member?(Instance.hidden_units(zone, guid), boyd.entity.guid)
    assert_action(zone, {:apply_aura, ^guid, @blackjacked})
    refute_receive {:teleport_to, _}, 5_000
    assert_action(zone, {:packet, ^guid, %{text_id: 185_446}})
    assert_receive {:teleport_to, location}, 6_000
    assert distance(location.position, at(@entrance)) < 0.1
    guid
  end

  defp say_yes(zone, guid, unit, spell4_id) do
    :ok = Instance.activate_unit(zone, guid, unit)
    <<cast_id::little-32, _::binary>> = await_spell_start(spell4_id, 3_000)
    Instance.client_side_interaction(zone, guid, cast_id, 3)
    Instance.client_side_interaction(zone, guid, cast_id, 1)
  end

  defp arrive(zone, guid, location, world_zone) do
    Instance.player_moved(zone, guid, at(location), nil)
    Instance.zone_entered(zone, guid, world_zone)
  end

  defp at(location) do
    {:ok, w} = Store.get_world_location(location)
    {w.position0, w.position1, w.position2}
  end

  defp shift({x, y, z}, east), do: {x + east, y, z}
  defp distance({ax, ay, az}, {bx, by, bz}), do: abs(ax - bx) + abs(ay - by) + abs(az - bz)
  defp quest(id), do: MemoryStore.dump(id).quests[@quest]
  defp objectives(id), do: quest(id).objectives
  defp pid({w, i}), do: GenServer.whereis(Instance.via_tuple(w, i))
  defp scene(zone, guid), do: get_in(script_state(zone, "AvrasLair") || %{}, [guid, :scene])
  defp said(zone), do: for({_, {:say, _, text}} when is_binary(text) <- actions(zone), do: text)

  # A player's own Avra.
  defp spawned(zone, guid) do
    for c <- creatures_of(zone, @avra, at(@avra_place), 40.0),
        c.spawn_def[:only_for] == guid,
        do: c
  end

  defp in_lair(ctx, objectives) do
    MemoryStore.save_quest(ctx.id, held(objectives))

    guid =
      enter(ctx.zone, connection(), id: ctx.id, position: at(@entrance), character: [level: 24])

    Instance.zone_entered(ctx.zone, guid, @lair)
    assert eventually(fn -> length(spawned(ctx.zone, guid)) == 1 end, 3_000)
    guid
  end

  # The player comes up to Avra. Returns the timers of the talk, `{name, ms, data}`, all of them held.
  defp talk(zone, guid) do
    hold_timers(zone, script(zone, "AvrasLair").id, 0)
    Instance.player_moved(zone, guid, shift(at(@avra_place), 3.0), nil)
    assert eventually(fn -> scene(zone, guid) == :talk end, 3_000)

    log = for {_, action} <- actions(zone), do: action
    from = Enum.find_index(log, &match?({:timer, {:line, ^guid, 0}, _, _}, &1))

    for {:timer, name, ms, data} <- normal(Enum.drop(log, from)),
        elem(name, 1) == guid,
        do: {name, ms, data}
  end

  defp normal(log) do
    Enum.map(log, fn
      {:timer, name, ms} -> {:timer, name, ms, nil}
      action -> action
    end)
  end

  defp fire(zone, name, data), do: trigger(zone, "AvrasLair", :on_timer, [name, data])

  defp disabled?(zone, guid) do
    auras = :sys.get_state(pid(zone)).player_info[guid][:auras] || %{}

    Enum.any?(
      Map.values(auras),
      &(&1.spell4_id == @blackjacked and Map.get(&1, :cc_state) == @disable)
    )
  end
end
