defmodule BezgelorWorld.Quest.BrawnAndBrainsTest do
  @moduledoc """
  "Brawn and Brains" (9183, Dominion, The Defile, #1470, report 1390): its two steps, "Activate the Portable Generator
  and defend Epsilon Squad scientists at the fourth resonance pillar" (17859) and the Gamma Squad's at the fifth (17860),
  name the Defend events 581 and 582. Nothing of them was spawned and each step's marker did it on arrival. A recording
  of the retail quest (Mirta, Let's Play Wildstar - 1 to 50 - Dominion - Part 36, 2018) shows a holdout at each pillar
  (`BezgelorData.QuestHoldouts`): using the generator starts it, the squad's three scientists beam in round it and are
  the window's health rings, three waves come, the scientists cry out as they come and cheer at the victory, then run
  off. The Exile version (9177: the Alpha Team at the second pillar, 16615, and the Beta Team at the third, 16616) has
  no recording; its records mirror the Dominion ones.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.{ClientOracle, CreatureView, PacketReader}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.{DesignedSpawns, PropBindings}
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.PlayerQuests

  @world 1061

  # {quest, step, event, generator, its marker, the squad, the attackers' rows (none: they beam in at the place), the waves}
  @fourth {9183, 17_859, 581, 56_101, 44_195, [57_220, 57_218, 57_213], [44_165, 44_166, 44_167],
           [
             %{62_742 => 2},
             %{62_742 => 1, 62_741 => 1},
             %{56_382 => 1, 62_741 => 1}
           ]}
  @fifth {9183, 17_860, 582, 56_102, 44_194, [57_221, 57_216, 57_219], [44_174, 44_175, 44_176],
          [
            %{63_755 => 1, 63_756 => 1},
            %{63_755 => 1, 63_754 => 1},
            %{63_754 => 1, 63_759 => 1}
          ]}
  @second {9177, 16_615, 574, 56_099, 43_349, [57_191, 57_192, 57_194], [],
           [
             %{62_742 => 2},
             %{62_742 => 1, 62_741 => 1},
             %{56_382 => 1, 62_741 => 1}
           ]}
  @third {9177, 16_616, 575, 56_100, 49_907, [57_190, 57_193, 57_196], [43_359, 43_360, 43_361],
          [
            %{62_744 => 1, 62_743 => 1},
            %{62_743 => 1, 63_724 => 1},
            %{63_724 => 1, 65_130 => 1}
          ]}
  @steps [@fourth, @fifth, @second, @third]

  # Who calls on the Datachron, the prerequisite that shows the generators, and the player's faction, per quest
  @caller %{9183 => 55_078, 9177 => 54_823}
  @shown %{9183 => 26_699, 9177 => 25_966}
  @faction %{9183 => 166, 9177 => 167}

  # The map's own Portable Generator at each pillar, which the unit is bound to: {the prop's id, its place, its turn (yaw,
  # pitch, roll: on its side)}. The one of the fifth pillar lies 1.3 m from the step's marker.
  @props %{
    56_101 => {6_066_913, {4072.3066, -995.3466, -4852.3794}, {-2.335241, -0.101848, -1.570796}},
    56_102 => {6_066_973, {4192.7114, -995.3978, -4761.876}, {-0.580726, -0.050218, -1.570796}},
    56_099 => {6_067_010, {4137.479, -995.3499, -4937.5078}, {2.657779, -0.088103, -1.570796}},
    56_100 => {6_067_002, {4255.3784, -995.4091, -4847.8462}, {0.747662, -0.065474, -1.570796}}
  }

  @success 9
  @patience 30_000

  describe "the data" do
    test "each step is a holdout started at its pillar's generator, not its marker" do
      for {quest, step, event, generator, marker, _, _, _} <- @steps do
        {:ok, info} = Info.get(quest)
        objective = Enum.find(info.objectives, &(&1.id == step))
        assert %{type: 25, data: ^event} = objective
        refute ObjectiveRules.event_stand_in?(objective)

        h = QuestHoldouts.get(step)
        assert h.start == {:use, generator}

        # ("[Holdout Buff] Vigor", in the player's buffs on the recording of 9183; 9177 mirrors it)
        assert h.vigor?
        assert h.at_marker?
        assert distance(h.position, marker(marker)) < 0.1
      end
    end

    test "walking to the pillars does not do the steps" do
      for {quest, markers} <- [{9183, [44_195, 44_194]}, {9177, [43_349, 49_907]}] do
        player = %{
          character: %{id: nil, level: 50, race: 1, class: 1, faction_id: @faction[quest]},
          quests: QuestLog.new([%{id: quest, state: 1, flags: 2, objectives: [0, 0], reset: nil}])
        }

        player =
          Enum.reduce(markers, player, fn m, p ->
            elem(PlayerQuests.moved(p, @world, marker(m)), 0)
          end)

        assert player.quests
               |> QuestLog.active()
               |> Enum.find(&(&1.id == quest))
               |> Map.fetch!(:objectives) == [0, 0]
      end
    end

    test "the generators are the map's own at the markers, shown to who is on the quest and has not done it" do
      for {quest, _, _, generator, marker, _, _, _} <- @steps do
        assert [%{position: position, rotation: rotation} = unit] =
                 for(s <- DesignedSpawns.for_world(@world), s.creature_id == generator, do: s)

        {prop, place, turn} = @props[generator]

        stands = {unit[:active_prop_id], List.to_tuple(position), List.to_tuple(rotation)}
        assert {generator, stands} == {generator, {prop, place, turn}}

        assert distance(place, marker(marker)) < 1.5
        # (prerequisite 26699 or 25966: the quest accepted, and not achieved)
        shown = @shown[quest]
        assert {:ok, %{prerequisiteIdVisibility: ^shown}} = Store.get_creature_full(generator)
      end
    end

    test "each generator is bound to the map's own, which lies on its side at the pillar: the client draws one" do
      spawns = PropBindings.apply(DesignedSpawns.for_world(@world), @world)

      for {generator, prop} <- [
            {56_099, 6_067_010},
            {56_100, 6_067_002},
            {56_101, 6_066_913},
            {56_102, 6_066_973}
          ] do
        assert [%{active_prop_id: ^prop, rotation: [_yaw, pitch, roll]}] =
                 Enum.filter(spawns, &(&1.creature_id == generator))

        # (on its side: turned over by a quarter)
        assert_in_delta abs(roll), :math.pi() / 2, 0.01
        assert abs(pitch) < 0.15
      end
    end

    test "the squad is the step's reward pane group less its generator, at the rows round it" do
      for {_, step, _, generator, marker, squad, _, _} <- @steps do
        h = QuestHoldouts.get(step)
        {:ok, objective} = Store.get(:quest_objectives, step)
        {:ok, pane} = Store.get_target_group(objective.targetGroupIdRewardPane)
        {:ok, people} = Store.get_target_group(pane.data0)
        members = for k <- 0..6, id = Map.get(people, :"data#{k}"), id != 0, do: id

        assert h.defend == squad
        assert Enum.sort([generator | squad]) == Enum.sort(members)

        for at <- h.defend_at, do: assert(distance(at, marker(marker)) < 5.0)
      end
    end

    test "the attackers are the step's reward pane group of foes: they come from rows 13 to 22 m off, the Exile's constructs beam in at the generator" do
      for {_, step, _, _, _, _, rows, waves} <- @steps do
        h = QuestHoldouts.get(step)
        {:ok, objective} = Store.get(:quest_objectives, step)
        {:ok, pane} = Store.get_target_group(objective.targetGroupIdRewardPane)
        {:ok, foes} = Store.get_target_group(pane.data1)
        group = for k <- 0..6, id = Map.get(foes, :"data#{k}"), id != 0, do: id

        assert for(w <- h.waves, do: counts(w.spawns)) == waves
        for w <- h.waves, {c, _} <- w.spawns, do: assert(c in group)

        points = for row <- rows, do: marker(row)

        for w <- h.waves, from <- w.from do
          case {rows, from} do
            {[], nil} ->
              :ok

            {[_ | _], {x, z}} ->
              assert Enum.any?(points, &(flat_distance(&1, {x, 0.0, z}) < 0.1)),
                     "#{step}: #{inspect({x, z})}"

              d = flat_distance({x, 0.0, z}, h.position)
              assert d > 13.0 and d < 22.5, "#{step}: #{d} m"
          end
        end
      end
    end

    test "the constructs come 0.75, 0.25 and 0.5 s after their wave is announced, the others as it is" do
      for step <- [17_859, 16_615],
          do:
            assert(
              for(i <- 0..2, do: Holdout.wave_delay_ms(QuestHoldouts.get(step), i)) == [
                750,
                250,
                500
              ]
            )

      for step <- [17_860, 16_616],
          do:
            assert(
              for(i <- 0..2, do: Holdout.wave_delay_ms(QuestHoldouts.get(step), i)) == [0, 0, 0]
            )
    end

    test "each line is one of the squad's, or the quest giver's Datachron call as the step is won" do
      for {quest, step, _, _, _, squad, _, _} <- @steps do
        h = QuestHoldouts.get(step)

        for line <- h.lines do
          case line do
            %{message: id} when is_integer(id) ->
              assert line.on == :won
              {:ok, row} = Store.get(:communicator_messages, id)
              assert row.creatureId == @caller[quest] and row.delay == 2_000

            %{creature_id: c, text_id: t} ->
              assert c in squad
              assert {:ok, _} = BezgelorData.get_text(t)
          end
        end
      end
    end

    test "the times: the first wave 5 s (fourth), 4 s (fifth), 4.5 s (Exile) after the start, each next one 9 s after the last died" do
      assert %{initial_spawn_time: 5_000, clear_pause_ms: 9_000} = QuestHoldouts.get(17_859)
      assert %{initial_spawn_time: 4_000, clear_pause_ms: 9_000} = QuestHoldouts.get(17_860)
      assert %{initial_spawn_time: 4_500, clear_pause_ms: 9_000} = QuestHoldouts.get(16_615)
      assert %{initial_spawn_time: 4_500, clear_pause_ms: 9_000} = QuestHoldouts.get(16_616)
    end
  end

  # The Chua, the human and the Mechari of the two squads, as the recording shows them.
  # (WorldLocation2 46345 at the fifth pillar; at the fourth no row lies where they go)
  test "the scientists work where the recording has them, and go off in its order, one way" do
    for {step, to, chua, human, mechari, order} <- [
          {17_859, {4044.0, -992.9, -4803.0}, 57_213, 57_218, 57_220, [:mechari, :chua, :human]},
          {17_860, marker(46_345), 57_216, 57_219, 57_221, [:chua, :human, :mechari]}
        ] do
      h = QuestHoldouts.get(step)
      who = %{chua => :chua, human => :human, mechari => :mechari}
      off = for {c, ms} <- Enum.zip(h.defend, h.defend_leave.after_ms), do: {ms, who[c]}
      assert Enum.map(Enum.sort(off), &elem(&1, 1)) == order
      assert distance(h.defend_leave.to, to) < 0.1
      assert %{emote: 42} = h.defend_works

      # (each says its last line no later than it goes)
      for %{on: :won, creature_id: c, at_ms: ms} when is_integer(c) <- h.lines do
        assert {goes, _} = Enum.find(off, &(elem(&1, 1) == who[c]))
        assert ms <= goes
      end
    end

    # (at the fourth pillar the Mechari is at the end away from the thick cable, the human at the cable's)
    fourth = QuestHoldouts.get(17_859)
    at = Map.new(Enum.zip(fourth.defend, fourth.defend_at))
    assert distance(at[57_220], marker(44_168)) < 0.1
    assert distance(at[57_218], marker(44_169)) < 0.1
  end

  describe "a run" do
    setup do
      id = 86_000 + 10 * System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      scripts =
        for {module, args} <- Registry.lookup(:map, @world), do: {:map, :all, module, args}

      zone =
        start_zone(
          world_id: @world,
          instance_id: 880_000 + System.unique_integer([:positive]),
          scripts: scripts
        )

      {:ok, id: id, zone: zone}
    end

    # Bound, the client draws the unit in place of the prop, not a second one standing in it; it tilts a unit only in the
    # Free mode (3).
    test "each generator is sent bound to its prop, lying as the prop does", %{zone: zone} do
      for {generator, {prop, place, {yaw, pitch, roll}}} <- @props do
        assert [unit] = creatures_of(zone, generator, place, 0.05)
        create = ServerEntityCreate.from_creature(unit)
        assert {generator, create.active_prop_id, create.mode} == {generator, prop, 3}

        for {sent, turn} <- Enum.zip(Tuple.to_list(create.rotation), [yaw, pitch, roll]),
            do: assert_in_delta(sent, turn, 0.001)

        [{:server_entity_create, data} | _] = CreatureView.packets_for(unit)

        if ClientOracle.available?(),
          do: assert(ClientOracle.accepts?(:server_entity_create, data) == :ok)
      end
    end

    # (four holdouts with two characters: about 21 s of it no time scale shortens, the 1.5 s casts and the run-offs, and
    # 106 s on one loaded core)
    @tag timeout: 180_000
    test "using a generator starts its holdout: the squad in the window, three waves, the last death does the step",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.05)

      # (a Dominion and an Exile character, each on their quest)
      MemoryStore.reset(id + 1)
      on_exit(fn -> MemoryStore.reset(id + 1) end)

      for {first, second, character} <- [{@fourth, @fifth, id}, {@second, @third, id + 1}],
          quest = elem(first, 0),
          guid = on_the_quest(zone, character, quest, elem(first, 1)),
          {{_, step, event, generator, _, squad, _, waves}, done} <- [
            {first, [1, 0]},
            {second, [1, 1]}
          ] do
        h = QuestHoldouts.get(step)
        Instance.player_moved(zone, guid, near(h), nil)
        use_generator(zone, guid, generator, h)
        run = stop_clock(zone)

        people = await_squad(zone, squad, h)

        for {c, at} <- Enum.zip(squad, h.defend_at) do
          [d] = for p <- people, p.entity.creature_id == c, do: p
          assert distance(d.entity.position, at) < 0.5
        end

        assert Enum.sort(window_units(event)) == Enum.sort(for p <- people, do: p.entity.guid)

        for {expected, wave} <- Enum.with_index(waves) do
          assert next_wave() == {event, wave}
          units = attackers(zone, h, expected |> Map.values() |> Enum.sum())
          assert Enum.frequencies_by(units, & &1.entity.creature_id) == expected
          # (on open ground a dead flyer comes down to the terrain, not to a floor)
          if terrain(h.position), do: for(c <- units, do: refute(Map.get(c.spawn_def, :floor)))
          # (the run-off after the victory takes its own time: the timers from here on run)
          if wave == length(waves) - 1, do: release_timers(zone, run)
          for c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000)
        end

        assert ending() == {event, @success}
        assert eventually(fn -> objectives(character, quest) == done end, @patience)
        # (the run unloads once its squad has run off, so the next step's run is the only one)
        assert eventually(fn -> script(zone, "PathHoldout") == nil end, @patience)
      end

      assert script_errors(zone) == []
    end

    test "the scientists cry out as the waves come and cheer at the victory, then run off and go",
         %{
           id: id,
           zone: zone
         } do
      scale_time(0.05)
      guid = on_the_quest(zone, id, 9183, 17_859)
      {_, step, event, generator, _, squad, _, waves} = @fourth
      h = QuestHoldouts.get(step)
      Instance.player_moved(zone, guid, near(h), nil)
      use_generator(zone, guid, generator, h)
      run = stop_clock(zone)
      people = await_squad(zone, squad, h)

      for {expected, wave} <- Enum.with_index(waves) do
        assert next_wave() == {event, wave}

        for %{on: {:wave, ^wave}} = line <- h.lines,
            do:
              assert(eventually(fn -> said?(zone, line.creature_id, line.text_id) end, @patience))

        units = attackers(zone, h, expected |> Map.values() |> Enum.sum())
        # (the run-off after the victory takes its own time: the timers from here on run)
        if wave == length(waves) - 1, do: release_timers(zone, run)
        for c <- units, do: damage(zone, c.entity.guid, guid, 100_000_000)
      end

      assert ending() == {event, @success}
      # (Professor Stephanus' Datachron call, whose row the client delays 2 s)
      assert await_call(7_189)

      for %{on: :won, creature_id: c} = line <- h.lines,
          is_integer(c),
          do: assert(eventually(fn -> said?(zone, line.creature_id, line.text_id) end, @patience))

      # (they run over the ground: the client lowers a moving unit by 2 m at most, and there is a hollow on their way)
      if terrain(h.position) do
        assert_action(zone, {:move_to, _, {4044.0, _, -4803.0}, _}, @patience)

        for %{action: {:move_to, _, {_, y, _} = at, 7.0}} <- Instance.scripts(zone, :log),
            do: assert_in_delta(y, terrain(at), 2.0)
      end

      # (each of them off the place, then gone)
      assert eventually(
               fn ->
                 Enum.all?(people, fn p ->
                   case Enum.find(
                          squad_units(zone, squad, h, 60.0),
                          &(&1.entity.guid == p.entity.guid)
                        ) do
                     nil ->
                       true

                     now ->
                       flat_distance(now.entity.position, h.position) >
                         flat_distance(p.entity.position, h.position) + 5.0
                   end
                 end)
               end,
               @patience
             )

      assert eventually(fn -> squad_units(zone, squad, h, 60.0) == [] end, @patience)
      assert script_errors(zone) == []
    end
  end

  # A level 50 player of the quest's faction on it, at the first pillar.
  defp on_the_quest(zone, id, quest, step) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: [0, 0],
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: near(QuestHoldouts.get(step)),
        character: [level: 50, faction_id: @faction[quest]],
        health: 5_000_000
      )

    :ok = BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  defp near(%{position: {x, y, z}}), do: {x + 2.0, y, z + 2.0}

  defp use_generator(zone, guid, generator, h) do
    [unit] =
      eventually(
        fn ->
          match?([_], creatures_of(zone, generator, h.position, 3.0)) and
            creatures_of(zone, generator, h.position, 3.0)
        end,
        @patience
      )

    Instance.activate_unit(zone, guid, unit.entity.guid)
  end

  defp squad_units(zone, squad, h, range \\ 10.0),
    do: for(c <- squad, u <- creatures_of(zone, c, h.position, range), u.entity.health > 0, do: u)

  defp await_squad(zone, squad, h) do
    assert eventually(fn -> length(squad_units(zone, squad, h)) == 3 end, @patience),
           inspect(squad_units(zone, squad, h))

    squad_units(zone, squad, h)
  end

  # The living attackers of a pillar, once all `count` are there.
  defp attackers(zone, h, count) do
    ids = for w <- h.waves, {c, _} <- w.spawns, uniq: true, do: c

    living = fn ->
      for(id <- ids, c <- creatures_of(zone, id, h.position, 40.0), c.entity.health > 0, do: c)
    end

    assert eventually(fn -> length(living.()) == count end, @patience),
           "#{length(living.())} of #{count}"

    living.()
  end

  defp said?(zone, creature_id, text_id),
    do:
      Enum.any?(
        actions(zone),
        &match?({_, {:say, {:creature_id, ^creature_id}, {_, ^text_id}}}, &1)
      )

  # A ServerCommunicatorMessage of the row (15 bits, then whether the client checks its conditions).
  defp await_call(id) do
    {:ok, row, _} =
      PacketReader.read_bits(
        PacketReader.new(await_packet(:server_communicator_message, @patience)),
        15
      )

    row == id or await_call(id)
  end

  defp objectives(id, quest),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == quest && &1.objectives))

  defp marker(id) do
    {:ok, m} = Store.get_world_location(id)
    {m.position0, m.position1, m.position2}
  end

  # The terrain's height there, nil without the terrain files.
  defp terrain({x, _, z}), do: BezgelorData.Terrain.height_at(@world, x, z)

  # A wave's spawns as counts per creature (a creature can come from more than one point).
  defp counts(spawns),
    do: Enum.reduce(spawns, %{}, fn {c, n}, acc -> Map.update(acc, c, n, &(&1 + n)) end)

  defp scale_time(scale) do
    Application.put_env(:bezgelor_world, :holdout_time_scale, scale)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
  end

  # From here on the run starts no timer of a second or more: the next wave comes a pause after the one before it is
  # dead (as in quest_holdouts_test.exs).
  defp stop_clock(zone, min_ms \\ 1_000) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    hold_timers(zone, run.id, min_ms)
    run.id
  end

  defp next_wave(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending(timeout \\ @patience) do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, timeout))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  # The units of the first status that names some (the one sent as the run starts comes before they are there).
  defp window_units(event) do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_status, @patience))
    {:ok, ^event, r} = PacketReader.read_bits(r, 14)
    {:ok, count, r} = PacketReader.read_bits(r, 32)

    {units, _} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn _, r ->
        {:ok, unit, r} = PacketReader.read_bits(r, 32)
        {:ok, _value, r} = PacketReader.read_bits(r, 32)
        {unit, r}
      end)

    if units == [], do: window_units(event), else: units
  end

  defp flat_distance({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
