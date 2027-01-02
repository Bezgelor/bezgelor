defmodule BezgelorWorld.Cinematic.JudgeKainLosesAnArm do
  @moduledoc """
  "GC267 - Judge Kain Loses an Arm": Morek Throg's grenade at Kain's Camp, between the talk with Judge Kain and the
  defence of "The Justice Assembly" (4784, Algoroc). `BezgelorWorld.Scripts.QuestHoldouts` plays it before the defence begins.

  No capture holds it. It is a reconstruction from the client data and a recording of the live game
  (https://www.youtube.com/watch?v=NtYtp_dlICg&t=717, the scene from 11:59 to 12:44).

  From the client data:

    * the actors are the creatures named for it, Creature2 73047 (Camera), 73048 (Judge Kain), 73049 (Judge Kain, Armless),
      73050 (Justice Graybank), 73051 (Morek), 73052 (FX) and 75145 (Grenade). Their models share one origin and one
      timeline of fourteen sequences back to back, each played by a VisualEffect of its own; the two Kains are one
      model in two outfits, so the scene shows one of them at a time; who else is not in a take is out of sight by its own
      animation;
    * the origin is WorldLocation2 51344, where the FX and the Grenade stand in a capture of the world;
    * the camera model has a camera for each sequence, numbers 7 to 20 (its lookup; 6 is the generic one);
    * the words are texts 750124 to 750131, and the sound is Play_GC267_JudgeKainLosesAnArm_FullMix (VisualEffect 49455), with
      21853 muting the game's audio as in the other cinematics.

  From the recording: the times of the words, the fades, and that the last take follows the one before it at once, though
  there is a second between their sequences. In its first second the recording has the arm move more slowly than here; begun
  a second later the actors stand upright until then, so it begins with the cut.
  """
  use BezgelorWorld.Cinematic

  @origin {3861.09, -996.01, -3865.72}
  # A captured unit on an unrotated prop has this yaw, and so have the FX and the Grenade.
  @angle 3.1415929794311523

  @camera 73_047
  @kain 73_048
  @armless 73_049
  @others [73_050, 73_051, 73_052, 75_145]
  # When the explosion fills the picture, and their model draws the arm in.
  @armless_from 30_700

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {2_300, 11_097, 8},
    {6_167, 11_098, 9},
    {12_700, 15_318, 10},
    {16_400, 15_319, 11},
    {18_733, 15_320, 12},
    {21_133, 15_321, 13},
    {25_567, 15_322, 14},
    {27_367, 18_572, 15},
    {28_267, 18_190, 16},
    {29_267, 18_573, 17},
    {29_900, 18_574, 18},
    {33_067, 18_575, 19},
    {40_167, 18_576, 20}
  ]
  @duration 44_967
  # Out at the end, and the world in again.
  @fade_out_ms 1_400
  @world_in_ms 1_600
  # (out of the black the script brings on the talk)
  @fade_in_ms 1_500

  # {text, from, to}
  @words [
    {750_124, 3_400, 10_200},
    {750_125, 14_650, 17_900},
    {750_128, 19_400, 22_900},
    {750_129, 23_000, 28_000},
    {750_130, 28_550, 30_100},
    {750_126, 30_950, 32_100},
    {750_131, 34_250, 40_800},
    {750_127, 41_250, @duration}
  ]

  @sound 49_455
  @mute_game_audio 21_853

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = actor(@camera, 0x6, @angle, @origin)
    kain = actor(@kain, 0x6, @angle, @origin)
    armless = actor(@armless, 0x6, @angle, @origin)
    sequences = for {start, effect, _camera} <- @takes, do: visual_effect(effect, 0, delay: start)

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, @fade_out_ms, 0, @world_in_ms))
    |> end_transition(transition(@duration - @fade_out_ms, 0x0, 0, @fade_out_ms, 0, @world_in_ms))
    |> add_actor(rig, sequences)
    |> add_actor(kain, sequences)
    |> actor_visibility(kain, @armless_from, true)
    |> add_actor(armless, sequences)
    |> actor_visibility(armless, 0, true)
    |> actor_visibility(armless, @armless_from, false)
    |> then(
      &Enum.reduce(@others, &1, fn creature, c ->
        add_actor(c, actor(creature, 0x6, @angle, @origin), sequences)
      end)
    )
    |> then(&Enum.reduce(@words, &1, fn {text, from, to}, c -> add_text(c, text, from, to) end))
    |> add_rig_shots(rig, for({start, _effect, camera} <- @takes, do: {camera, start}), @fade_in_ms)
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@sound, viewer.guid)
    ])
  end
end
