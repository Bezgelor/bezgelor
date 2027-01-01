defmodule BezgelorWorld.Quest.FarsideQuestFightsTest do
  @moduledoc """
  The defence fights of ten quests of Farside (world 1421), five for each side: "To the Dishonor" (6164, 6496),
  "Element of Surprise" (6179, 6471), "Staying Hydrated" (7744) and "Surveyor Support" (7745), "No More Pellementals"
  (7940) and "Summoning Shutdown" (8006), "Showdown With Harlock" (6159) and "Showdown With Paxton" (6463). Each has a
  step of type 25 whose `data` is a PathSoldierEvent: without a record (`BezgelorData.QuestHoldouts`) the step was done
  by walking to its marker, and nobody came. The recordings show what starts each and who comes.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3]

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.GodMode
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.CreatureCombat

  @moduletag timeout: 600_000

  @farside 1421
  @exile 167
  @dominion 166

  # "To the Dishonor": Darktide Swarmers, Bodyguards, and a Dragoon at the end
  @duel_waves [[{28_505, 5}], [{28_508, 3}], [{28_505, 5}], [{44_459, 1}]]
  # "Element of Surprise": a Darkspur Swindler with two Chompers, or with a Mugger; the Safecrackers come 10 s after them
  @theft_waves [
    [{28_120, 1}, {29_710, 2}, {28_950, 1}],
    [{28_120, 1}, {28_948, 1}, {28_950, 2}],
    [{28_120, 1}, {29_710, 2}, {28_950, 2}]
  ]
  # The pioneers of the Crystalline Waste: Snapperlings, Sandhooves, and a Spinedragon at the end
  @waste_waves [[{38_712, 2}], [{38_713, 1}], [{38_713, 2}], [{38_714, 1}]]
  # The Flamewalkers' pits: Scorch-Foots, Embers among them, and Acolyte Smoke-Seeker at the end
  @pit_waves [
    [{38_658, 4}],
    [{38_658, 3}, {44_516, 1}],
    [{38_658, 2}, {44_516, 2}],
    [{38_675, 1}]
  ]

  # (`kind`: PathSoldierEventType; `first`: when the first wave comes, `vigor`: does who takes part get Vigor)
  @fights [
    %{
      quest: 6164,
      step: 9480,
      event: 250,
      kind: 0,
      start: :accept,
      waves: @duel_waves,
      first: 10_000,
      vigor: false,
      side: @exile
    },
    %{
      quest: 6496,
      step: 10_063,
      event: 250,
      kind: 0,
      start: :accept,
      waves: @duel_waves,
      first: 10_000,
      vigor: false,
      side: @dominion
    },
    %{
      quest: 6179,
      step: 9513,
      event: 228,
      kind: 8,
      start: {:use, 27_979},
      waves: @theft_waves,
      first: 6_000,
      vigor: true,
      side: @exile
    },
    %{
      quest: 6471,
      step: 9988,
      event: 270,
      kind: 8,
      start: {:use, 27_979},
      waves: @theft_waves,
      first: 6_000,
      vigor: true,
      side: @dominion
    },
    %{
      quest: 7744,
      step: 14_223,
      event: 412,
      kind: 1,
      start: {:use, 38_707},
      waves: @waste_waves,
      first: 5_000,
      vigor: true,
      side: @exile
    },
    %{
      quest: 7745,
      step: 14_267,
      event: 436,
      kind: 1,
      start: {:use, 38_710},
      waves: @waste_waves,
      first: 5_000,
      vigor: true,
      side: @dominion
    },
    %{
      quest: 7940,
      step: 14_246,
      event: 411,
      kind: 0,
      start: {:use, 38_659},
      waves: @pit_waves,
      first: 0,
      vigor: true,
      side: @exile
    },
    %{
      quest: 8006,
      step: 14_507,
      event: 438,
      kind: 0,
      start: {:use, 40_031},
      waves: @pit_waves,
      first: 0,
      vigor: true,
      side: @dominion
    },
    %{
      quest: 6159,
      step: 9933,
      event: 507,
      kind: 0,
      start: {:use, 43_720},
      waves: [[{27_395, 1}]],
      first: 0,
      vigor: false,
      side: @exile
    },
    %{
      quest: 6463,
      step: 9972,
      event: 508,
      kind: 0,
      start: {:use, 43_729},
      waves: [[{29_321, 1}]],
      first: 0,
      vigor: false,
      side: @dominion
    }
  ]
  # {who runs to the duel, where they stood as they gave the quest}
  @runners %{
    6164 => {44_154, {2915.2, -574.9, -6417.05}},
    6496 => {44_722, {2969.3, -574.7, -6464.6}}
  }
  @duel {2907.6, -576.1, -6512.0}
  @ironscale 72_186
  @field 29_728

  @success 9
  @fail_death 6
  @fail_leave 5
  # How long a test waits for what has to come (ms). Only one that fails waits that long: a busy machine is slow.
  @patience 30_000

  setup do
    id = 98_600_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the records" do
    for %{quest: quest} = fight <- @fights do
      @fight fight
      test "#{quest}: the client's event, what starts it and who comes as the recordings show" do
        %{step: step, event: event, kind: kind, start: start, first: first, vigor: vigor} = @fight
        plan = QuestHoldouts.get(step)

        assert plan,
               "quest #{@fight.quest}: step #{step} has no record, walking to its marker does it"

        assert %{
                 event: ^event,
                 type: ^kind,
                 start: ^start,
                 initial_spawn_time: ^first,
                 vigor?: ^vigor,
                 world: @farside
               } = plan

        # (10 s from a wave's last death to the next one's announcement in every recording that shows it)
        assert plan.clear_pause_ms == 10_000

        assert for(w <- plan.waves, do: Enum.sort(kinds(w.spawns))) ==
                 for(w <- @fight.waves, do: Enum.sort(w))
      end
    end

    test "walking to the place does none of them" do
      for f <- @fights, do: refute(ObjectiveRules.location_objective?(objective(f)), "#{f.quest}")
    end
  end

  describe "before it" do
    setup :zone

    test "who stands at the place on the step has to use what starts it: standing there does nothing",
         %{id: id, zone: zone} do
      # (the chest in the hold is a step of its own, the one before: the test of its fight looks at that)
      for {%{start: {:use, _}} = f, i} <- Enum.with_index(@fights), f.kind != 8 do
        on_step(id + i, f)
        on_exit(fn -> MemoryStore.reset(id + i) end)
        enter(zone, connection(), id: id + i, position: place(f), character: character(f))

        # (the script looks at the place every 2 s; on a server without the record the marker has done the step by then)
        assert eventually(fn -> noticed?(zone, f) or done?(id + i, f) end, @patience),
               "#{f.quest}: nobody looks at the place"

        refute done?(id + i, f), "#{f.quest}: standing there did the step"
      end

      assert script(zone, "PathHoldout") == nil
    end
  end

  describe "the fight" do
    setup :zone

    for %{quest: quest} = fight <- @fights, fight.kind != 8 do
      @fight fight
      test "#{quest}: every wave comes as recorded, and the last death does the step", %{
        id: id,
        zone: zone
      } do
        scale_time(0.2)
        f = with_camp(zone, @fight)
        guid = fighter(zone, id, f)
        begin(zone, guid, f)
        # (the clock's own next wave, 12 s here, could pass a slow machine's kills)
        stop_clock(zone)

        for {wave, i} <- Enum.with_index(f.waves) do
          assert next_wave() == {f.event, i}
          assert kinds(wave_units(zone, f, wave)) == Map.new(wave), "wave #{i + 1}"
          refute done?(id, f)
          kill(zone, guid, attackers(zone, f))
        end

        assert ending() == {f.event, @success}
        assert eventually(fn -> done?(id, f) end, @patience)
        assert script_errors(zone) == []
      end
    end

    for %{quest: quest} = fight <- @fights, fight.kind == 8 do
      @fight fight
      test "#{quest}: three waves come again and again, the thieves after the others, until the time is over",
           %{id: id, zone: zone} do
        scale_time(0.2)
        f = with_camp(zone, @fight)
        guid = fighter(zone, id, f)
        # (beside the chest, still shut)
        %{id: watch} = script(zone, "QuestHoldouts")
        for _ <- 1..3, do: Instance.scripts(zone, {:trigger, watch, :on_timer, [:check, nil]})
        assert script(zone, "PathHoldout") == nil
        begin(zone, guid, f)

        for i <- 0..3 do
          wave = Enum.at(f.waves, rem(i, 3))
          # (the window's number is the row's, and after the third they begin anew)
          assert next_wave() == {f.event, rem(i, 3)}
          others = Enum.reject(wave, &match?({28_950, _}, &1))

          assert kinds(wave_units(zone, f, others)) == Map.new(others),
                 "wave #{i + 1}: who comes first"

          assert kinds(wave_units(zone, f, wave)) == Map.new(wave), "wave #{i + 1}"

          # (the first thief's line, in the chat, 2 s after he has come)
          if i == 0,
            do:
              assert_action(zone, {:say, {:creature_id, 28_950}, {:text_id, 517_485}}, @patience)

          kill(zone, guid, attackers(zone, f))
        end

        killer = spawn_link(fn -> kill_on(zone, guid, f) end)
        assert ending(60_000) == {f.event, @success}
        Process.unlink(killer)
        Process.exit(killer, :kill)
        assert eventually(fn -> done?(id, f) end, @patience)
        assert script_errors(zone) == []
      end
    end

    for %{quest: quest} = fight <- @fights, fight.kind == 8 do
      @fight fight
      test "#{quest}: a thief runs in and walks out with the crystal", %{id: id, zone: zone} do
        scale_time(0.2)
        f = with_camp(zone, @fight)
        guid = fighter(zone, id, f)
        begin(zone, guid, f)
        wave_units(zone, f, hd(f.waves))
        kill(zone, guid, Enum.reject(attackers(zone, f), &(&1.entity.creature_id == 28_950)))

        thief =
          eventually(
            fn -> Enum.find(attackers(zone, f), &(&1.entity.creature_id == 28_950)) end,
            @patience
          )

        assert thief, "no thief comes"
        unit = thief.entity.guid
        own = CreatureCombat.running_pace(thief, System.monotonic_time(:millisecond)) * 0.8

        ways = fn ->
          for {_script, {:move_to, ^unit, to, pace}} <- actions(zone), do: {to, pace}
        end

        # (the film: 1.24, 1.27 and 1.25 m/s with it, about 8 before. The walk of most models is 3.0 m/s, 28950 has 0.8 of
        # a model's speed, and the carry spell 33304 takes half of that.)
        # (each order by itself: the script's log keeps only the last of its actions)
        %{places: places, exit: gate} = QuestHoldouts.get(f.step).items
        assert [{crystal, ^own}] = eventually(fn -> some(ways.()) end, @patience)
        assert crystal in for(place <- places, do: place.at)
        out = fn -> for {^gate, pace} <- ways.(), do: pace end
        assert [pace] = eventually(fn -> some(out.()) end, @patience)
        assert_in_delta pace, 1.2, 0.001

        # he is as fast as that on the ground, and is not sent again and again on his way
        from = spot(zone, unit, f)
        Process.sleep(2_000)
        assert_in_delta distance(from, spot(zone, unit, f)), 2.4, 0.4
        assert length(out.()) <= 1

        # a Snare takes its share of that
        snare(zone, unit, 0.5)

        assert eventually(fn -> Enum.any?(out.(), &(abs(&1 - 0.6) < 0.001)) end, 1_500),
               inspect(ways.())
      end
    end

    test "one that killed its player is fought again once what starts it is used again", %{
      id: id,
      zone: zone
    } do
      scale_time(0.2)
      f = with_camp(zone, fight(6159))
      guid = fighter(zone, id, f)
      begin(zone, guid, f)
      wave_units(zone, f, hd(f.waves))
      GodMode.set(guid, false)
      kill_player(zone, guid)
      assert ending() == {f.event, @fail_death}

      assert eventually(fn -> attackers(zone, f) == [] end, @patience),
             "the attacker stays after the fight"

      refute done?(id, f)

      :ok = Instance.resurrect(zone, guid, 1)

      assert eventually(
               fn -> match?({:ok, %{health: h}} when h > 0, Instance.get_entity(zone, guid)) end,
               @patience
             )

      GodMode.set(guid, true)
      assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      begin(zone, guid, f)
      kill(zone, guid, wave_units(zone, f, hd(f.waves)))
      assert ending() == {f.event, @success}
      assert eventually(fn -> done?(id, f) end, @patience)
    end

    test "one started by the accept begins at the ring, not 60 m off, and again for who left it and comes back",
         %{id: id, zone: zone} do
      scale_time(0.2)
      f = with_camp(zone, fight(6164))
      {_runner, giver} = @runners[6164]
      guid = fighter(zone, id, f, giver, [])
      assert {:ok, _} = Instance.quest_command(zone, guid, {:add, f.quest})
      assert script(zone, "PathHoldout") == nil
      walk(zone, guid, place(f))
      assert next_wave() == {f.event, 0}

      {x, y, z} = place(f)
      walk(zone, guid, {x + 120.0, y, z})
      assert ending() == {f.event, @fail_leave}
      assert eventually(fn -> attackers(zone, f) == [] end, @patience)
      walk(zone, guid, place(f))
      assert next_wave() == {f.event, 0}
    end
  end

  describe "the duel of To the Dishonor" do
    setup :zone

    for quest <- [6164, 6496] do
      @quest quest
      test "#{quest}: who gave the quest runs to Ironscale and speaks there; the duel's field stands until the fight is over",
           %{id: id, zone: zone} do
        scale_time(0.2)
        f = with_camp(zone, fight(@quest))
        {runner, giver} = @runners[@quest]
        guid = fighter(zone, id, f)
        begin(zone, guid, f)
        stop_clock(zone)

        [unit] = eventually(fn -> some(creatures_of(zone, runner, giver, 120.0)) end, @patience)
        assert distance(unit.spawn_position, giver) < 1.0
        assert [foe] = creatures_of(zone, @ironscale, @duel, 60.0)
        assert %{passive: true, invulnerable: true} = foe.script_flags

        for who <- [unit, foe],
            do:
              assert(
                eventually(fn -> distance(now_at(zone, who), @duel) < 5.0 end, @patience),
                "#{who.entity.creature_id} is not at the duel"
              )

        assert [_] = creatures_of(zone, @field, @duel, 5.0)

        # (each wave has a line of the one who ran, who is 95 m from where he was put by now)
        lines =
          for %{creature_id: ^runner, at_ms: 0} = l <- QuestHoldouts.get(f.step).lines, do: l

        for {wave, i} <- Enum.with_index(f.waves) do
          assert next_wave() == {f.event, i}
          assert [text] = for(%{on: {:wave, ^i}} = l <- lines, do: l.text_id)

          assert eventually(fn -> said?(zone, unit.entity.guid, text) end, @patience),
                 "#{runner} does not say #{text}"

          kill(zone, guid, wave_units(zone, f, wave))
        end

        assert ending() == {f.event, @success}
        # (he flees up the wall behind him)
        assert eventually(fn -> said?(zone, foe.entity.guid, 253_755) end, @patience),
               "Ironscale says nothing as he flees"

        assert eventually(fn -> elem(now_at(zone, foe), 1) > -566.0 end, @patience),
               "Ironscale does not flee"

        for creature <- [runner, @ironscale, @field],
            do:
              assert(
                eventually(fn -> creatures_of(zone, creature, @duel, 300.0) == [] end, 60_000),
                "#{creature} stays"
              )
      end
    end
  end

  describe "who and what stands there" do
    setup :zone

    test "each side's third group are the two of their own, and the first group's pioneer is not among them",
         %{zone: zone} do
      for {quest, people} <- [{7744, [38_707, 40_139]}, {7745, [38_710, 40_142]}],
          creature <- people do
        assert [_] = creatures_of(zone, creature, place(fight(quest)), 4.0), "#{creature}"
      end

      assert creatures_of(zone, 38_704, place(fight(7744)), 30.0) == []
      # (the first group's own, whom step 14220 counts)
      assert [_, _] = creatures_of(zone, 38_704, {4078.0, -943.0, -1608.0}, 200.0)
    end

    test "Harlock's gun lies at the Exiles' place and Paxton's at the Dominion's", %{zone: zone} do
      for {quest, gun} <- [{6159, 43_720}, {6463, 43_729}] do
        assert [_] = creatures_of(zone, gun, place(fight(quest)), 3.0), "#{gun}"
      end

      assert [_] = creatures_of(zone, 43_720, {0.0, 0.0, 0.0}, 100_000.0)
    end

    # (the archive's sights of the two who are fought; "Meet the Team" speaks with these at Arcanus Base)
    test "nobody stands beside the guns; Harlock and Paxton still stand at the base", %{
      zone: zone
    } do
      for {quest, man} <- [{6159, 27_369}, {6463, 29_320}] do
        assert creatures_of(zone, man, place(fight(quest)), 5.0) == [], "#{man}"
        assert [_ | _] = creatures_of(zone, man, {0.0, 0.0, 0.0}, 100_000.0)
      end
    end

    # (the archive's sights of the last wave's Dragoon, and of Durek and Ironscale on their ways: Spline2 7873, 7875 and 7876)
    test "the ring of the duel is empty before the fight", %{zone: zone} do
      for {creature, place, range} <- [
            {44_024, place(fight(6164)), 30.0},
            {50_149, place(fight(6164)), 45.0},
            {30_877, @duel, 60.0}
          ],
          do:
            assert(
              creatures_of(zone, creature, place, range) |> Enum.reject(&left_to_others?/1) == [],
              "#{creature}"
            )

      assert length(creatures_of(zone, 44_024, {0.0, 0.0, 0.0}, 100_000.0)) == 18
    end

    for {quest, console, prop} <- [{7940, 38_659, 2_404_206}, {8006, 40_031, 2_403_990}] do
      @quest quest
      @console console
      @prop prop
      test "#{quest}: the pit's console is the map's own, red before and after the fight and green while it runs",
           %{id: id, zone: zone} do
        scale_time(0.2)
        f = with_camp(zone, fight(@quest))
        assert [unit] = creatures_of(zone, @console, place(f), 30.0)
        assert unit.spawn_def[:active_prop_id] == @prop
        assert look(zone, @console, f) == 4
        guid = fighter(zone, id, f)
        begin(zone, guid, f)
        assert eventually(fn -> look(zone, @console, f) == 3 end, @patience)
        for wave <- f.waves, do: kill(zone, guid, wave_units(zone, f, wave))
        assert ending() == {f.event, @success}
        assert eventually(fn -> look(zone, @console, f) == 4 end, @patience)
      end
    end
  end

  defp zone(_context) do
    {:ok,
     zone:
       start_zone(
         world_id: @farside,
         instance_id: 893_000 + System.unique_integer([:positive]),
         load_timeout: 240_000,
         scripts:
           for({module, args} <- Registry.lookup(:map, @farside), do: {:map, :all, module, args})
       )}
  end

  defp fight(quest), do: Enum.find(@fights, &(&1.quest == quest))

  defp objective(f) do
    {:ok, info} = Info.get(f.quest)
    Enum.find(info.objectives, &(&1.id == f.step))
  end

  # The step's marker. (The fight in the hold is round its chest, 157 m from it.)
  defp place(f) do
    case QuestHoldouts.get(f.step) do
      %{position: position} ->
        position

      nil ->
        {:ok, w} = Store.get_world_location(hd(objective(f).locations))
        {w.position0, w.position1, w.position2}
    end
  end

  defp on_step(id, f) do
    {:ok, info} = Info.get(f.quest)
    at = Enum.find_index(info.objectives, &(&1.id == f.step))

    progress =
      for {o, i} <- Enum.with_index(info.objectives),
          do: if(i < at and not used_later?(o, f), do: Info.max_progress(o), else: 0)

    MemoryStore.save_quest(id, %{
      id: f.quest,
      state: 1,
      flags: 2,
      objectives: progress,
      checklist: %{},
      reset: nil
    })
  end

  # The step of using what starts the fight, where it is one of its own (ActivateEntity, 12).
  defp used_later?(%{type: 12, data: unit}, %{start: {:use, unit}}), do: true
  defp used_later?(_objective, _fight), do: false

  defp done?(id, f) do
    {:ok, info} = Info.get(f.quest)
    at = Enum.find_index(info.objectives, &(&1.id == f.step))
    quest = Enum.find(MemoryStore.load(id), &(&1.id == f.quest))
    quest != nil and Enum.at(quest.objectives, at) == 1
  end

  defp character(%{side: @exile}), do: [level: 34, faction_id: @exile, race: 1]
  defp character(%{side: @dominion}), do: [level: 34, faction_id: @dominion, race: 5]

  # A player on the step at the place, whom the attackers cannot kill.
  defp fighter(zone, id, f, position \\ nil, step \\ [:on_step]) do
    if step != [], do: on_step(id, f)

    guid =
      enter(zone, connection(),
        id: id,
        position: position || place(f),
        character: character(f),
        health: 5_000_000
      )

    GodMode.set(guid, true)
    on_exit(fn -> GodMode.set(guid, false) end)
    guid
  end

  # What starts it, as the player does it. (Who stands at the ring with the quest starts the one of the accept.)
  defp begin(_zone, _guid, %{start: :accept}), do: :ok

  defp begin(zone, guid, %{start: {:use, creature}} = f) do
    assert [_ | _] = units = creatures_of(zone, creature, place(f), 30.0),
           "#{creature} does not stand at the place"

    unit = Enum.min_by(units, &distance(&1.entity.position, place(f)))
    assert_offered(zone, guid, unit)
    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp stop_clock(zone) do
    assert run = eventually(fn -> script(zone, "PathHoldout") end, @patience), "no fight begins"
    hold_timers(zone, run.id, 3_000)
  end

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  # (who stood there before the fight is not of it: the Darkspur of the hold, and who the archive of sightings has there)
  defp attackers(zone, f) do
    for creature <- Enum.uniq(for w <- f.waves, {c, _} <- w, do: c),
        c <- creatures_of(zone, creature, place(f), 70.0),
        c.entity.health > 0,
        c.entity.guid not in Map.get(f, :camp, []),
        do: c
  end

  defp with_camp(zone, f), do: Map.put(f, :camp, for(c <- attackers(zone, f), do: c.entity.guid))

  # The living attackers, once as many as `wave` counts are there.
  defp wave_units(zone, f, wave) do
    count = wave |> Enum.map(&elem(&1, 1)) |> Enum.sum()

    assert eventually(fn -> length(attackers(zone, f)) == count end, @patience),
           "#{f.quest}: #{inspect(kinds(attackers(zone, f)))} instead of #{inspect(wave)}"

    attackers(zone, f)
  end

  defp kinds([{_, _} | _] = spawns),
    do: Enum.reduce(spawns, %{}, fn {c, n}, all -> Map.update(all, c, n, &(&1 + n)) end)

  defp kinds(units), do: Enum.frequencies_by(units, & &1.entity.creature_id)

  defp kill(zone, guid, units),
    do: for(c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000))

  defp kill_on(zone, guid, f) do
    kill(zone, guid, attackers(zone, f))
    Process.sleep(100)
    kill_on(zone, guid, f)
  end

  defp kill_player(zone, guid), do: Instance.update_entity(zone, guid, &%{&1 | health: 1})

  defp walk(zone, guid, position),
    do: Instance.player_moved(zone, guid, position, {0.0, 0.0, 0.0})

  defp noticed?(zone, f),
    do: Map.get((script_state(zone, "QuestHoldouts") || %{near: %{}}).near, f.step, []) != []

  defp said?(zone, guid, text),
    do: Enum.any?(actions(zone), &match?({_, {:say, ^guid, {_, ^text}}}, &1))

  # The StandState a unit is created in for who comes into view.
  defp look(zone, creature, f) do
    [%{spawn_def: spawn_def}] = creatures_of(zone, creature, place(f), 30.0)
    Enum.find_value(spawn_def[:stat_overrides] || [], &(&1.stat_id == 12 and &1.value))
  end

  # Where a unit is now, on its way too.
  defp now_at(zone, unit) do
    [c] =
      Enum.filter(
        creatures_of(zone, unit.entity.creature_id, @duel, 300.0),
        &(&1.entity.guid == unit.entity.guid)
      )

    CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
  end

  defp spot(zone, unit, f) do
    [c] = Enum.filter(attackers(zone, f), &(&1.entity.guid == unit))
    CreatureCombat.current_position(c, System.monotonic_time(:millisecond))
  end

  defp snare(zone, unit, share) do
    aura = %{snare: share, spell4_id: 0, expires_at: nil}
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))
    :sys.replace_state(pid, &put_in(&1.zone_creatures.creatures[unit][:auras][:snare], aura))
  end

  # Two more sights of Durek on his way, which another change takes out (#4423).
  defp left_to_others?(%{entity: %{creature_id: id, position: {x, _, z}}}),
    do: {id, round(x), round(z)} in [{50_149, 2912, -6417}, {50_149, 2907, -6512}]

  defp some([]), do: nil
  defp some(list), do: list

  defp distance({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp next_wave(timeout \\ @patience), do: two(:server_path_soldier_hold_out_next_wave, timeout)
  defp ending(timeout \\ @patience), do: two(:server_path_soldier_holdout_end, timeout)

  # The event (14 bits) and the number after it (32): the wave, or how it ended.
  defp two(opcode, timeout) do
    r = PacketReader.new(await_packet(opcode, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, number, _} = PacketReader.read_bits(r, 32)
    {event, number}
  end
end
