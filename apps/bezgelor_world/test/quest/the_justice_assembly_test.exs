defmodule BezgelorWorld.Quest.TheJusticeAssemblyTest do
  @moduledoc """
  "The Justice Assembly" (4784, Algoroc, GitHub #4292). Three hostile thugs stood at Kain's Camp for good, came back a
  minute after their death, and the wounded Judge Kain of the time after the attack did not exist. A recording of the final
  client shows a cutscene on the talk with Kain, a holdout of three waves
  (`BezgelorData.QuestHoldouts`), and Kain and Justice Graybank wounded on the ground from then until "The Next Steps"
  (4789) is handed in.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.QuestHoldouts
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.JudgeKainLosesAnArm
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Context
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.QuestHoldouts, as: Script

  @quest 4784
  @next 4789
  @step 6634
  @event 93
  @tracked 242
  @kain 17_215
  @graybank 17_633
  @lying_kain 17_557
  @lying_graybank 17_671
  @arm 34_932
  @thug 17_558
  @butcher 17_559
  @grifter 17_560
  @attackers [@thug, @butcher, @grifter]
  @camp {3861.0, -996.0, -3864.0}
  # (in reach of the cutscene's audience, too far for the script's own look, which starts a holdout for who stands there)
  @near_by {3891.0, -996.0, -3864.0}
  @far_away {4084.0, -1052.0, -3954.0}
  @waves [
    %{@grifter => 1, @thug => 1},
    %{@grifter => 1, @thug => 2},
    %{@butcher => 1, @grifter => 1, @thug => 1}
  ]

  @standing [@kain, @graybank]
  @lying [@lying_kain, @lying_graybank]
  @success 9
  @cinematic_ended 3
  @patience 30_000

  describe "the record" do
    test "three waves of the client's event, started by the talk with Judge Kain, after the cutscene" do
      assert %{
               quest_id: @quest,
               event: @event,
               world: 51,
               start: {:talk, @kain},
               start_after_ms: after_ms,
               public_event: @tracked,
               loot?: false,
               initial_spawn_time: 5_000,
               max_time_between_waves: 30_000,
               max_event_time: 300_000
             } = h = QuestHoldouts.get(@step)

      assert for(
               w <- h.waves,
               do: Enum.reduce(w.spawns, %{}, fn {c, n}, m -> Map.update(m, c, n, &(&1 + n)) end)
             ) == @waves

      # (the first attackers are there 0.5 to 0.9 s before the cutscene ends, whose first picture comes 2.1 s after the talk)
      assert (2_100 + JudgeKainLosesAnArm.duration_ms() - after_ms - h.initial_spawn_time) in 500..900
    end
  end

  describe "the cutscene" do
    setup do
      viewer = %{guid: 1, name: "Scripted", position: @camp}
      c = JudgeKainLosesAnArm.build(viewer)
      {:ok, c: c, packets: Cinematic.packets(c, viewer)}
    end

    test "fourteen takes, each played by every actor and seen by its own camera", %{c: c, packets: packets} do
      starts = [0, 2_300, 6_167, 12_700, 16_400, 18_733, 21_133, 25_567, 27_367, 28_267, 29_267, 29_900, 33_067, 40_167]

      effects =
        [11_096, 11_097, 11_098, 15_318, 15_319, 15_320, 15_321, 15_322, 18_572, 18_190, 18_573, 18_574, 18_575, 18_576]

      assert for(%World.ServerCinematicCameraAttach{} = a <- packets, do: {a.attach_id, a.delay}) == Enum.zip(7..20, starts)

      assert Enum.sort(Enum.map(c.actors, & &1.creature_id)) == [73_047, 73_048, 73_049, 73_050, 73_051, 73_052, 75_145]

      for %{unit_id: id} <- c.actors do
        assert for(%World.ServerCinematicVisualEffectAdd{unit_id: ^id} = e <- packets, do: {e.visual_effect_id, e.delay}) ==
                 Enum.zip(effects, starts)
      end
    end

    test "one Judge Kain at a time: the one without his arm from the explosion on", %{c: c, packets: packets} do
      [kain, armless] = for creature <- [73_048, 73_049], do: Cinematic.get_actor(c, creature).unit_id

      looks = fn id ->
        for(%World.ServerCinematicActorVisibility{unit_id: ^id} = v <- packets, do: {v.delay, v.hide}) |> Enum.sort()
      end

      assert looks.(kain) == [{30_700, true}]
      assert looks.(armless) == [{0, true}, {30_700, false}]
    end
  end

  describe "at Kain's Camp" do
    setup do
      BezgelorWorld.Quest.Relations.warm()
      BezgelorWorld.Quest.ObjectiveRules.pass_through_units()
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
      scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: 51,
          instance_id: 870_000 + System.unique_integer([:positive]),
          scripts: scripts,
          load_timeout: 60_000
        )

      {:ok, zone: zone, id: 84_000 + 10 * System.unique_integer([:positive])}
    end

    test "nobody hostile waits there, and standing there starts nothing", %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      check(zone)
      assert seen(zone, guid) == Enum.sort(@standing)
      assert alive(zone) == []

      # The cutscene's own explosion and grenade, captured where it plays, are not in the player's world.
      info = state(zone).player_info[guid]

      assert [_, _] =
               props =
               for(
                 c <- [73_052, 75_145],
                 u <- creatures_of(zone, c, @camp, 30.0),
                 do: u.entity.guid
               )

      assert Enum.all?(props, &Instance.unseen?(info, &1))
      assert %{scenes: none, waiting: waiting} = script_state(zone, "QuestHoldouts")
      assert none == %{} and MapSet.size(waiting) == 0
    end

    @tag timeout: 180_000
    test "the talk plays the cutscene, then come three waves; the last death does the step", %{
      zone: zone,
      id: id
    } do
      guid = come(zone, id, [1, 0, 0])
      [kain] = for u <- creatures_of(zone, @kain, @camp, 20.0), do: u.entity.guid
      talk(zone, guid)
      assert_action(zone, {:fade, ^guid}, @patience)
      # (his client would light him up as one to use again)
      assert_action(
        zone,
        {:packet, ^guid, %World.ServerUnitInUse{unit_id: ^kain, in_use: true}},
        @patience
      )

      assert_action(zone, {:cinematic, ^guid, JudgeKainLosesAnArm}, @patience)
      # (the two on their feet are not in its picture)
      assert seen(zone, guid) == []
      assert script(zone, "PathHoldout") == nil
      assert tracked(zone) == [guid]
      # (a second click does not play it again)
      talk(zone, guid)
      assert count(zone, &match?({:timer, {:begin, @step}, _, _}, &1)) == 1
      assert count(zone, &match?({:cinematic, _, _}, &1)) == 1

      win(zone, guid)
      assert ending() == {@event, @success}

      assert eventually(
               fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end,
               @patience
             )

      assert tracked(zone) == []

      # Kain and Graybank stay on the ground, with the arm to hand the quest in at, and nobody comes back.
      assert eventually(fn -> seen(zone, guid) == Enum.sort([@arm | @lying]) end, @patience),
             inspect(seen(zone, guid))

      assert alive(zone) == []
      assert script_errors(zone) == []
    end

    test "while it runs they lie on the ground and do not stand there too", %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      begin_at_once(zone, guid)
      wave(zone, 0)
      assert seen(zone, guid) == Enum.sort(@lying)
      # (nobody fights the two of the defence, and they fight nobody)
      own =
        for c <- @lying,
            %{script_flags: %{} = flags} <- creatures_of(zone, c, @camp, 30.0),
            do: flags

      assert [%{passive: true, invulnerable: true}, %{passive: true, invulnerable: true}] = own

      # The two of the defence lie as those who stay there do, so nobody turns round at the victory.
      for c <- @lying do
        yaws = for u <- creatures_of(zone, c, @camp, 30.0), do: elem(u.entity.rotation, 0)
        assert [a, b] = yaws
        assert_in_delta :math.cos(a - b), 1.0, 0.001
      end
    end

    test "the holdout waits for everybody who still watches, and begins at once when all have skipped",
         %{zone: zone, id: id} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      other = come(zone, id + 1, [1, 1, 0], at: @near_by)
      guid = come(zone, id, [1, 0, 0])
      bystander = come(zone, id + 2, [1, 0, 0], at: @near_by)
      talk(zone, guid)
      for who <- [guid, other], do: assert_action(zone, {:cinematic, ^who, JudgeKainLosesAnArm}, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:cinematic, ^bystander, _}}, &1))

      # Each of the two reads Kain's words in the chat, under his name.
      for who <- [guid, other], do: assert eventually(fn -> said_to(zone, who) end, @patience) == {20, "Judge Kain", "Keep your eyes open. It's quiet in these hills... too quiet."}
      assert said_to(zone, bystander) == nil

      Instance.cinematic_state(zone, guid, @cinematic_ended)
      refute eventually(fn -> script(zone, "PathHoldout") end, 1_500)
      # (what Throg and Kain were still to say is not said to who has skipped it, and to nobody at the end)
      assert lines_left(zone, guid) == [] and lines_left(zone, other) != []
      Instance.cinematic_state(zone, other, @cinematic_ended)
      assert eventually(fn -> script(zone, "PathHoldout") end, 5_000)
      assert lines_left(zone, other) == []
      assert script_errors(zone) == []
    end

    test "who talks to Kain just after another one sees it too, and the holdout waits for them", %{zone: zone, id: id} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      [first, second, third] = for n <- 0..2, do: come(zone, id + n, [1, 0, 0])
      talk(zone, first)
      assert_action(zone, {:cinematic, ^first, JudgeKainLosesAnArm}, @patience)
      talk(zone, second)
      # (the end of the first one's picture is not the second's, whose screen is black)
      trigger(zone, "QuestHoldouts", :on_cinematic_end, [second, JudgeKainLosesAnArm])
      # (put off: begun anew, from the second talk)
      begins = fn -> count(zone, &match?({:timer, {:begin, @step}, _, _}, &1)) end
      assert begins.() == 2
      # Too late to see it, and to put the holdout off again (a tenth of the 10 s; the first talk is 1.7 s old).
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.1)
      talk(zone, third)
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      assert begins.() == 2
      assert count(zone, &match?({:fade, ^third}, &1)) == 0

      Instance.cinematic_state(zone, first, @cinematic_ended)
      refute script(zone, "PathHoldout")
      assert_action(zone, {:cinematic, ^second, JudgeKainLosesAnArm}, @patience)
      for who <- [first, second], do: assert(count(zone, &match?({:cinematic, ^who, _}, &1)) == 1)
      refute eventually(fn -> script(zone, "PathHoldout") end, 1_500)
      Instance.cinematic_state(zone, second, @cinematic_ended)
      assert eventually(fn -> script(zone, "PathHoldout") end, 5_000)
      assert script_errors(zone) == []
    end

    test "when the one who talked to Kain leaves, it begins for the other who saw the cutscene", %{zone: zone, id: id} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      other = come(zone, id + 1, [1, 1, 0], at: @near_by)
      guid = come(zone, id, [1, 0, 0])
      talk(zone, guid)
      for who <- [guid, other], do: assert_action(zone, {:cinematic, ^who, JudgeKainLosesAnArm}, @patience)
      Instance.leave(zone, guid)
      refute eventually(fn -> script(zone, "PathHoldout") end, 1_000)
      Instance.cinematic_state(zone, other, @cinematic_ended)
      assert eventually(fn -> script(zone, "PathHoldout") end, 5_000)
      assert script_errors(zone) == []
    end

    test "the tracker keeps who is dead or a little away while the defence runs", %{zone: zone, id: id} do
      [dead, away] = for n <- 1..2, do: come(zone, id + n, [1, 1, 0], at: @near_by)
      fighter = come(zone, id, [1, 0, 0])
      guids = [fighter, dead, away]
      talk(zone, fighter)
      for who <- guids, do: assert_action(zone, {:cinematic, ^who, JudgeKainLosesAnArm}, @patience)
      for who <- guids, do: Instance.cinematic_state(zone, who, @cinematic_ended)
      hold_waves(zone)
      wave(zone, 0)
      :ok = BezgelorWorld.GodMode.set(dead, false)
      assert {:ok, :killed} = Instance.death_admin(zone, dead, :kill)
      Instance.update_entity(zone, away, &%{&1 | position: {3931.0, -996.0, -3864.0}})
      check(zone)
      assert tracked(zone) == Enum.sort(guids)
    end

    test "Graybank's bubble comes from the one on the ground whom the player is sent", %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      begin_at_once(zone, guid)
      wave(zone, 0)
      h = QuestHoldouts.get(@step)
      line = Enum.find(h.lines, &(&1.text_id == 194_528)) |> Map.put(:to, [guid])
      z = state(zone)
      units = [_, _] = for u <- creatures_of(zone, @lying_graybank, @camp, 30.0), do: u.entity.guid

      # (whichever of the two comes first in the zone's map)
      for sent <- units do
        info = Map.merge(z.player_info[guid], %{gated_units: MapSet.new(), hidden_units: MapSet.new(), script_hidden: MapSet.new(units -- [sent])})
        ctx = %Context{z: put_in(z.player_info[guid], info), now: System.monotonic_time(:millisecond)}
        assert Script.by_onlooker(line, h, ctx).by == sent
      end
    end

    test "where one of two skips, the attackers wait for the other's picture to end, and come once", %{zone: zone, id: id} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.25)
      other = come(zone, id + 1, [1, 1, 0], at: @near_by)
      guid = come(zone, id, [1, 0, 0])
      talk(zone, guid)
      for who <- [guid, other], do: assert_action(zone, {:cinematic, ^who, JudgeKainLosesAnArm}, @patience)
      Instance.cinematic_state(zone, guid, @cinematic_ended)

      # (a quarter of the 41.35 s after the talk; the scene came after a quarter of 1.7 s)
      refute eventually(fn -> script(zone, "PathHoldout") || alive(zone) != [] end, 5_000)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      hold_waves(zone)
      wave(zone, 0)

      # (the other's picture ends after the start, as it does by itself: nothing begins anew)
      Instance.cinematic_state(zone, other, @cinematic_ended)
      assert script(zone, "PathHoldout").id == run.id
      assert count(zone, &match?({:start_script, {:quest_holdout, @step}, _, _}, &1)) == 1
      assert script_errors(zone) == []
    end

    @tag timeout: 180_000
    test "a second player who comes when the first is done meets Kain on his feet and plays it too",
         %{zone: zone, id: id} do
      first = come(zone, id, [1, 1, 1], state: 2)
      second = come(zone, id + 1, [1, 0, 0])
      assert seen(zone, first) == Enum.sort([@arm | @lying])
      assert seen(zone, second) == Enum.sort(@standing)

      begin_at_once(zone, second)
      win(zone, second)
      assert eventually(fn -> match?(%{state: 2}, quest(id + 1)) end, @patience)
      assert eventually(fn -> seen(zone, second) == Enum.sort([@arm | @lying]) end, @patience)
      assert quest(id) == %{quest(id) | state: 2, objectives: [1, 1, 1]}
      assert seen(zone, first) == Enum.sort([@arm | @lying])
    end

    test "a passer-by without the quest sees the two on their feet, and no tracker entry", %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      MemoryStore.reset(id + 1)
      on_exit(fn -> MemoryStore.reset(id + 1) end)
      passer_by = enter_again(zone, id + 1)
      assert seen(zone, passer_by) == Enum.sort(@standing)
      talk(zone, guid)
      assert_action(zone, {:cinematic, ^guid, JudgeKainLosesAnArm}, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:cinematic, ^passer_by, _}}, &1))
      assert tracked(zone) == [guid]
      assert Enum.sort(@standing) -- seen(zone, passer_by) == []
    end

    test "who leaves right after the victory has the step done", %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      begin_at_once(zone, guid)
      # (at its real length, so that it is not over before the player has gone)
      win(zone, guid, fn -> Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0) end)
      assert ending() == {@event, @success}
      assert quest(id).objectives == [1, 1, 0]
      # (Kain does not stand there again until it is)
      refute @kain in seen(zone, guid)
      Instance.leave(zone, guid)
      assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end, 1_000)
      assert enter_again(zone, id) == guid
      # (the two of the defence lie there some seconds more, where those who stay do)
      assert eventually(fn -> seen(zone, guid) == Enum.sort([@arm | @lying]) end, @patience)
      assert script_errors(zone) == []
    end

    test "they lie there until The Next Steps is handed in", %{zone: zone, id: id} do
      MemoryStore.reset(id)
      save(id, @next, 2, [1])
      guid = come(zone, id, [1, 1, 1], state: 3, reset: false)
      assert seen(zone, guid) == Enum.sort([@arm | @lying])

      save(id + 1, @next, 3, [1])
      later = come(zone, id + 1, [1, 1, 1], state: 3, reset: false)
      assert seen(zone, later) == []
    end

    test "who had talked to Kain before this, or logs in on the defence, is given it at the camp",
         %{zone: zone, id: id} do
      guid = come(zone, id, [1, 1, 0])
      assert seen(zone, guid) == Enum.sort(@standing)
      check(zone)
      assert_action(zone, {:cinematic, ^guid, JudgeKainLosesAnArm}, @patience)
      assert eventually(fn -> script(zone, "PathHoldout") end, @patience)
    end

    test "one who logs out in the middle of it finds it again, in the same zone", %{
      zone: zone,
      id: id
    } do
      guid = come(zone, id, [1, 0, 0])
      begin_at_once(zone, guid)
      wave(zone, 0)
      pid = zone_pid(zone)
      Instance.leave(zone, guid)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      assert eventually(fn -> tracked(zone) == [] end, @patience)
      assert alive(zone) == []

      script = hold_script(zone)
      assert enter_again(zone, id) == guid
      assert quest(id).objectives == [1, 1, 0]
      assert seen(zone, guid) == Enum.sort(@standing)
      starts_on_the_talk(zone, guid, script)
      assert zone_pid(zone) == pid
      assert script_errors(zone) == []
    end

    test "who leaves before the cutscene takes no black screen along, and nothing waits for them",
         %{zone: zone, id: id} do
      Application.put_env(:bezgelor_world, :holdout_time_scale, 1.0)
      guid = come(zone, id, [1, 0, 0])
      talk(zone, guid)
      assert_action(zone, {:fade, ^guid}, @patience)
      Instance.leave(zone, guid)
      assert_action(zone, {:fade_end, ^guid}, @patience)
      assert eventually(fn -> tracked(zone) == [] end, @patience)
      assert %{scenes: none, waiting: waiting} = script_state(zone, "QuestHoldouts")
      assert none == %{} and MapSet.size(waiting) == 0
      left = for {kind, @step, _} <- script(zone, "QuestHoldouts").timers, do: kind
      assert left == [] and {:begin, @step} not in script(zone, "QuestHoldouts").timers
      assert script_errors(zone) == []
    end

    test "a lost one leaves the quest open; Kain stands there again and the talk starts it anew",
         %{zone: zone, id: id} do
      guid = come(zone, id, [1, 0, 0])
      begin_at_once(zone, guid)
      wave(zone, 0)
      Instance.update_entity(zone, guid, &%{&1 | position: @far_away})
      assert {@event, reason} = ending()
      assert reason != @success
      assert eventually(fn -> tracked(zone) == [] and alive(zone) == [] end, @patience)
      assert quest(id).objectives == [1, 1, 0]

      script = hold_script(zone)
      Instance.update_entity(zone, guid, &%{&1 | position: @camp})
      assert eventually(fn -> seen(zone, guid) == Enum.sort(@standing) end, @patience)
      starts_on_the_talk(zone, guid, script)
      assert script_errors(zone) == []
    end
  end

  # -- helpers ----------------------------------------------------------------------------------------------

  defp come(zone, id, objectives, opts \\ []) do
    if Keyword.get(opts, :reset, true), do: MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    save(id, @quest, opts[:state] || 1, objectives)
    guid = enter_again(zone, id, opts[:at] || @camp)
    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp enter_again(zone, id, at \\ @camp),
    do:
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 8, class: 4],
        health: 5_000_000
      )

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))

  # (the client says it talks to a unit without an activate spell: ClientEntityInteract)
  defp talk(zone, guid) do
    [kain] = creatures_of(zone, @kain, @camp, 20.0)
    Instance.entity_interact(zone, guid, kain.entity.guid)
    # (it has happened when the zone answers next)
    script(zone, "QuestHoldouts")
  end

  # The talk, and the cutscene skipped.
  defp begin_at_once(zone, guid) do
    talk(zone, guid)
    assert_action(zone, {:cinematic, ^guid, JudgeKainLosesAnArm}, @patience)
    Instance.cinematic_state(zone, guid, @cinematic_ended)
    hold_waves(zone)
  end

  # The next wave does not come by its own clock while the test looks at one.
  defp hold_waves(zone),
    do: hold_timers(zone, eventually(fn -> script(zone, "PathHoldout") end, @patience).id, 3_000)

  # The script without its own look at who stands there, so that only the talk can start it; `starts_on_the_talk/3` then
  # fires what the talk has set.
  defp hold_script(zone) do
    %{id: script} = script(zone, "QuestHoldouts")
    hold_timers(zone, script, 0)
    script
  end

  defp starts_on_the_talk(zone, guid, script) do
    refute @step in script_state(zone, "QuestHoldouts").waiting
    talk(zone, guid)
    assert @step in script_state(zone, "QuestHoldouts").waiting
    trigger(zone, "QuestHoldouts", :on_timer, [{:begin, @step}, guid])
    assert script(zone, "PathHoldout")
    release_timers(zone, script)
  end

  defp count(zone, match?), do: Enum.count(actions(zone), fn {_script, action} -> match?.(action) end)

  # The first chat line under a name this player was sent, as {channel, name, words}.
  defp said_to(zone, guid) do
    Enum.find_value(actions(zone), fn
      {_, {:packet, to, %World.Chat.ServerChat{} = c}} -> if guid in to, do: {c.channel_type, c.from_name, c.text}
      _ -> nil
    end)
  end

  defp lines_left(zone, guid),
    do: for({:line, @step, {_i, ^guid}} = timer <- script(zone, "QuestHoldouts").timers, do: timer)

  defp check(zone), do: trigger(zone, "QuestHoldouts", :on_timer, [:check, nil])

  # Kills the three waves, each of which is the one the recording shows.
  defp win(zone, guid, before_last \\ fn -> :ok end) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    hold_timers(zone, run.id, 3_000)

    for {_wave, i} <- Enum.with_index(@waves) do
      units = wave(zone, i)
      if i == length(@waves) - 1, do: before_last.()
      for unit <- units, do: damage(zone, unit.entity.guid, guid, 10_000_000)
    end
  end

  # The attackers of a wave, once they are all there.
  defp wave(zone, i) do
    wave = Enum.at(@waves, i)

    assert eventually(
             fn -> Enum.frequencies_by(alive(zone), & &1.entity.creature_id) == wave end,
             @patience
           ),
           "wave #{i}: #{inspect(Enum.map(alive(zone), & &1.entity.creature_id))}"

    alive(zone)
  end

  defp alive(zone),
    do: for(c <- @attackers, u <- creatures_of(zone, c, @camp, 60.0), u.ai.state != :dead, do: u)

  # Which of the people of the camp this player's client has, one entry for each unit.
  defp seen(zone, guid) do
    info = state(zone).player_info[guid]

    Enum.sort(
      for c <- [@arm | @standing ++ @lying],
          u <- creatures_of(zone, c, @camp, 30.0),
          not Instance.unseen?(info, u.entity.guid),
          do: c
    )
  end

  # Whose tracker has "Kain's Arrival".
  defp tracked(zone) do
    case state(zone).public_events.events[@tracked] do
      %{status: :active, members: members} -> members |> Map.keys() |> Enum.sort()
      _ -> []
    end
  end

  defp state(zone), do: GenServer.call(via(zone), :get_state)
  defp zone_pid(zone), do: GenServer.whereis(via(zone))
  defp via({world, instance}), do: Instance.via_tuple(world, instance)

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end
end
