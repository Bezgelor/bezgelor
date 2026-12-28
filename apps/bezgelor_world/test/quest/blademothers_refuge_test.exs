defmodule BezgelorWorld.Quest.BlademothersRefugeTest do
  @moduledoc """
  Blademother's Refuge (6371, Wilderrun, both factions): "Defeat all of Tresayne's best Torine warriors to pass the
  final trial" (QuestObjective 14704) names PathSoldierEvent 452, a holdout of three waves. Two recordings of the
  retail quest show it: "Touch the trialstone in my Refuge when you are ready to begin" (text 377156), so using the
  Torine Trialstone (40981) starts it, and the stone is in use while it is fought (#3053). Until then the warriors came
  to whoever stood near the stone, and using it did nothing.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.{QuestHoldouts, Store}
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.ServerUnitInUse
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.TresayneIntro
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Zone.Pets

  @quest 6371
  @step 14_704
  @event 452
  @stone 40_981
  @sybil 58_572
  @tresayne 40_958
  @guard 40_960
  # Before Tresayne's throne in the Everpool Sanctum.
  @throne {2188.7, -706.9, -3437.0}
  # "Helping the Haven", which asks for level 38 or for this one completed
  @next 7977
  @giver_of_next {2428.7, -729.3, -3325.7}
  # Quest2Reward: Maiden's Grips (27044), one of those to choose from
  @reward 4096
  # WorldLocation2 32819, the step's marker: the stone, in the centre of the arena.
  @site {1254.028564, -753.62738, -3156.219727}
  @beside {1258.0, -753.63, -3152.0}
  @away {1254.03, -753.63, -3056.22}
  @teeth 40_973
  @heart 40_972
  @ardunna 40_963
  @slice 40_970
  @dice 40_971
  @daughter 40_978
  @waves [[@heart, @teeth], [@ardunna, @slice, @dice], [@daughter]]
  # The Torine Initiate has a row for this quest, but neither recording shows one.
  @initiate 40_980
  @all [@initiate | List.flatten(@waves)]
  # WorldLocation2 rows east of the stone that no table names.
  @rim [32_820, 32_821, 32_822]
  @coming [550_246, 550_247, 550_248, 550_256]
  @dying [550_249, 550_250, 550_252, 550_253]
  @killing [550_255]
  @success 9
  @fail_leave 5
  @patience 30_000

  # The holdout runs at a fifth of its times.
  setup do
    Application.put_env(:bezgelor_world, :holdout_time_scale, 0.2)
    on_exit(fn -> Application.delete_env(:bezgelor_world, :holdout_time_scale) end)

    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    # The map scripts of Wilderrun as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, 22), do: {:map, :all, module, args}
    {:ok, zone: start_zone(world_id: 22, instance_id: 880_000 + id, scripts: scripts), id: id}
  end

  test "the record is the client's event at the client's marker, with the recordings' waves" do
    h = QuestHoldouts.get(@step)

    assert %{quest_id: @quest, event: @event, world: 22, at_marker?: true, start: {:use, @stone}} =
             h

    assert %{initial_spawn_time: 5_000, max_time_between_waves: 45_000, max_event_time: 180_000} =
             h

    assert h.clear_pause_ms == 9_000
    assert distance(h.position, @site) < 0.01

    assert for(w <- h.waves, do: w.spawns |> Enum.map(&elem(&1, 0)) |> Enum.sort()) ==
             Enum.map(@waves, &Enum.sort/1)

    rim =
      for id <- @rim do
        {:ok, l} = Store.get_world_location(id)
        {l.position0, l.position1, l.position2}
      end

    warriors = [@ardunna, @heart, @teeth, @daughter]

    assert Enum.map(h.cries, &{&1.on, Enum.sort(&1.creature_ids), &1.chance, &1.text_ids}) == [
             {:fight, Enum.sort(warriors), 80, @coming},
             {:death, Enum.sort(warriors), 80, @dying},
             {:kill, Enum.sort(warriors), 100, @killing}
           ]

    # Each attacker comes from one of the three, drawn.
    for %{from: from} <- h.waves, from <- from do
      assert {:any, points} = from
      assert length(points) == 3
      for {a, b} <- Enum.zip(Enum.sort(points), Enum.sort(rim)), do: assert(distance(a, b) < 0.1)
    end
  end

  test "neither the marker nor walking up does the step" do
    {:ok, info} = Info.get(@quest)
    trial = Enum.at(info.objectives, 1)
    assert %{id: @step, type: 25, data: @event} = trial
    refute ObjectiveRules.event_stand_in?(trial)
    refute ObjectiveRules.location_objective?(trial)
  end

  test "nobody comes to a player at the stone who has not used it", %{id: id, zone: zone} do
    player(zone, id, [1, 0])
    refute eventually(fn -> alive(zone) != [] end, 5_000)
    assert objectives(id) == [1, 0]
    assert script_errors(zone) == []
  end

  test "using the stone starts three waves; the step is done when the last falls", %{
    id: id,
    zone: zone
  } do
    guid = player(zone, id, [1, 0])
    stone = use_stone(zone, guid)
    stop_clock(zone)

    # (the event numbers its waves 0, 1 and 2)
    # The stone is in use to its player while the trial runs.
    assert_action(
      zone,
      {:packet, ^guid, %ServerUnitInUse{unit_id: ^stone, in_use: true}},
      @patience
    )

    for {creatures, index} <- Enum.with_index(@waves) do
      assert next_wave() == {@event, index}
      units = wave(zone, creatures)
      # From the rim, no two from the same point.
      assert Enum.all?(units, &(distance(&1.spawn_position, @site) > 30.0))
      assert units |> Enum.uniq_by(& &1.spawn_position) |> length() == length(creatures)
      assert Enum.uniq(for u <- units, do: u.ai.target_guid) == [guid]
      assert objectives(id) == [1, 0], "wave #{index}"
      for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
    end

    assert ending() == {@event, @success}
    assert eventually(fn -> objectives(id) == [1, 1] end, @patience)

    assert_action(
      zone,
      {:packet, ^guid, %ServerUnitInUse{unit_id: ^stone, in_use: false}},
      @patience
    )

    assert script_errors(zone) == []
  end

  # The client's Creature2ActionText row 951, which the four warriors name; the two cats name none. Every chance is 100
  # here.
  describe "the shouts" do
    setup do
      %{cries: cries} = QuestHoldouts.get(@step)
      change_plan(&%{&1 | cries: for(c <- cries, do: %{c | chance: 100})})
    end

    test "each warrior says one as she comes and one as she dies, in bubbles; the cats say none",
         %{id: id, zone: zone} do
      guid = player(zone, id, [1, 0])
      use_stone(zone, guid)
      stop_clock(zone)

      for creatures <- @waves do
        _ = next_wave()
        units = wave(zone, creatures)

        warriors =
          Enum.sort(
            for u <- units, u.entity.creature_id not in [@slice, @dice], do: u.entity.guid
          )

        assert eventually(fn -> shouted(zone, units, @coming) == warriors end, @patience)
        assert shouted(zone, units, @dying) == []

        for u <- units, do: damage(zone, u.entity.guid, guid, 10_000_000)
        assert eventually(fn -> shouted(zone, units, @dying) == warriors end, @patience)
        assert shouted(zone, units, @coming) == warriors
      end

      assert ending() == {@event, @success}
      assert script_errors(zone) == []
    end

    test "who kills a player says so", %{id: id, zone: zone} do
      guid = player(zone, id, [1, 0])
      use_stone(zone, guid)
      stop_clock(zone)
      _ = next_wave()
      units = wave(zone, hd(@waves))
      # The next blow is the last.
      BezgelorWorld.GodMode.set(guid, false)
      :ok = Instance.update_entity(zone, guid, &%{&1 | health: 1})
      assert eventually(fn -> length(shouted(zone, units, @killing)) == 1 end, @patience)
    end
  end

  test "Deathbringer Sybil answers who speaks with her, once", %{id: id, zone: zone} do
    # (she stands 130 m from the arena)
    [sybil] = creatures_of(zone, @sybil, @site, 200.0)
    guid = player(zone, id, [0, 0], sybil.entity.position)
    Instance.entity_interact(zone, guid, sybil.entity.guid)

    assert eventually(fn -> objectives(id) == [1, 0] end, @patience)

    answers = fn ->
      for {_, {:say, {:creature_id, @sybil}, {:text_id, 551_325}} = a} <- actions(zone), do: a
    end

    assert eventually(fn -> answers.() != [] end, @patience)

    Instance.entity_interact(zone, guid, sybil.entity.guid)
    Process.sleep(500)
    assert length(answers.()) == 1
    assert script_errors(zone) == []
  end

  describe "the hand-in to Tresayne Toria" do
    test "completes the quest at once and plays her introduction to that player, once", %{
      id: id,
      zone: zone
    } do
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      test = self()
      bystander = spawn_link(fn -> forward(test) end)
      enter(zone, connection(bystander), id: other, position: @throne, character: [level: 37])

      guid = hand_in(zone, id)

      # The screen goes black first, the interface with it.
      await_packet(:server_cinematic_white_out, @patience)

      # Cinematic 83, 0.6 s of black and 48.167 s, cancel mode 2 (it can be skipped).
      assert <<7::little-16, 2::little-16, 48_767::little-32, 83::little-16, _::binary>> =
               await_packet(:server_cinematic_notify, @patience)

      await_packet(:server_cinematic_complete, @patience)
      # The client has said nothing yet: the quest does not wait for it.
      assert state(id) == 3
      Instance.quest_complete(zone, guid, @quest, @reward, false)
      refute_packet(:server_cinematic_notify, 1_000)
      # (the bystander is sent packets, and by now all of them are here)
      assert_received {:bystander, _}
      refute_received {:bystander, :server_cinematic_notify}
      refute_received {:bystander, :server_cinematic_white_out}
      assert plays(zone) == 1
      assert script_errors(zone) == []
    end

    test "the next quest can be taken while it plays, by a client that never reports its end", %{
      id: id,
      zone: zone
    } do
      guid = hand_in(zone, id)
      await_packet(:server_cinematic_complete, @patience)

      # Far-Trader Voshana's quest asks for level 38, or for this one completed: the player is of level 37.
      Instance.player_moved(zone, guid, @giver_of_next, nil)
      Instance.quest_accept(zone, guid, @next)
      # (it has no step: taken, it is achieved)
      assert eventually(fn -> state(id, @next) == 2 end, @patience)
      assert state(id) == 3
      assert script_errors(zone) == []
    end

    test "the hall is out of that player's view while it plays, and back when they close it", %{
      id: id,
      zone: zone
    } do
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      bystander = enter(zone, connection(), id: other, position: @throne, character: [level: 37])
      guid = hand_in(zone, id)
      await_packet(:server_cinematic_complete, @patience)
      assert eventually(fn -> hidden?(zone, guid) end, @patience), "the hall is still in view"
      refute any_hidden?(zone, bystander), "the hall is gone for another player"

      # ClientCinematicState: Ended
      Instance.cinematic_state(zone, guid, 3)

      assert eventually(fn -> not any_hidden?(zone, guid) end, @patience),
             "the hall did not come back"

      refute any_hidden?(zone, bystander)

      refute_packet(:server_cinematic_notify, 1_000)
      assert state(id) == 3
      assert script_errors(zone) == []
    end

    test "who leaves the zone before the scene does not keep the black screen", %{
      id: id,
      zone: zone
    } do
      guid = hand_in(zone, id)
      await_packet(:server_cinematic_white_out, @patience)
      Instance.remove_entity(zone, guid)
      await_packet(:server_cinematic_end, 1_000)
      refute_packet(:server_cinematic_notify, 2_000)
      assert plays(zone) == 0
      assert script_errors(zone) == []
    end

    test "the black is ended by the scene alone for who stays", %{id: id, zone: zone} do
      guid = hand_in(zone, id)
      await_packet(:server_cinematic_complete, @patience)
      Instance.remove_entity(zone, guid)
      refute_packet(:server_cinematic_end, 1_000)
    end

    test "two players who hand in at the same time each have their own scene", %{
      id: id,
      zone: zone
    } do
      other = id + 1
      on_exit(fn -> MemoryStore.reset(other) end)
      {first, second} = {hand_in(zone, id), hand_in(zone, other)}

      for guid <- [first, second],
          do:
            assert(
              eventually(fn -> hidden?(zone, guid) end, @patience),
              "the hall is in view of #{guid}"
            )

      assert eventually(fn -> plays(zone) == 2 end, @patience)
      Instance.cinematic_state(zone, first, 3)
      assert eventually(fn -> not any_hidden?(zone, first) end, @patience)
      assert hidden?(zone, second)
      Instance.cinematic_state(zone, second, 3)
      assert eventually(fn -> not any_hidden?(zone, second) end, @patience)
      assert script_errors(zone) == []
    end

    test "a player's pet stays with them", %{id: id, zone: {zone_id, instance_id} = zone} do
      guid = player(zone, id, [1, 1], @throne, 2)
      # (any creature does for a pet)
      effect = %{
        effect: %{dataBits00: 40_973, durationTime: 0, passive: true},
        spell4_id: 27_002,
        cast_root: 1
      }

      :sys.replace_state(Instance.via_tuple(zone_id, instance_id), &Pets.summon(&1, guid, effect))
      [pet] = creatures_of(zone, 40_973, @throne, 30.0)

      Instance.quest_complete(zone, guid, @quest, @reward, false)
      assert eventually(fn -> hidden?(zone, guid) end, @patience)
      refute pet.entity.guid in Instance.hidden_units(zone, guid)
      assert script_errors(zone) == []
    end

    test "the hall comes back as it ends, whatever the client reports", %{id: id, zone: zone} do
      guid = hand_in(zone, id)
      assert_action(zone, {:timer, {:fill_hall, ^guid}, 46_300, ^guid}, @patience)
      assert eventually(fn -> hidden?(zone, guid) end, @patience)
      trigger(zone, "BlademothersRefuge", :on_timer, [{:fill_hall, guid}, guid])
      assert eventually(fn -> not any_hidden?(zone, guid) end, @patience)
      assert script_errors(zone) == []
    end

    test "a player who leaves the game while it plays comes back with the quest completed, and no scene",
         %{
           id: id,
           zone: zone
         } do
      guid = hand_in(zone, id)
      await_packet(:server_cinematic_complete, @patience)
      assert eventually(fn -> hidden?(zone, guid) end, @patience), "the hall is still in view"
      Instance.remove_entity(zone, guid)
      assert state(id) == 3

      back = enter(zone, connection(), id: id, position: @throne, character: [level: 37])
      refute_packet(:server_cinematic_notify, 1_000)
      refute any_hidden?(zone, back), "the hall is not back with them"
      # The time at which the scene would have ended comes for who is not there any more.
      trigger(zone, "BlademothersRefuge", :on_timer, [{:fill_hall, guid}, guid])
      refute any_hidden?(zone, back)
      assert plays(zone) == 1
      assert script_errors(zone) == []
    end
  end

  describe "Tresayne's introduction" do
    @viewer %{guid: 0x2000_0042, position: @throne, faction: 166, race: 1}
    # It holds the black for 0.6 s; the times below are counted from there.
    @hold 600

    test "comes out of the black in 1.5 s and goes back to it in its last second" do
      packets = scene()

      assert [
               %{delay: 0, type: 2, duration_start: 0, duration_mid: @hold, duration_end: 1_500}
               | _
             ] =
               for(%World.ServerCinematicCameraTransition{} = t <- packets, do: t)

      # The first of the two sets how it ends: in the client a start of 0 ms went to black at once.
      assert [
               %{
                 delay: 0,
                 end_transition: 2,
                 duration_start: 1_000,
                 duration_mid: 0,
                 duration_end: 1_500
               },
               %{delay: 47_767, end_transition: 0}
             ] = for(%World.ServerCinematicCamera{} = t <- packets, do: t)
    end

    test "is the models' six takes, each with its camera, back to back" do
      packets = scene()

      cameras =
        for %World.ServerCinematicCameraAttach{} = a <- packets,
            do: {a.delay - @hold, a.attach_id}

      assert cameras == [
               {-@hold, 7},
               {5_467, 8},
               {7_967, 9},
               {21_033, 10},
               {26_433, 11},
               {29_467, 12}
             ]

      # VisualEffect rows whose modelSequenceIdTarget00 is ModelSequence 5645 to 5650 (Cinematic_Misc_01 to 06), on each
      # of the six models.
      effects = [
        {0, 11_096},
        {5_467, 11_097},
        {7_967, 11_098},
        {21_033, 15_318},
        {26_433, 15_319},
        {29_467, 15_320}
      ]

      for %World.ServerCinematicActorAdd{creature2_id: id, unit_id: unit} when id != 0 <- packets do
        played =
          for %World.ServerCinematicVisualEffectAdd{unit_id: ^unit} = e <- packets,
              do: {e.delay - @hold, e.visual_effect_id}

        assert played == effects, "creature #{id}"
      end
    end

    test "has the lines and the voice at their times" do
      packets = scene()

      assert for(
               %World.ServerCinematicText{} = t <- packets,
               do: {t.delay - @hold, t.localized_text_id}
             ) ==
               [
                 {5_450, 580_716},
                 {7_950, 0},
                 {8_100, 580_717},
                 {13_250, 0},
                 {13_350, 580_718},
                 {16_750, 0},
                 {16_850, 580_719},
                 {21_600, 0},
                 {21_700, 580_720},
                 {25_500, 0},
                 {25_600, 580_721},
                 {31_000, 0},
                 {40_850, 580_722},
                 {48_167, 0}
               ]

      sounds =
        for %World.ServerCinematicVisualEffectAdd{unit_id: 0x2000_0042} = e <- packets,
            do: {e.delay - @hold, e.visual_effect_id}

      assert sounds == [
               {-@hold, 21_853},
               {0, 35_598},
               {5_450, 35_599},
               {8_000, 35_600},
               {25_600, 35_601},
               {27_000, 42_184},
               {40_750, 35_602}
             ]
    end

    test "stands on the hall's floor: the models at WorldLocation2 40038, and a copy of the player before the throne" do
      {:ok, l} = Store.get_world_location(40_038)

      packets = scene()

      actors =
        for %World.ServerCinematicActorAdd{} = a <- packets, do: {a.creature2_id, a.position}

      {[{0, player}], models} = Enum.split_with(actors, &(elem(&1, 0) == 0))

      assert Enum.sort(Enum.map(models, &elem(&1, 0))) == [
               50_517,
               50_519,
               50_521,
               50_523,
               50_525,
               51_609
             ]

      for {id, at} <- models,
          do: assert(distance(at, {l.position0, l.position1, l.position2}) < 0.01, "#{id}")

      # The captured guards (40960) of the hall stand at this height; the place is the recording's, left of Dorian.
      {x, y, z} = player
      assert_in_delta y, -716.56, 0.05
      assert_in_delta x, 2190.58, 0.5
      assert_in_delta z, -3405.98, 0.5

      # It faces the throne.
      [copy] = for %World.ServerCinematicActorAdd{creature2_id: 0} = a <- packets, do: a.unit_id

      assert [angle] =
               for(%World.ServerCinematicActorAngle{unit_id: ^copy} = a <- packets, do: a.angle)

      assert_in_delta angle, 0.05, 0.5
    end
  end

  test "the drills' bot presses the stone, which has neither an activate spell nor a text" do
    assert BezgelorWorld.DayOne.Knowledge.usable?(@stone)
    refute BezgelorWorld.DayOne.Knowledge.usable?(@teeth)
  end

  test "the stone does nothing before Deathbringer Sybil is spoken with", %{id: id, zone: zone} do
    guid = player(zone, id, [0, 0])
    use_stone(zone, guid)
    refute eventually(fn -> script(zone, "PathHoldout") != nil or alive(zone) != [] end, 3_000)
    assert objectives(id) == [0, 0]
    assert script_errors(zone) == []
  end

  test "leaving the arena ends the trial, and using the stone again starts it from the first wave",
       %{
         id: id,
         zone: zone
       } do
    guid = player(zone, id, [1, 0])
    use_stone(zone, guid)
    stop_clock(zone)
    assert next_wave() == {@event, 0}
    wave(zone, hd(@waves))

    Instance.player_moved(zone, guid, @away, nil)
    assert ending() == {@event, @fail_leave}
    assert eventually(fn -> alive(zone) == [] end, @patience)

    Instance.player_moved(zone, guid, @beside, nil)

    refute eventually(fn -> script(zone, "PathHoldout") != nil or alive(zone) != [] end, 6_000),
           "coming back started it"

    use_stone(zone, guid)
    assert next_wave() == {@event, 0}
    assert objectives(id) == [1, 0]
    assert script_errors(zone) == []
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp player(zone, id, progress, position \\ @beside, state \\ 1) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: state,
      flags: 2,
      objectives: progress,
      checklist: %{},
      reset: nil
    })

    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 37],
        health: 5_000_000
      )

    # (the attackers would kill a player who stands there while a slow machine gets on)
    BezgelorWorld.GodMode.set(guid, true)
    on_exit(fn -> BezgelorWorld.GodMode.set(guid, false) end)
    guid
  end

  # The trial won, the player before Tresayne: the quest is handed in.
  defp hand_in(zone, id) do
    guid = player(zone, id, [1, 1], @throne, 2)
    [_tresayne] = creatures_of(zone, @tresayne, @throne, 15.0)
    Instance.quest_complete(zone, guid, @quest, @reward, false)
    assert eventually(fn -> state(id) == 3 end, @patience), "not handed in: #{inspect(state(id))}"
    guid
  end

  defp scene, do: @viewer |> TresayneIntro.build() |> Cinematic.packets(@viewer)

  # The units that said one of `texts`, once each time they did.
  defp shouted(zone, units, texts) do
    guids = for u <- units, do: u.entity.guid

    Enum.sort(
      for {_, {:say, who, {:line, text}}} <- actions(zone), who in guids, text in texts, do: who
    )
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

    :ok
  end

  # Are Tresayne and the guards by her stairs out of the player's view?
  defp hidden?(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.all?(hall(zone), &(&1 in hidden))
  end

  # Is one of them?
  defp any_hidden?(zone, guid) do
    hidden = Instance.hidden_units(zone, guid)
    Enum.any?(hall(zone), &(&1 in hidden))
  end

  defp hall(zone) do
    units =
      for id <- [@tresayne, @guard], c <- creatures_of(zone, id, @throne, 60.0), do: c.entity.guid

    assert length(units) > 1
    units
  end

  defp plays(zone),
    do: Enum.count(actions(zone), &match?({_, {:cinematic, _, TresayneIntro}}, &1))

  defp state(id, quest \\ @quest), do: get_in(MemoryStore.dump(id), [:quests, quest, :state])

  defp forward(test) do
    receive do
      {:sent, opcode, _data, _verdict} -> send(test, {:bystander, opcode})
      _ -> :ok
    end

    forward(test)
  end

  defp use_stone(zone, guid) do
    [stone] = creatures_of(zone, @stone, @site, 5.0)
    # ClientActivateUnit: the stone has no activate spell.
    Instance.activate_unit(zone, guid, stone.entity.guid, :plain, 0)
    stone.entity.guid
  end

  # The run starts no timer of 3 s or more from here on: the clock's next wave (9 s) and the limit (36 s) would race
  # the kills on a slow machine.
  defp stop_clock(zone) do
    run = eventually(fn -> script(zone, "PathHoldout") end, @patience)
    assert run, "no holdout runs"
    hold_timers(zone, run.id, 3_000)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp alive(zone),
    do: for(id <- @all, c <- creatures_of(zone, id, @site, 90.0), c.entity.health > 0, do: c)

  # The living attackers, once they are these creatures.
  defp wave(zone, creatures) do
    now = fn -> zone |> alive() |> Enum.map(& &1.entity.creature_id) |> Enum.sort() end
    assert eventually(fn -> now.() == Enum.sort(creatures) end, @patience), inspect(now.())
    alive(zone)
  end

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

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt(:math.pow(x1 - x2, 2) + :math.pow(y1 - y2, 2) + :math.pow(z1 - z2, 2))
end
