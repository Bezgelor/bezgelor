defmodule BezgelorWorld.Cinematic.TresayneIntro do
  @moduledoc """
  "GC083 - Tresayne Intro" (Cinematic 83, the Everpool Sanctum in Wilderrun): Tresayne Toria receives the player who
  passed her trials, and a sister comes in from the north with the Strain in her. Played to the player who hands in
  "Blademother's Refuge" (quest 6371, `BezgelorWorld.Scripts.BlademothersRefuge`).

  No capture holds it: it is a reconstruction from the client data and a retail recording
  (https://www.youtube.com/watch?v=KmENzJVhUa0&t=2949, the scene from 49:11 to 50:00).

  From the client data:

    * the actors are six of the seven creatures named for it, Creature2 50517 (Artemis), 50519 (Dorian), 50521
      (Strain), 50523 (Torine), 50525 (Tresayne) and 51609 (Sword Swipe); 50515 (Camera) is not used. The six actors'
      models share one origin and one timeline of six sequences, Cinematic_Misc_01 to 06 (ModelSequence 5645 to 5650),
      back to back over 48.167 s; the models' own movement brings the actors in and takes them out, and none is hidden;
    * every one of the models carries six cameras, numbers 7 to 12, one for each sequence. The cuts of the recording fall
      on the sequences' starts to within 0.1 s;
    * the lines are the texts 580716 to 580722, "Hmmm. Impressive." to "Prepare yourselves. The time has come."; the
      voice is five clips, SoundEvents Play_Cinematic_GC083_TresayneToria_01, 02, 03, 03b and 04 (VisualEffects 35599,
      35600, 35601, 42184 and 35602), and the effects bed Play_gc083_Tresayne_Intro_SoundFX (35598), with 21853 muting
      the game's audio as in the other cinematics.

  From the recording: when each line shows and when each clip starts (to a quarter of a second), and the fades. The
  player stands before the throne too, at Dorian's right hand (49:32 to 49:37): the Draken who plays in this recording,
  and an Aurin at the same place in another one (https://www.youtube.com/watch?v=lLX5OSLGu1g&t=959), so it is a copy of
  the player. Its place is measured in the picture by Dorian's and Artemis's, to about 0.3 m.

  Derived: the origin is WorldLocation2 40038, unrotated. With it Artemis, Dorian and, at the end, Tresayne, 0.45 to
  0.52 m under the origin in their models, are at the height of the hall's floor, where the captured guards (40960)
  stand at -716.54 to -716.58.
  """
  use BezgelorWorld.Cinematic

  # The screen is black when it starts (`BezgelorWorld.Scripts.BlademothersRefuge` sees to it), and the first take comes
  # out of the black. The client needs up to half a second to go from the game's camera to the scene's, and the game shows
  # through meanwhile: so the black is held, and every time below is counted from its end.
  @hold_ms 600
  @fade_ms 1_500

  alias BezgelorCore.Telegraph

  @origin {2184.933594, -716.093506, -3379.276611}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  # The player's copy: {5.65, -0.46, -26.7} from the origin, turned to the throne (the captured Tresayne's place).
  @player {2190.584, -716.554, -3405.977}
  @throne {2188.831, -706.8945, -3442.254}

  @tresayne 50_525
  @others [50_517, 50_519, 50_521, 50_523, 51_609]

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {5_467, 11_097, 8},
    {7_967, 11_098, 9},
    {21_033, 15_318, 10},
    {26_433, 15_319, 11},
    {29_467, 15_320, 12}
  ]
  @duration 48_167

  @lines [
    {580_716, 5_450, 7_950},
    {580_717, 8_100, 13_250},
    {580_718, 13_350, 16_750},
    {580_719, 16_850, 21_600},
    {580_720, 21_700, 25_500},
    {580_721, 25_600, 31_000},
    {580_722, 40_850, @duration}
  ]

  @effects_bed 35_598
  # {VisualEffect, start (ms)}: 03b is the second half of the line 03 begins ("What's this?").
  @voice [{35_599, 5_450}, {35_600, 8_000}, {35_601, 25_600}, {42_184, 27_000}, {35_602, 40_750}]
  @mute_game_audio 21_853

  @impl true
  def build(viewer) do
    tresayne = actor(@tresayne, 0x6, @angle, @origin)
    actors = [tresayne | for(creature <- @others, do: actor(creature, 0x6, @angle, @origin))]

    c =
      new(id: 83, duration: @hold_ms + @duration, flags: 0x7, cancel: 2)
      # (the way out of the scene: to black in the last second, and back to the game; the way in is the first camera's)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, @fade_ms))
      |> end_transition(transition(@hold_ms + @duration - 1000, 0x0, 0, 1000, 0, 1000))

    c = Enum.reduce(actors, c, &add_actor(&2, &1, sequences()))
    # (creature 0 is a copy of the player)
    c = add_actor(c, actor(0, 0x7, Telegraph.angle_to(@player, @throne), @player))

    c =
      Enum.reduce(@lines, c, fn {text, from, to}, c ->
        add_text(c, text, @hold_ms + from, @hold_ms + to)
      end)

    c
    |> add_camera(camera(tresayne))
    |> add_keyframes(
      [
        visual_effect(@mute_game_audio, viewer.guid),
        visual_effect(@effects_bed, viewer.guid, delay: @hold_ms)
      ] ++
        for({effect, at} <- @voice, do: visual_effect(effect, viewer.guid, delay: @hold_ms + at))
    )
  end

  defp sequences,
    do:
      for(
        {start, effect, _camera} <- @takes,
        do: visual_effect(effect, 0, delay: @hold_ms + start)
      )

  # One camera from take to take, on Tresayne's model.
  defp camera(tresayne) do
    [{0, _, first} | rest] = @takes

    Enum.reduce(
      rest,
      actor_camera(tresayne, first, 0, true, 2, 0, @hold_ms, @fade_ms),
      fn {start, _effect, number}, camera ->
        camera
        |> camera_attach(tresayne, @hold_ms + start, number)
        |> camera_transition(@hold_ms + start, 0, 1500, 0, 1500)
      end
    )
  end
end
