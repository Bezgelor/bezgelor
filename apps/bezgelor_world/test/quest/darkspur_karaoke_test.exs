defmodule BezgelorWorld.Quest.DarkspurKaraokeTest do
  @moduledoc """
  "Darkspur Karaoke" (7154, Malgrave, #1407). Using the Darkspur Microphone did the first step with no song, and standing
  at the stage did the second, "Survive the bar brawl", with nobody to fight. Recordings show the player sing one of
  three songs, a camera going round the stage, and then a holdout of four waves (`BezgelorWorld.Scripts.DarkspurKaraoke`,
  `BezgelorData.QuestHoldouts`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.DarkspurKaraoke, as: Scene
  alias BezgelorWorld.Path.Holdout
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.DarkspurKaraoke

  @quest 7154
  @song_step 13_273
  @brawl_step 13_274
  @event 357
  @mic 34_783
  @mic_at {2816.479, -801.7245, 4218.135}
  # behind the microphone, as the recordings' singers stand
  @on_stage {2816.5, -801.7, 4216.6}
  @loader 57_072
  @hitman 57_073
  @butcher 57_074
  @enforcer 57_076
  @brawlers [@loader, @hitman, @butcher, @enforcer]
  # WorldLocation2 27192 to 27195
  @doors [
    {2836.7, -802.6, 4217.2},
    {2838.8, -802.6, 4230.2},
    {2803.0, -803.0, 4231.3},
    {2795.8, -803.0, 4239.5}
  ]

  @cinematic_ended 3
  @fail_death 6
  @success 9
  @ignored 7
  @patience 30_000

  setup do
    id = 97_000 + 10 * System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    scripts = for {module, args} <- Registry.lookup(:map, 1061), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 1061,
        instance_id: 880_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  describe "the song" do
    test "the microphone starts it; its end does the step and starts the brawl", %{
      id: id,
      zone: zone
    } do
      guid = on_stage(zone, id)

      # (neither the clock that does the step for a client that says nothing, nor the one that looks for who stands there)
      hold_timers(zone, script(zone, "DarkspurKaraoke").id, 15_000)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      use_mic(zone, guid)

      assert_action(zone, {:cinematic, ^guid, _}, @patience)
      assert scene(zone, guid) in [Scene.ThreeLines, Scene.FourLines]
      assert objectives(id) == [0, 0]
      assert script(zone, "PathHoldout") == nil

      Instance.cinematic_state(zone, guid, @cinematic_ended)
      assert eventually(fn -> objectives(id) == [1, 0] end, @patience)

      assert %{event: @event, wave: 0xFFFFFFFF} =
               status(await_packet(:server_path_soldier_holdout_status, @patience))

      assert script_errors(zone) == []
    end

    test "a client that never says the scene is over does not keep the step open", %{
      id: id,
      zone: zone
    } do
      guid = on_stage(zone, id)
      use_mic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, _}, @patience)

      assert [ms] = for({_, {:timer, {:song_over, ^guid}, ms, _}} <- actions(zone), do: ms)
      assert ms > scene(zone, guid).ms()
      trigger(zone, "DarkspurKaraoke", :on_timer, [{:song_over, guid}, nil])
      assert eventually(fn -> objectives(id) == [1, 0] end, @patience)
    end

    test "each song is sung line by line, five seconds apart, then the music stops", %{
      id: id,
      zone: zone
    } do
      guid = on_stage(zone, id)

      for song <- DarkspurKaraoke.songs() do
        actions = DarkspurKaraoke.sing(guid, song)
        assert [{:cinematic, ^guid, scene} | _] = actions
        assert scene.ms() == 5_000 * length(song.lines)

        lines = for {:timer, {:line, ^guid, _}, ms, text} <- actions, do: {ms, text}
        assert Enum.map(lines, &elem(&1, 1)) == song.lines ++ [423_745, song.complaint]

        assert Enum.map(lines, &elem(&1, 0)) ==
                 for(i <- 0..(length(lines) - 1), do: 1_500 + 5_000 * i)
      end
    end

    test "the songs are the client's", %{} do
      assert for(
               s <- DarkspurKaraoke.songs(),
               do: {Enum.map(s.lines, &text/1), text(s.complaint)}
             ) == [
               {[
                  "There's a Lopp chief who knows...",
                  "...where gold's hidden below...",
                  "...it resides in the stairwell, my brethren!"
                ], "What? No Stairwell?"},
               {[
                  "If I stay here with you, Earl...",
                  "...my memory chip, you'd try to change...",
                  "...but I'm as free as a Freebot...",
                  "and this bot you cannot chaaaange...!"
                ], "C'mon! No Freebot?"},
               {[
                  "On the day I was chiseled, the carvers all gathered round...",
                  "...they gazed in wide wonder, at the Granok they'd ground...",
                  "...the head carver spoke up, said, \"If only we could clone...",
                  "...cause this Granok here, is bad to the stone!\""
                ], "No Bad to the Stone?!"}
             ]

      assert text(423_745) == "Hey! Who cut the music?"
    end

    test "the player says the lines, in the chat and over the head", %{id: id, zone: zone} do
      guid = on_stage(zone, id)
      flush()
      trigger(zone, "DarkspurKaraoke", :on_timer, [{:line, guid, 0}, 546_903])
      {channel, unit, text, name} = chat(await_packet(:server_chat, @patience))
      assert {channel, unit, text} == {20, guid, "If I stay here with you, Earl..."}
      # (under the player's own name)
      assert name == "Scripted#{id}"
    end

    test "somebody else in the bar hears the song", %{id: id, zone: zone} do
      singer = on_stage(zone, id)
      test = self()
      other = spawn_link(fn -> relay(test) end)
      enter(zone, other, id: id + 1, position: {2816.0, -801.0, 4240.0}, character: [level: 43])
      trigger(zone, "DarkspurKaraoke", :on_timer, [{:line, singer, 0}, 546_899])
      assert_receive {:other, {:"$gen_cast", {:send_packet, :server_chat, data}}}, @patience
      assert {20, ^singer, "There's a Lopp chief who knows...", _} = chat(data)
    end

    test "using it again while singing starts nothing more", %{id: id, zone: zone} do
      guid = on_stage(zone, id)
      use_mic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, _}, @patience)
      [mic] = creatures_of(zone, @mic, @mic_at, 5.0)
      again = %{guid: mic.entity.guid, creature_id: @mic}
      trigger(zone, "DarkspurKaraoke", :on_activate, [%{guid: guid}, again, :activate])
      assert length(for {_, {:cinematic, _, _}} <- actions(zone), do: 1) == 1
    end

    test "no song without the quest, nor once it is sung, nor while it is hidden", %{
      id: id,
      zone: zone
    } do
      [mic] = creatures_of(zone, @mic, @mic_at, 5.0)
      unit = %{guid: mic.entity.guid, creature_id: @mic}
      save(id + 1, [1, 0])
      # (in the log, not taken: hidden)
      save(id + 2, [0, 0], @ignored)
      without = enter(zone, connection(), id: id, position: @on_stage, character: [level: 43])
      hidden = enter(zone, connection(), id: id + 2, position: @on_stage, character: [level: 43])

      sung =
        enter(zone, connection(),
          id: id + 1,
          position: {2816.5, -801.7, 4300.0},
          character: [level: 43]
        )

      for guid <- [without, sung, hidden],
          do: trigger(zone, "DarkspurKaraoke", :on_activate, [%{guid: guid}, unit, :activate])

      assert for({_, {:cinematic, _, _}} <- actions(zone), do: 1) == []
    end

    test "dropping the quest ends the song: nothing more is sung and no brawl starts", %{
      id: id,
      zone: zone
    } do
      guid = on_stage(zone, id)
      use_mic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, _}, @patience)
      {:ok, _} = Instance.quest_command(zone, guid, {:reset, @quest})
      assert eventually(fn -> script_state(zone, "DarkspurKaraoke") == %{} end, @patience)
      for i <- 0..5, do: assert_action(zone, {:cancel_timer, {:line, ^guid, ^i}})
      Instance.cinematic_state(zone, guid, @cinematic_ended)
      Process.sleep(300)
      assert script(zone, "PathHoldout") == nil
    end

    test "coming to the stage does not do the brawl's step", %{id: id, zone: zone} do
      # (no brawl starts: the check that looks for who stands there is held)
      hold_timers(zone, script(zone, "QuestHoldouts").id, 0)
      save(id, [1, 0])
      {x, y, z} = @on_stage
      guid = enter(zone, connection(), id: id, position: {x, y, z + 20.0}, character: [level: 43])
      Instance.player_moved(zone, guid, @on_stage, {0.0, 0.0, 0.0})
      # (the move is a cast: a call after it comes after it)
      _ = actions(zone)
      assert objectives(id) == [1, 0]
    end

    test "the end of either scene does the step", %{id: id, zone: zone} do
      # (not the clock past the scene)
      hold_timers(zone, script(zone, "DarkspurKaraoke").id, 15_000)
      scenes = DarkspurKaraoke.songs() |> Enum.map(& &1.scene) |> Enum.uniq()
      assert Enum.sort(scenes) == Enum.sort([Scene.ThreeLines, Scene.FourLines])

      for {scene, i} <- Enum.with_index(scenes) do
        guid = on_stage(zone, id + i)
        use_mic(zone, guid)
        assert_action(zone, {:cinematic, ^guid, _}, @patience)
        trigger(zone, "DarkspurKaraoke", :on_cinematic_end, [guid, scene])
        assert eventually(fn -> objectives(id + i) == [1, 0] end, @patience), inspect(scene)
      end
    end

    test "dropping the quest after the song: the lines still to come are not said", %{
      id: id,
      zone: zone
    } do
      guid = on_stage(zone, id)
      use_mic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, _}, @patience)
      Instance.cinematic_state(zone, guid, @cinematic_ended)
      assert eventually(fn -> objectives(id) == [1, 0] end, @patience)
      {:ok, _} = Instance.quest_command(zone, guid, {:reset, @quest})
      for i <- 0..5, do: assert_action(zone, {:cancel_timer, {:line, ^guid, ^i}}, @patience)
    end

    test "leaving the zone during the song: its end does nothing", %{id: id, zone: zone} do
      guid = on_stage(zone, id)
      use_mic(zone, guid)
      assert_action(zone, {:cinematic, ^guid, _}, @patience)
      assert {:ok, _} = Instance.leave(zone, guid)
      ^guid = enter(zone, connection(), id: id, position: @on_stage, character: [level: 43])
      trigger(zone, "DarkspurKaraoke", :on_timer, [{:song_over, guid}, nil])
      Process.sleep(300)
      assert objectives(id) == [0, 0]
    end

    test "a quest done at once on the stage starts no brawl", %{id: id, zone: zone} do
      guid = on_stage(zone, id)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      assert eventually(fn -> objectives(id) == [1, 1] end, @patience)
      _ = actions(zone)

      refute Enum.any?(
               actions(zone),
               &match?({_, {:start_script, {:quest_holdout, @brawl_step}, _, _}}, &1)
             )
    end
  end

  describe "the scene" do
    @viewer %{guid: 0x2000_0042, position: @on_stage, faction: 166, race: 1}

    test "the camera goes round the stage on its own spline, and the notes last as long as the song" do
      for {scene, ms, glow} <- [
            {Scene.ThreeLines, 15_000, 17_553},
            {Scene.FourLines, 20_000, 17_554}
          ] do
        cinematic = scene.build(@viewer)
        packets = Cinematic.packets(cinematic, @viewer)
        assert cinematic.duration == ms and scene.ms() == ms

        assert [%{spline_id: 10_751, delay: 0, speed: 1.5}] =
                 for(%World.ServerCinematicCameraSpline{} = c <- packets, do: c)

        # (it has a camera of its own, which comes in the dark; it ends with a cut and cannot be skipped)
        assert [%{flags: 0x1, end_transition: 0}] =
                 for(%World.ServerCinematicCamera{} = t <- packets, do: t)

        assert [%{type: 2, delay: 0, duration_start: 1_500, duration_end: 1_500}] =
                 for(%World.ServerCinematicCameraTransition{} = t <- packets, do: t)

        assert %World.ServerCinematicNotify{cancel_mode: 0, delay: ^ms} = hd(packets)

        assert [%{visual_effect_id: ^glow, unit_id: 0x2000_0042}] =
                 for(%World.ServerCinematicVisualEffectAdd{} = v <- packets, do: v)
      end
    end

    # The recordings show the microphone, the bar's people and the song book's marker while the player sings.
    test "nobody is hidden, as other cinematics hide every unit" do
      packets = Cinematic.packets(Scene.FourLines.build(@viewer), @viewer)
      assert for(%World.ServerCinematicActorVisibility{} = v <- packets, do: v) == []

      other = Cinematic.packets(Cinematic.ElderootAwakens.build(@viewer), @viewer)

      assert %{unit_id: 0, hide: true} =
               Enum.find(other, &match?(%World.ServerCinematicActorVisibility{}, &1))
    end

    test "the spline is the one round the microphone" do
      {mx, _, mz} = @mic_at
      [_ | round] = Store.get_spline_nodes(10_751)
      {cx, cz} = {mean(round, 0..3, :position0), mean(round, 0..3, :position2)}
      assert abs(cx - mx) < 1.0 and abs(cz - mz) < 1.0

      for n <- round,
          do:
            assert_in_delta(
              :math.sqrt((n.position0 - cx) ** 2 + (n.position2 - cz) ** 2),
              5.7,
              0.4
            )
    end
  end

  describe "the brawl" do
    test "four waves, each 12 s after the one before it is dead, and the last death does the step",
         %{
           id: id,
           zone: zone
         } do
      save(id, [0, 0])

      guid =
        enter(zone, connection(),
          id: id,
          position: @on_stage,
          character: [level: 43],
          health: 5_000_000
        )

      sing(zone, guid)
      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)

      # At full time, with the timers of 3.5 s and more held: the pause after each death, the window's clock and the end.
      # Each pause is read from the zone's timer, and the next wave is brought by hand ("the next wave comes 10 s after
      # a wave is dead" in quest_holdouts_test.exs shows that the pause's timer brings it).
      hold_timers(zone, run.id, 3_500)

      waves = [
        %{@loader => 2},
        %{@hitman => 1, @loader => 1},
        %{@butcher => 1},
        %{@enforcer => 1}
      ]

      for {wave, i} <- Enum.with_index(waves) do
        if i > 0, do: trigger(zone, "PathHoldout", :on_timer, [:wave, nil])
        assert next_wave() == {@event, i}
        units = brawlers(zone, wave)
        assert objectives(id) == [1, 0]
        before = wave_timers(zone)
        for c <- units, do: damage(zone, c.entity.guid, guid, 10_000_000)

        if i < 3 do
          assert eventually(fn -> length(wave_timers(zone)) > length(before) end, @patience),
                 "no pause after wave #{i + 1}"

          assert List.last(wave_timers(zone)) == 12_000,
                 "after wave #{i + 1}: #{inspect(wave_timers(zone))}"
        end
      end

      assert ending() == {@event, @success}
      assert_action(zone, {:show_to, ^guid, {:creature_id, @mic}}, @patience)
      assert eventually(fn -> objectives(id) == [1, 1] end, @patience)
      assert script_errors(zone) == []
    end

    test "the microphone is out of view while it is fought, for who fights, and back after", %{
      id: id,
      zone: zone
    } do
      save(id, [1, 0])

      guid =
        enter(zone, connection(),
          id: id,
          position: @on_stage,
          character: [level: 43],
          health: 5_000_000
        )

      other = enter(zone, connection(), id: id + 1, position: @on_stage, character: [level: 43])
      assert_action(zone, {:hide_from, ^guid, {:creature_id, @mic}}, @patience)
      refute Enum.any?(actions(zone), &match?({_, {:show_to, _, {:creature_id, @mic}}}, &1))

      {:ok, _} = Instance.quest_command(zone, guid, {:reset, @quest})
      assert_action(zone, {:show_to, ^guid, {:creature_id, @mic}}, @patience)

      refute Enum.any?(
               actions(zone),
               &match?({_, {:hide_from, ^other, {:creature_id, @mic}}}, &1)
             )
    end

    test "who sang and lost it gets the microphone back, and fights again without singing", %{
      id: id,
      zone: zone
    } do
      # (a tenth of the time, for the rest after a lost fight; the run's timers of 1 s and more held)
      Application.put_env(:bezgelor_world, :holdout_time_scale, 0.1)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)
      save(id, [1, 0])

      guid =
        enter(zone, connection(),
          id: id,
          position: @on_stage,
          character: [level: 43],
          health: 5_000_000
        )

      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      hold_timers(zone, run.id, 1_000)
      assert next_wave() == {@event, 0}
      _ = brawlers(zone, %{@loader => 2})

      assert {:ok, :killed} = Instance.death_admin(zone, guid, :kill)
      assert ending() == {@event, @fail_death}
      assert_action(zone, {:show_to, ^guid, {:creature_id, @mic}}, @patience)

      assert {:ok, _} = Instance.death_admin(zone, guid, :revive)
      assert next_wave() == {@event, 0}
      assert for({_, {:cinematic, _, _}} <- actions(zone), do: 1) == []
    end

    test "a second singer joins the running brawl", %{id: id, zone: zone} do
      save(id, [1, 0])

      first =
        enter(zone, connection(),
          id: id,
          position: @on_stage,
          character: [level: 43],
          health: 5_000_000
        )

      run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
      hold_timers(zone, run.id, 3_500)
      assert next_wave() == {@event, 0}
      %{started_at: started} = script_state(zone, "PathHoldout")

      second = on_stage(zone, id + 1)
      sing(zone, second)
      assert eventually(fn -> objectives(id + 1) == [1, 0] end, @patience)

      assert eventually(
               fn -> MapSet.member?(script_state(zone, "PathHoldout").participants, second) end,
               @patience
             )

      assert %{started_at: ^started} = script_state(zone, "PathHoldout")
      assert MapSet.member?(script_state(zone, "PathHoldout").participants, first)
      assert_action(zone, {:hide_from, ^second, {:creature_id, @mic}}, @patience)

      # Both drop the quest: the run ends, and each sees the microphone again.
      for guid <- [first, second],
          do: {:ok, _} = Instance.quest_command(zone, guid, {:reset, @quest})

      for guid <- [first, second],
          do: assert_action(zone, {:show_to, ^guid, {:creature_id, @mic}}, @patience)
    end

    test "the attackers come in from the four points round the stage, no two of a wave from the same one" do
      %{waves: waves} = QuestHoldouts.get(@brawl_step)

      for wave <- waves, from <- wave.from do
        assert {:any, points} = from
        assert Enum.sort(points) == Enum.sort(@doors)
      end

      for id <- 27_192..27_195, {:ok, at} = Store.get_world_location(id) do
        assert Enum.any?(@doors, fn {x, _, z} ->
                 abs(x - at.position0) < 0.1 and abs(z - at.position2) < 0.1
               end)
      end
    end

    test "each attacker's point is drawn when its wave comes, no two of a wave from the same one" do
      plan = QuestHoldouts.get(@brawl_step)
      draws = for _ <- 1..200, do: plan |> Holdout.attackers(0) |> Holdout.draw_points()

      for [{@loader, one}, {@loader, other}] <- draws,
          do: assert(one != other and one in @doors and other in @doors)

      assert draws |> Enum.map(fn [{_, one}, _] -> one end) |> Enum.uniq() |> length() == 4

      # (more attackers than points: shared, none left out)
      crowd = for _ <- 1..5, do: {@loader, {:any, Enum.take(@doors, 2)}}
      assert length(Holdout.draw_points(crowd)) == 5
      assert Holdout.draw_points([{1, nil}, {2, {1.0, 2.0}}]) == [{1, nil}, {2, {1.0, 2.0}}]
    end

    test "they come in there", %{id: id, zone: zone} do
      save(id, [1, 0])

      enter(zone, connection(),
        id: id,
        position: @on_stage,
        character: [level: 43],
        health: 5_000_000
      )

      assert next_wave() == {@event, 0}
      at = for {_, {:spawn, @loader, at, _}} <- actions(zone), do: at
      assert length(at) == 2 and Enum.all?(at, &(&1 in @doors))
    end

    test "the step that starts it is the song's" do
      assert %{
               start: {:step, @song_step},
               type: 0,
               initial_spawn_time: 3_000,
               clear_pause_ms: 12_000
             } =
               QuestHoldouts.get(@brawl_step)

      assert QuestHoldouts.starter(QuestHoldouts.get(@brawl_step)) == nil
    end
  end

  # -- helpers -------------------------------------------------------------------------

  defp mean(nodes, range, key),
    do: nodes |> Enum.slice(range) |> Enum.map(&Map.fetch!(&1, key)) |> then(&(Enum.sum(&1) / 4))

  defp on_stage(zone, id) do
    save(id, [0, 0])

    enter(zone, connection(),
      id: id,
      position: @on_stage,
      character: [level: 43],
      health: 5_000_000
    )
  end

  defp use_mic(zone, guid) do
    [mic] = creatures_of(zone, @mic, @mic_at, 5.0)
    assert :ok = Instance.activate_unit(zone, guid, mic.entity.guid)
  end

  defp scene(zone, guid),
    do:
      Enum.find_value(actions(zone), fn {_, a} ->
        match?({:cinematic, ^guid, _}, a) && elem(a, 2)
      end)

  # The whole song, without waiting for it.
  defp sing(zone, guid) do
    use_mic(zone, guid)
    assert_action(zone, {:cinematic, ^guid, _}, @patience)
    Instance.cinematic_state(zone, guid, @cinematic_ended)
  end

  defp brawlers(zone, wave) do
    wanted = wave |> Enum.flat_map(fn {c, n} -> List.duplicate(c, n) end) |> Enum.sort()

    living = fn ->
      for id <- @brawlers, c <- creatures_of(zone, id, @mic_at, 60.0), c.entity.health > 0, do: c
    end

    assert eventually(
             fn -> Enum.sort(Enum.map(living.(), & &1.entity.creature_id)) == wanted end,
             @patience
           ),
           inspect(Enum.map(living.(), & &1.entity.creature_id))

    living.()
  end

  defp save(id, progress, state \\ 1),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: progress,
        checklist: %{},
        reset: nil
      })

  defp objectives(id),
    do: Enum.find_value(MemoryStore.load(id), &(&1.id == @quest && &1.objectives))

  defp text(id) do
    {:ok, text} = BezgelorData.get_text(id)
    text
  end

  # The times of the run's `:wave` timers, in the order they were set.
  defp wave_timers(zone), do: for({_, {:timer, :wave, ms}} <- actions(zone), do: ms)

  defp next_wave do
    r = PacketReader.new(await_packet(:server_path_soldier_hold_out_next_wave, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    {event, wave}
  end

  defp ending do
    r = PacketReader.new(await_packet(:server_path_soldier_holdout_end, @patience))
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, reason, _} = PacketReader.read_bits(r, 32)
    {event, reason}
  end

  defp status(data) do
    r = PacketReader.new(data)
    {:ok, event, r} = PacketReader.read_bits(r, 14)
    {:ok, 0, r} = PacketReader.read_bits(r, 32)
    {:ok, _, r} = PacketReader.read_bits(r, 32 + 1 + 32 + 32)
    {:ok, wave, _} = PacketReader.read_bits(r, 32)
    %{event: event, wave: wave}
  end

  defp chat(data) do
    r = PacketReader.new(data)
    {:ok, channel, r} = PacketReader.read_bits(r, 14)
    {:ok, _, r} = PacketReader.read_bits(r, 64 + 3 + 14 + 64)
    {:ok, name, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_wide_string(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, text, r} = PacketReader.read_wide_string(r)
    # (no formats, the cross-faction bit, the message id)
    {:ok, 0, r} = PacketReader.read_bits(r, 5 + 1 + 16)
    {:ok, unit, _} = PacketReader.read_bits(r, 32)
    {channel, unit, text, name}
  end

  defp relay(test) do
    receive do
      message -> send(test, {:other, message})
    end

    relay(test)
  end

  defp flush do
    receive do
      {:sent, _, _, _} -> flush()
    after
      0 -> :ok
    end
  end
end
