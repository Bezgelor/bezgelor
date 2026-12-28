defmodule BezgelorWorld.Cinematic.LevianBayEscape do
  @moduledoc """
  "GC032 - Escape From Levian Bay": the stolen Exile transport ship leaves the bay. Played when the player uses the
  Navigation Controls for "A Daring Escape" (5866), before the ship sets them down in Ellevar
  (`BezgelorWorld.Scripts.LevianBayCinematics`). Retail: https://www.youtube.com/watch?v=9BXloggrupk&t=2536s

  No capture holds it; it is put together from the client data and that video:

    * the ship and all around it are the map's own prop 1168901. The world unit the captures place there (34156,
      "Generic Unit - Cinematic Active Prop Controller 1") plays the scene bound to the prop: VisualEffect 11096 is its
      model's sequence 5645, 15 s;
    * the camera is the one of the model 60319 (camera id 7), at the same place with the same sequence: one shot;
    * the subtitles are the texts 578481 to 578483, at the times the video shows them, to 0.4 s; VisualEffect 30559 is
      the voice of all three. The music is 29033 ("Play_gc032_EscapeFromLevianBay") and the sounds are 25127, with
      21853 muting the game's audio, as in `BezgelorWorld.Cinematic.LevianBayOnCreate`.

  Guessed: the fades.
  """
  use BezgelorWorld.Cinematic

  @origin {-2517.065, -958.967, -4931.453}
  @ship 34_156
  @ship_prop 1_168_901
  @camera_model 60_319

  @whole_scene 11_096
  @voice 30_559
  @music 29_033
  @sounds 25_127
  @mute_game_audio 21_853
  @duration 15_000

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = actor(@camera_model, 0x6, :math.pi(), @origin)
    ship = actor(@ship, 0x6, nil, @origin, prop: @ship_prop)

    new(id: 32, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(ship, [visual_effect(@whole_scene)])
    |> add_actor(rig, [visual_effect(@whole_scene)])
    |> add_rig_shots(rig, [{7, 0}])
    |> add_text(578_481, 4900, 10_400)
    |> add_text(578_482, 10_700, 13_900)
    |> add_text(578_483, 14_000, 15_000)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid),
      visual_effect(@voice, viewer.guid, delay: 4900)
    ])
  end
end
