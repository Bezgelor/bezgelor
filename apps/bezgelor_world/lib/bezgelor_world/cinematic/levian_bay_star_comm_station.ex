defmodule BezgelorWorld.Cinematic.LevianBayStarCommStation do
  @moduledoc """
  "GC030 - StarComm Station Activation" (Levian Bay): the station comes back to life. Played when the player has
  turned the power on for "Enter the Station" (5868, `BezgelorWorld.Scripts.LevianBayCinematics`). Retail:
  https://www.youtube.com/watch?v=9BXloggrupk&t=1323s

  No capture holds it; it is put together from the client data and that video:

    * two actors named GC030 stand at one place, the surface teleporter's (map prop 2978316): the cameras' model
      (70360) and the effects (70370). VisualEffect 45237 plays the sequence 7832 of each, all 28.333 s of it;
    * the cameras' model has the camera ids 7 to 15, one for each of its next nine sequences, whose lengths give the
      cuts. The video cuts there;
    * the sound is 46946 ("GC030_StarCommStation_FullMix": with the music), with 21853 muting the game's audio, as in
      `BezgelorWorld.Cinematic.LevianBayOnCreate`. Nobody speaks;
    * the bay's sky is closed at first: WorldSky 799, without its funnel cloud (VisualEffect 46868). The station's beam
      opens it: 797 (46869) has the hole in the clouds with the stars behind. The video fades from one to the other
      from 19.5 s, over a second. Each is ended by hand: they have no length of their own;
    * the first shot looks at the console the player has just used, so their own character is shown.

  Guessed: the fades at the start and the end.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {-2682.32, -1027.083, -5874.375}
  @cameras_model 70_360
  @effects 70_370

  @whole_scene 45_237
  @full_mix 46_946
  @mute_game_audio 21_853
  @closed_sky 46_868
  @open_sky 46_869

  @cameras [
    {7, 0},
    {8, 4467},
    {9, 6800},
    {10, 8800},
    {11, 10_967},
    {12, 12_967},
    {13, 15_300},
    {14, 17_633},
    {15, 22_567}
  ]
  @sky_opens 19_500
  @duration 28_333

  @impl true
  def build(viewer) do
    rig = actor(@cameras_model, 0x6, :math.pi(), @origin)
    effects = actor(@effects, 0x6, :math.pi(), @origin)

    new(id: 30, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(rig, [visual_effect(@whole_scene)])
    |> add_actor(effects, [visual_effect(@whole_scene)])
    |> add_rig_shots(rig, @cameras)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@full_mix, viewer.guid),
      visual_effect(@closed_sky, viewer.guid, duration: @sky_opens, remove_on_camera_end: true),
      visual_effect(@open_sky, viewer.guid,
        delay: @sky_opens,
        duration: @duration - @sky_opens,
        remove_on_camera_end: true
      ),
      %World.ServerCinematicActorVisibility{delay: 0, unit_id: viewer.guid, hide: false}
    ])
  end
end
