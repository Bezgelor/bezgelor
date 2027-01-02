defmodule BezgelorWorld.CinematicTest do
  @moduledoc """
  The NexusForever cinematics, ported: packet order as NF `CinematicBase.StartPlayback`,
  ids in the cinematic range, faction and race choices, and (with the client
  oracle) every packet of every cinematic accepted by the client's parser.
  """
  use ExUnit.Case, async: true

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World

  alias BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.{
    CalidorsAugmentation,
    CrimsonIsleDominionInvasion,
    CrimsonIsleEldanAnnihilator,
    CrimsonIsleOnCreate,
    CrimsonIsleShieldGenerator,
    ElderootAwakens,
    ElderootBurns,
    EverstarGroveOnCreate,
    FallenStars,
    ForestFightsBack,
    InfestationArrival,
    InfestationDeparture,
    LevianBayElderCube,
    LevianBayEscape,
    LevianBayOnCreate,
    LevianBayStarCommStation,
    NorthernWildsOnCreate,
    NoviceTutorialCombatProjector,
    NoviceTutorialOnEnter,
    OpeningDoorsGenesis,
    OpeningDoorsRescue,
    OutpostM13Arrival,
    OutpostM13Departure,
    RageLogicArrival,
    RageLogicBossIntro,
    RageLogicDeparture,
    TreacherousTerritory,
    TresayneIntro
  }

  @cinematics [
    NorthernWildsOnCreate,
    EverstarGroveOnCreate,
    CrimsonIsleDominionInvasion,
    CrimsonIsleEldanAnnihilator,
    CrimsonIsleOnCreate,
    CrimsonIsleShieldGenerator,
    BezgelorWorld.Cinematic.CrashedShipEscape.FistOfAzrion,
    BezgelorWorld.Cinematic.CrashedShipEscape.Widowmaker,
    BezgelorWorld.Cinematic.DepartmentWeapon.BigBaby,
    BezgelorWorld.Cinematic.DepartmentWeapon.XPeriment,
    LevianBayElderCube,
    LevianBayEscape,
    LevianBayOnCreate,
    LevianBayStarCommStation,
    NoviceTutorialOnEnter,
    NoviceTutorialCombatProjector,
    ElderootAwakens,
    ElderootBurns,
    OpeningDoorsGenesis,
    OpeningDoorsRescue,
    CalidorsAugmentation,
    OutpostM13Arrival,
    OutpostM13Departure,
    InfestationArrival,
    InfestationDeparture,
    RageLogicArrival,
    RageLogicBossIntro,
    RageLogicDeparture,
    TreacherousTerritory,
    TresayneIntro,
    ForestFightsBack,
    FallenStars.Morgano,
    FallenStars.Ravar
  ]
  @exile %{guid: 0x2000_0042, position: {4100.0, -660.0, -5140.0}, faction: 167, race: 1}
  @dominion %{guid: 0x2000_0043, position: {40.0, -852.0, -530.0}, faction: 166, race: 4}

  defp packets(module, viewer), do: Cinematic.packets(module.build(viewer), viewer)

  test "every cinematic starts with ServerCinematicNotify and ends with the closing notify and Complete" do
    for module <- @cinematics do
      cinematic = module.build(@exile)
      packets = Cinematic.packets(cinematic, @exile)

      assert [%World.ServerCinematicNotify{flags: 7, cancel_mode: 2} = start | _] = packets
      assert start.delay == cinematic.duration
      assert start.cinematic_id == cinematic.cinematic_id

      assert [
               %World.ServerCinematicNotify{flags: 0, cancel_mode: 0, cinematic_id: 0} = close,
               %World.ServerCinematicComplete{}
             ] =
               Enum.take(packets, -2)

      assert close.delay == cinematic.duration
    end
  end

  # The client plays a text's own sound event when a scene shows it (WildStar64.exe 0x1405cecb0). Of the texts with one
  # (LocalizedText.soundEventId) that these scenes show, two have it in a VisualEffect too, and a scene with both would
  # play the voice twice (GitHub #3752).
  @voices %{578_436 => 30_481, 578_488 => 30_513}

  test "no scene plays a voice twice, with its text and with an effect" do
    scenes = Map.new(@cinematics, &{&1, packets(&1, @exile)})
    shown = fn packets -> for %World.ServerCinematicText{localized_text_id: id} <- packets, do: id end

    for {module, packets} <- scenes, {text, effect} <- @voices, text in shown.(packets) do
      refute Enum.any?(packets, &match?(%{visual_effect_id: ^effect}, &1)),
             "#{inspect(module)}: #{effect} with #{text}"
    end

    # (each of the two is in a scene)
    assert Map.keys(@voices) -- Enum.flat_map(scenes, fn {_, packets} -> shown.(packets) end) ==
             []
  end

  test "Northern Wilds: NF's order (start transition, actors, player view, texts, camera, scale, keyframes)" do
    packets = packets(NorthernWildsOnCreate, @exile)
    kinds = Enum.map(packets, & &1.__struct__)

    assert kinds == [
             World.ServerCinematicNotify,
             World.ServerCinematicCamera,
             World.ServerCinematicActorAdd,
             World.ServerCinematicActorAngle,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicActorAdd,
             World.ServerCinematicActorAngle,
             World.ServerCinematicStart,
             World.ServerCinematicActorVisibility,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicText,
             World.ServerCinematicCameraSpline,
             World.ServerCinematicCameraTransition,
             World.ServerCinematicScaleTransition,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicVisualEffectAdd,
             World.ServerCinematicNotify,
             World.ServerCinematicComplete
           ]

    [_, _, %World.ServerCinematicActorAdd{unit_id: pod_actor, creature2_id: 13_562} | _] = packets
    assert pod_actor >= 0x4000_0000

    # The actor's visual effects play on it; the keyframes on the player.
    effects =
      for %World.ServerCinematicVisualEffectAdd{} = e <- packets,
          do: {e.visual_effect_id, e.unit_id}

    assert {7913, pod_actor} in effects
    assert {8345, @exile.guid} in effects

    assert [%{localized_text_id: 578_135, delay: 2900}, %{localized_text_id: 0, delay: 5700} | _] =
             for(%World.ServerCinematicText{} = t <- packets, do: t)
  end

  test "Northern Wilds: the drop pod the player can see gets its visual effect" do
    viewer = Map.put(@exile, :visible_creature, fn 13_649 -> 0x1000_0777 end)

    effects =
      for %World.ServerCinematicVisualEffectAdd{} = e <- packets(NorthernWildsOnCreate, viewer),
          do: {e.visual_effect_id, e.unit_id}

    assert {7913, 0x1000_0777} in effects
  end

  test "Everstar Grove: the player rides the ship (platform, 022B, transition position)" do
    packets = packets(EverstarGroveOnCreate, @exile)

    [%World.ServerCinematicActorAdd{unit_id: ship}] =
      for %World.ServerCinematicActorAdd{creature2_id: 48_242} = a <- packets, do: a

    [%World.ServerCinematicActorAdd{unit_id: player_actor}] =
      for %World.ServerCinematicActorAdd{creature2_id: 0} = a <- packets, do: a

    assert %World.ServerCinematicPlatformAdd{
             actor_unit_id: ^player_actor,
             platform_unit_id: ^ship,
             attachment_id: 23
           } =
             Enum.find(packets, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert %World.ServerCinematicTransitionPosition{position: {4100.0, -660.0, -5140.0}} =
             Enum.find(packets, &match?(%World.ServerCinematicTransitionPosition{}, &1))

    assert Enum.any?(packets, &match?(%World.ServerCinematic022B{}, &1))
    # The second camera's spline starts at 4133 ms (see the moduledoc).
    assert %World.ServerCinematicCameraSpline{spline_id: 10_823, delay: 4133, spline_mode: 0} =
             Enum.find(
               packets,
               &match?(%World.ServerCinematicCameraSpline{spline_id: 10_823}, &1)
             )
  end

  test "Novice tutorial: Dorian for Exiles, Artemis for the Dominion; seat by race; holo flicker" do
    exile = packets(NoviceTutorialOnEnter, @exile)
    dominion = packets(NoviceTutorialOnEnter, @dominion)

    creatures = fn ps -> for %World.ServerCinematicActorAdd{creature2_id: id} <- ps, do: id end
    assert 73_427 in creatures.(exile) and 73_446 in creatures.(exile)
    assert 73_484 in creatures.(dominion) and 73_584 in creatures.(dominion)

    assert %{attachment_id: 69} =
             Enum.find(exile, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert %{attachment_id: 24} =
             Enum.find(dominion, &match?(%World.ServerCinematicPlatformAdd{}, &1))

    assert length(
             for %World.ServerCinematicActorVisibility{hide: _, unit_id: u} <- exile,
                 u != 0,
                 do: u
           ) == 5

    assert Enum.any?(
             exile,
             &match?(%World.ServerCinematicFlags{delay: 32_500, flags: 262_143}, &1)
           )

    assert Enum.any?(exile, &match?(%World.ServerCinematicVisualEffectEnd{delay: 16_100}, &1))
  end

  test "Combat projector: 10 s, the player on the camera actor at the simulation start, a white-out" do
    packets = packets(NoviceTutorialCombatProjector, @exile)
    assert [%World.ServerCinematicNotify{delay: 10_000} | _] = packets
    assert Enum.count(packets, &match?(%World.ServerCinematicActorAdd{}, &1)) == 24
    assert Enum.any?(packets, &match?(%World.ServerCinematicPlatformAdd{attachment_id: 71}, &1))
    assert Enum.any?(packets, &match?(%World.ServerCinematicCamera{delay: 8500, flags: 0}, &1))
    assert Enum.any?(packets, &match?(%World.ServerCinematicScaleTransition{type: 2}, &1))
  end

  test "Outpost M-13: each at the place the client's table has for it, cut as its camera is, the map's own ship away" do
    for {module, location, actors, shots, duration, sound, prop, texts} <- [
          {OutpostM13Arrival, 49_828, Enum.to_list(70_287..70_292),
           [{7, 0}, {8, 3_900}, {9, 7_567}, {10, 12_233}], 34_000, 48_260, 1_050_346,
           [721_284, 721_286, 721_287]},
          {OutpostM13Departure, 49_672, Enum.to_list(70_337..70_340), [{7, 0}, {8, 16_500}],
           28_667, 48_261, 1_250_626, [721_293, 721_294, 721_295]}
        ] do
      packets = packets(module, @exile)
      assert module.duration_ms() == duration
      assert %World.ServerCinematicNotify{delay: ^duration} = hd(packets)

      {models, [controller]} =
        Enum.split(for(%World.ServerCinematicActorAdd{} = a <- packets, do: a), length(actors))

      assert Enum.map(models, & &1.creature2_id) == actors
      {:ok, at} = BezgelorData.get_world_location(location)
      assert at.worldId == 1319

      for %{position: {x, y, z}} <- models do
        assert_in_delta x, at.position0, 0.001
        assert_in_delta y, at.position1, 0.001
        assert_in_delta z, at.position2, 0.001
      end

      # An actor bound to the map's own ship plays the ship's AP_State3_Idle (away), from the start to the end.
      assert %{creature2_id: 34_156, active_prop_id: ^prop, delay: 0} = controller
      away = controller.unit_id

      assert Enum.any?(packets, fn
               %World.ServerCinematicVisualEffectAdd{delay: 0} = v ->
                 v.unit_id == away and v.visual_effect_id == 18_643

               _ ->
                 false
             end)

      camera = hd(models).unit_id

      assert shots ==
               for(
                 %World.ServerCinematicCameraAttach{parent_unit_id: ^camera} = c <- packets,
                 do: {c.attach_id, c.delay}
               )

      # Every model runs its whole sequence; the sound is the viewer's.
      effects =
        for %World.ServerCinematicVisualEffectAdd{} = e <- packets,
            do: {e.visual_effect_id, e.unit_id}

      for %{unit_id: id} <- models, do: assert({45_237, id} in effects)
      assert {sound, @exile.guid} in effects

      lines = for %World.ServerCinematicText{} = t <- packets, do: {t.delay, t.localized_text_id}
      assert texts == for({_, id} <- lines, id != 0, do: id)
      assert lines == Enum.sort(lines) and Enum.all?(lines, fn {delay, _} -> delay < duration end)
    end
  end

  test "Infestation: each at the place the client's table has for it, cut as its camera is" do
    for {module, location, actors, shots, duration, sound, texts, grey} <- [
          {InfestationArrival, 49_654, Enum.to_list(70_347..70_352),
           [{7, 0}, {8, 8_033}, {9, 11_633}, {10, 19_500}], 26_667, 48_269,
           [721_473, 721_476, 721_474, 721_475], {0, 19_500}},
          {InfestationDeparture, 49_655, Enum.to_list(70_353..70_358),
           [{7, 0}, {8, 6_300}, {9, 13_033}], 20_000, 48_270, [721_482, 721_484, 721_485],
           {6_300, 20_000}}
        ] do
      packets = packets(module, @exile)
      assert module.duration_ms() == duration
      assert %World.ServerCinematicNotify{delay: ^duration} = hd(packets)

      models =
        for %World.ServerCinematicActorAdd{creature2_id: id} = a <- packets, id != 0, do: a

      assert Enum.map(models, & &1.creature2_id) == actors
      {:ok, at} = BezgelorData.get_world_location(location)
      assert at.worldId == 1232

      for %{position: {x, y, z}} <- models do
        assert_in_delta x, at.position0, 0.001
        assert_in_delta y, at.position1, 0.001
        assert_in_delta z, at.position2, 0.001
      end

      camera = hd(models).unit_id

      assert shots ==
               for(
                 %World.ServerCinematicCameraAttach{parent_unit_id: ^camera} = c <- packets,
                 do: {c.attach_id, c.delay}
               )

      effects = for %World.ServerCinematicVisualEffectAdd{} = e <- packets, do: e
      played = Enum.map(effects, &{&1.visual_effect_id, &1.unit_id})
      for %{unit_id: id} <- models, do: assert({45_237, id} in played)
      assert {sound, @exile.guid} in played

      # Black and white for this part of it.
      {from, until} = grey
      assert [%{delay: ^from} = sky] = Enum.filter(effects, &(&1.visual_effect_id == 46_873))

      assert [^until] =
               for(
                 %World.ServerCinematicVisualEffectEnd{} = e <- packets,
                 e.visual_effect_unique_id == sky.visual_effect_unique_id,
                 do: e.delay
               )

      lines = for %World.ServerCinematicText{} = t <- packets, do: {t.delay, t.localized_text_id}
      assert texts == for({_, id} <- lines, id != 0, do: id)
      assert lines == Enum.sort(lines) and Enum.all?(lines, fn {delay, _} -> delay < duration end)
    end
  end

  test "Infestation's arrival ends with the viewer and the group in the picture" do
    packets = packets(InfestationArrival, @exile)
    actors = for %World.ServerCinematicActorAdd{} = a <- packets, do: a
    [platform] = Enum.filter(actors, &(&1.creature2_id == 70_352))

    # The viewer's copy, on the "Player" model.
    assert [%{unit_id: copy, delay: 0}] = Enum.filter(actors, &(&1.creature2_id == 0))

    assert [%{actor_unit_id: ^copy, attachment_id: 22} = ride] =
             for(%World.ServerCinematicPlatformAdd{} = p <- packets, do: p)

    assert ride.platform_unit_id == platform.unit_id

    # The world, with the rest of the group, is hidden until the last shot; the viewer's own unit stays hidden.
    [{_, last_shot} | _] =
      Enum.reverse(
        for %World.ServerCinematicCameraAttach{} = c <- packets, do: {c.attach_id, c.delay}
      )

    shown = for %World.ServerCinematicActorVisibility{} = v <- packets, do: v

    assert [{0, true}, {^last_shot, false}] =
             for(%{unit_id: 0} = v <- shown, do: {v.delay, v.hide})

    guid = @exile.guid
    assert [{^last_shot, true}] = for(%{unit_id: ^guid} = v <- shown, do: {v.delay, v.hide})

    # The other mission arrivals show no players.
    others = packets(OutpostM13Arrival, @exile) ++ packets(InfestationDeparture, @exile)
    refute Enum.any?(others, &match?(%World.ServerCinematicPlatformAdd{}, &1))
    refute Enum.any?(others, &match?(%World.ServerCinematicActorVisibility{hide: false}, &1))
  end

  test "Opening Doors keeps projectiles on cinematic actors and removes them before the end" do
    for {module, missiles} <- [
          {OpeningDoorsGenesis, List.duplicate(7775, 8)},
          {OpeningDoorsRescue, [8091]}
        ] do
      frames = packets(module, @exile)
      actors = for %World.ServerCinematicActorAdd{unit_id: id} <- frames, do: id
      beams = for %World.ServerCinematicMissileActorAdd{} = beam <- frames, do: beam
      assert Enum.map(beams, & &1.spell4_client_missile_id) == missiles

      assert Enum.any?(frames, &match?(%World.ServerCinematicCameraTransition{delay: 0}, &1))

      for beam <- beams do
        assert beam.from_unit_id in actors
        assert beam.to_unit_id in actors

        assert Enum.any?(frames, fn
                 %World.ServerCinematicMissileActorRemove{missile_actor_unit_id: id, delay: t} ->
                   id == beam.missile_actor_unit_id and beam.delay < t and
                     t < module.duration_ms()

                 _ ->
                   false
               end)
      end
    end
  end

  test "the Genesis camera sweeps over four pairs of beams before zooming in on Drusera" do
    viewer = %{@exile | position: {-0.27, -766.9, 214.45}}
    frames = packets(OpeningDoorsGenesis, viewer)

    assert [{17_287, 0}, {17_630, 14_967}] ==
             for(%World.ServerCinematicCameraSpline{} = c <- frames, do: {c.spline_id, c.delay})

    [guide] = for %World.ServerCinematicActorAdd{creature2_id: 53_808} = a <- frames, do: a
    [focus] = for %World.ServerCinematicActorAdd{creature2_id: 53_782} = a <- frames, do: a
    [player] = for %World.ServerCinematicActorAdd{creature2_id: 0} = a <- frames, do: a
    assert player.delay == 0 and player.create_flags == 0x7
    assert player.position == viewer.position
    assert player.unit_id != viewer.guid
    assert guide.position == {0.56, -766.907, 246.064}
    assert focus.position == {0.56, -758.407, 246.064}
    assert guide.delay == 12_000 and guide.create_flags == 0x6

    [angle] =
      for %World.ServerCinematicActorAngle{} = a <- frames,
          a.unit_id == player.unit_id,
          do: a

    {x, _, z} = viewer.position
    {cx, _, cz} = focus.position
    assert angle.delay == 0
    assert_in_delta angle.angle, :math.atan2(x - cx, z - cz), 0.0001

    charges =
      for %World.ServerCinematicVisualEffectAdd{visual_effect_id: id} <- frames,
          id in [24_154, 24_192, 24_193, 24_194, 24_195, 24_196],
          do: id

    assert length(Enum.uniq(charges)) == 6

    pedestals =
      for %World.ServerCinematicActorAdd{creature2_id: id, position: pos} <- frames,
          id in [56_291, 56_292, 56_294, 56_295, 56_296, 56_297],
          do: pos

    assert length(Enum.uniq(pedestals)) == 6

    for {x, y, z} <- pedestals do
      assert y == -761.824
      assert_in_delta :math.sqrt(x * x + (z - 244.734) * (z - 244.734)), 43.0, 0.8
    end

    beams = for %World.ServerCinematicMissileActorAdd{} = beam <- frames, do: beam

    assert Enum.frequencies_by(beams, & &1.delay) == %{
             9000 => 2,
             9500 => 2,
             10_000 => 2,
             10_500 => 2
           }

    for beam <- beams do
      assert beam.to_unit_id == focus.unit_id

      assert Enum.any?(frames, fn
               %World.ServerCinematicVisualEffectAdd{visual_effect_id: 36_823} = glow ->
                 glow.unit_id == beam.from_unit_id and glow.delay < beam.delay

               _ ->
                 false
             end)
    end
  end

  # A viewer who skips a scene gets none of its later frames, and the client keeps the mark of a creature hidden by its
  # id (`Cinematic`, moduledoc): the Drusera of the Genesis Chamber was gone for good (#2706).
  test "no scene hides a creature of the world by its id, which a skipped scene would leave hidden" do
    # (the top of the creatures' ids: the scenes number their own actors from the bottom)
    npc = 0x4FFF_FFF0

    {:ok, modules} = :application.get_key(:bezgelor_world, :modules)

    scenes =
      for module <- modules,
          Code.ensure_loaded?(module),
          Cinematic in List.wrap(module.module_info(:attributes)[:behaviour]),
          do: module

    assert length(scenes) >= length(@cinematics)
    assert OpeningDoorsGenesis in scenes

    for module <- scenes,
        side <- [@exile, @dominion],
        viewer = Map.put(side, :visible_creature, fn _creature -> npc end),
        frame <- packets(module, viewer) do
      refute match?(%World.ServerCinematicActorVisibility{unit_id: ^npc, hide: true}, frame),
             "#{inspect(module)} hides a creature of the world"
    end
  end

  test "the Genesis fade takes the floating Drusera away before the scene ends" do
    frames = packets(OpeningDoorsGenesis, @exile)
    [guide] = for %World.ServerCinematicActorAdd{creature2_id: 53_808} = a <- frames, do: a
    [removal] = for %World.ServerCinematicActorRemove{} = m <- frames, do: m
    assert removal.unit_id == guide.unit_id
    duration = OpeningDoorsGenesis.duration_ms()
    assert duration - 1000 <= removal.delay and removal.delay < duration
  end

  test "the rescue holds a low shot of the fallen player through Drusera's closing cast" do
    frames = packets(OpeningDoorsRescue, @exile)
    [fallen] = for %World.ServerCinematicActorAdd{creature2_id: 0} = a <- frames, do: a
    [healer] = for %World.ServerCinematicActorAdd{creature2_id: 56_894} = a <- frames, do: a
    assert OpeningDoorsRescue.duration_ms() == 20_000
    assert fallen.position == OpeningDoorsRescue.landing()
    assert fallen.position == {0.0, -152.117, -222.0}
    assert fallen.delay == 0 and fallen.create_flags == 0x7
    assert healer.delay == 3000 and healer.create_flags == 0x6

    [turn] =
      for %World.ServerCinematicActorAngle{} = a <- frames,
          a.unit_id == healer.unit_id,
          do: a

    assert turn.delay == healer.delay
    assert_in_delta turn.angle, :math.atan2(-0.55, 5.2), 0.0001

    [pose] =
      for %World.ServerCinematicVisualEffectAdd{visual_effect_id: 32_109} = p <- frames, do: p

    assert pose.unit_id == fallen.unit_id and pose.delay == 0 and pose.remove_on_camera_end

    assert [{0, false, {-4.3, -151.55, -224.45}}, {0, true, {0.0, -149.82, -219.0}}] ==
             for(
               %World.ServerCinematicCameraPosVel{} = c <- frames,
               do: {c.delay, c.target, c.position}
             )

    fires = for %World.ServerCinematicActorAdd{creature2_id: 48_922} = f <- frames, do: f.unit_id

    assert length(fires) == 3

    assert fires ==
             for(
               %World.ServerCinematicVisualEffectAdd{visual_effect_id: 24_127} = f <- frames,
               do: f.unit_id
             )

    [heal] = for %World.ServerCinematicMissileActorAdd{} = m <- frames, do: m
    assert heal.from_unit_id == healer.unit_id and heal.to_unit_id == fallen.unit_id
    assert heal.delay == 17_000 and heal.spell4_client_missile_id == 8091

    assert %World.ServerCinematicMissileActorRemove{
             delay: 19_000,
             missile_actor_unit_id: heal.missile_actor_unit_id
           } in frames

    refute Enum.any?(frames, &match?(%World.ServerCinematicTransitionPosition{}, &1))

    subtitles = for %World.ServerCinematicText{} = t <- frames, do: t
    ids = Enum.map(subtitles, & &1.localized_text_id)
    assert ids == [618_143, 0, 618_147, 0, 618_148, 0, 618_149, 0]
    assert List.last(subtitles).delay == heal.delay
  end

  test "Rage Logic arrival: the ships on the map's own prop, three shots, black and white until 19 s" do
    packets = packets(RageLogicArrival, @exile)
    actors = for %World.ServerCinematicActorAdd{} = a <- packets, do: a
    assert Enum.map(actors, & &1.creature2_id) == [70_039, 70_040, 70_041]
    assert Enum.map(actors, & &1.active_prop_id) == [0, 0, 6_879_153]
    camera = hd(actors).unit_id
    shots = for %World.ServerCinematicCameraAttach{parent_unit_id: ^camera} = s <- packets, do: {s.attach_id, s.delay}
    assert shots == [{7, 0}, {8, 7_467}, {9, 12_333}]

    [%{visual_effect_unique_id: id}] = for %World.ServerCinematicVisualEffectAdd{visual_effect_id: 46_873} = v <- packets, do: v
    assert [%{delay: 19_000}] = for(%World.ServerCinematicVisualEffectEnd{visual_effect_unique_id: ^id} = e <- packets, do: e)
    assert %World.ServerCinematicNotify{delay: 27_667} = hd(packets)
  end

  test "Rage Logic's boss intro and departure: at the place the client's table has for them, cut as their camera is" do
    for {module, creatures, shots, duration} <- [
          {RageLogicBossIntro, [70_515, 70_516, 70_517], [{7, 0}, {8, 7_833}, {9, 12_400}], 15_667},
          {RageLogicDeparture, [70_063, 70_064, 70_065, 70_066, 70_067], [{7, 0}, {8, 10_433}], 22_033}
        ] do
      packets = packets(module, @exile)
      actors = for %World.ServerCinematicActorAdd{} = a <- packets, do: a
      assert Enum.map(actors, & &1.creature2_id) == creatures
      camera = hd(actors).unit_id
      assert shots == for(%World.ServerCinematicCameraAttach{parent_unit_id: ^camera} = s <- packets, do: {s.attach_id, s.delay})
      assert %World.ServerCinematicNotify{delay: ^duration} = hd(packets)

      {:ok, at} = BezgelorData.get_world_location(if(module == RageLogicBossIntro, do: 49_650, else: 49_651))
      {x, y, z} = hd(actors).position
      assert_in_delta x, at.position0, 0.001
      assert_in_delta y, at.position1, 0.001
      assert_in_delta z, at.position2, 0.001
    end
  end

  test "ids are unique across cinematics" do
    ids =
      for module <- @cinematics,
          p <- packets(module, @exile),
          id <-
            (case p do
               %World.ServerCinematicActorAdd{unit_id: id} -> [id]
               %World.ServerCinematicVisualEffectAdd{visual_effect_unique_id: id} -> [id]
               _ -> []
             end),
          do: id

    assert Enum.all?(ids, &(&1 >= 0x4000_0000))

    assert length(ids) == length(Enum.uniq(ids))
  end

  @tag :client_oracle
  @tag timeout: 600_000
  test "every packet of every cinematic is accepted by the client" do
    for module <- @cinematics, viewer <- [@exile, @dominion], packet <- packets(module, viewer) do
      payload = ClientOracle.encode(packet.__struct__, packet)

      assert :ok == ClientOracle.accepts?(packet.__struct__.opcode(), payload),
             "#{inspect(module)}: #{inspect(packet)}"
    end
  end
end
