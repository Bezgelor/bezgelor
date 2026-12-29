defmodule BezgelorWorld.Cinematic.ElyonaTheMadIntro do
  @moduledoc """
  "GC104 - Elyona The Mad Intro": the bridge of the Genesis Chamber (the Nursery, Blighthaven), then Elyona the Mad rising
  on her platform. Played to a player who arrives in the chamber (`BezgelorWorld.Scripts.GenesisChamber`).

  No capture holds it: it is a reconstruction from the client data and a recording of the live game
  (https://www.youtube.com/watch?v=s_dsM-5JwJQ).

  From the client data:

    * the actors are the four creatures named for it, Creature2 65421 (Camera), 65422 (Elyona), 65553 (Light) and 65554
      (Fog). Their models share one origin and one timeline of 13.333 s with five sequences back to back,
      Cinematic_Misc_01 to 05 (ModelSequence 5645 to 5649);
    * the camera model carries a camera for each sequence, numbered from 7 as in the other models of the kind;
    * the sounds are VisualEffect 42650 and the music is 42649 (type 8: SoundZoneKit 1047, SoundMusicSet 268), with 21853
      muting the game's audio as in the other cinematics;
    * her voice comes with her line, text 558142: no VisualEffect has it. The client plays a text's own sound event when
      a cinematic shows the text (WildStar64.exe 0x1405cecb0), here 61454, 4.73 s long;
    * the line starts at 6.333 s, just after the cut to the third take. There the loud and quiet parts of the voice's file
      fit the movement of her model's jaw best (6.32 s), and the text stays for as long as the voice;
    * the origin is WorldLocation2 47308, her own place in the chamber, which no table names.

  From the recording: the fades, and that nothing on the screen offers to skip it. Its cuts come where the sequences start, within a tenth of a second.
  """
  use BezgelorWorld.Cinematic

  @origin {2539.015, -1194.991, -8822.056}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  @camera 65_421
  @cast [65_422, 65_553, 65_554]

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {1_733, 11_097, 8},
    {6_100, 11_098, 9},
    {7_967, 15_318, 10},
    {9_833, 15_319, 11}
  ]
  @duration 13_333
  @fade_ms 1_500
  @fade_in_ms 1_000

  @sounds 42_650
  @music 42_649
  @mute_game_audio 21_853

  # Her line brings its own voice (SoundEvent 61454): a VisualEffect for it would play it twice.
  @line 558_142
  @line_at 6_333
  @line_ms 4_730

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = actor(@camera, 0x6, @angle, @origin)
    sequences = for {start, effect, _camera} <- @takes, do: visual_effect(effect, 0, delay: start)

    scene =
      new(duration: @duration, flags: 0x7, cancel: 0)
      |> start_transition(transition(0, 0x1, 2, @fade_ms, 0, @fade_ms))
      |> end_transition(transition(@duration - @fade_ms, 0x0, 0, @fade_ms, 0, @fade_ms))
      |> add_actor(rig, sequences)

    @cast
    |> Enum.reduce(scene, &add_actor(&2, actor(&1, 0x6, @angle, @origin), sequences))
    |> add_rig_shots(
      rig,
      for({start, _effect, camera} <- @takes, do: {camera, start}),
      @fade_in_ms
    )
    |> add_text(@line, @line_at, @line_at + @line_ms)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@music, viewer.guid),
      visual_effect(@sounds, viewer.guid)
    ])
  end
end
