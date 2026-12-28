defmodule BezgelorWorld.Cinematic.DruseraRecording do
  @moduledoc """
  "GC105 - Drusera Holographic Recordings": the damaged recording #16 of the Nursery Observation Rooms (Blighthaven), in
  which Drusera's hologram breaks free. Played to the player who starts the fifth Holographic Recording Panel
  (`BezgelorWorld.Scripts.HolographicRecordings`).

  No capture holds it: it is a reconstruction from the client data and a recording of the live game
  (https://www.youtube.com/watch?v=pELeR-F4CAE&t=2211, the scene from 36:52 to 37:05).

  From the client data:

    * the actors are the two creatures named for it, Creature2 65434 (Camera) and 65437 (Drusera). Their models share one
      origin and one timeline of 11.667 s with three sequences back to back, Cinematic_Misc_01 to 03 (ModelSequence 5645 to
      5647); the hologram is not there for the first 3.3 s by its own animation;
    * the camera model carries a camera for each sequence, numbers 7 to 9 as in the other models of the kind. The recording
      cuts where the sequences start: the second, a close-up of her face, lasts 0.2 s;
    * the sound is Play_GC105_Drusera_Holographic_Recording_SoundFX (VisualEffect 42652), with 21853 muting the game's audio
      as in the other cinematics;
    * the origin is WorldLocation2 47192 in that room, unrotated, which nothing else names.

  From the recording: the fades.
  """
  use BezgelorWorld.Cinematic

  @origin {2523.083, -1250.943, -6836.583}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  @camera 65_434
  @drusera 65_437

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [{0, 11_096, 7}, {5_933, 11_097, 8}, {6_167, 11_098, 9}]
  @duration 11_667
  @fade_ms 1_000

  @sound 42_652
  @mute_game_audio 21_853

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @impl true
  def build(viewer) do
    rig = actor(@camera, 0x6, @angle, @origin)
    sequences = for {start, effect, _camera} <- @takes, do: visual_effect(effect, 0, delay: start)

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, @fade_ms, 0, @fade_ms))
    |> end_transition(transition(@duration - @fade_ms, 0x0, 0, @fade_ms, 0, @fade_ms))
    |> add_actor(rig, sequences)
    |> add_actor(actor(@drusera, 0x6, @angle, @origin), sequences)
    |> add_rig_shots(rig, for({start, _effect, camera} <- @takes, do: {camera, start}))
    |> add_keyframes([
      visual_effect(@mute_game_audio, viewer.guid),
      visual_effect(@sound, viewer.guid)
    ])
  end
end
