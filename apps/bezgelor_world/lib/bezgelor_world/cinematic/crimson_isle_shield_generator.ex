defmodule BezgelorWorld.Cinematic.CrimsonIsleShieldGenerator do
  @moduledoc """
  "GC007 - Shield Generator" (Crimson Isle): the generator's shield goes down. Played when the player has disabled
  the power regulators (`BezgelorWorld.Scripts.CrimsonIsleCinematics`). Retail:
  https://www.youtube.com/watch?v=4UHJH34Y1OU&t=564s

  No capture holds it; it is put together from the client data and that video:

    * the generator is the map's own prop 1373867. The world unit the captures place there (Creature2 33458,
      "Crimson Isle - Shield Generator - GC007 Active prop") plays the scene bound to the prop: VisualEffect 11096 is
      its model's sequence "Cinematic_Misc_01", all 14.533 s of it;
    * the model's next two sequences are the two shots, cut at 4.667 s (the video cuts there), and the Spline2
      cameras 9879 (4.6 s) and 9880 (9.433 s) are as long;
    * the music is VisualEffect 22508 and the sounds are 22513, with 21853 muting the game's audio, as in
      `BezgelorWorld.Cinematic.CrimsonIsleOnCreate`. Nobody speaks.

  The shield itself is the island's sky. VisualEffect 36672 on the player fades to WorldSky 248, the one without it,
  over 13 s; in the video the shield is faint 5 s to 7 s into the scene and gone from 9 s. It is ended with the scene
  (it has no length of its own and would keep the shield down for good). The client's own ClientEvents 106 and 107
  ("Crimson Isle - Q5573 Act 1 Sky Change") hold that sky from 1 s after 5573 or 5575 is achieved; after a test
  command without the quest the shield comes back.

  Guessed: the fades, and that the shield's sky effect starts with the scene.
  """
  use BezgelorWorld.Cinematic

  @generator 33_458
  @generator_prop 1_373_867
  @position {-7763.114, -949.2301, -273.4618}
  @whole_scene 11_096
  @music 22_508
  @sounds 22_513
  @mute_game_audio 21_853
  @shieldless_sky 36_672

  @shots [{9879, 0}, {9880, 4667}]
  @duration 14_533

  @impl true
  def build(viewer) do
    generator = actor(@generator, 0x6, nil, @position, prop: @generator_prop)

    new(id: 7, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(generator, [visual_effect(@whole_scene)])
    |> add_spline_shots(@shots)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid),
      visual_effect(@shieldless_sky, viewer.guid, duration: @duration, remove_on_camera_end: true)
    ])
  end
end
