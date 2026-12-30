defmodule BezgelorWorld.Cinematic.RageLogicScene do
  @moduledoc """
  What the three cinematics of Rage Logic have in common (`RageLogicArrival`, `RageLogicBossIntro`, `RageLogicDeparture`).

  Each is a set of models (the "GC183" to "GC185" rows of Creature2) that share one origin and one clock: the sequence
  "Cinematic_Misc_00" (7832, played by VisualEffect 45237) runs each of them through the whole cinematic, and the camera model's
  attachments 7, 8 and 9 are its shots. The scene fades in from black, out to black over its last second, and may be skipped.
  """
  import BezgelorWorld.Cinematic

  @whole_sequence 45_237
  @mute_game_audio 21_853

  @doc """
  Builds one. `scene`: `:origin`, `:duration` (ms), `:actors` (`[{Creature2 id, actor options}]`, the camera first), `:shots`
  (`[{camera attachment, when it begins}]`), `:sound` (VisualEffect) and `:effects` (`[{VisualEffect, options}]` on the viewer).
  """
  def build(viewer, %{duration: duration} = scene) do
    c =
      new(duration: duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1000))
      |> end_transition(transition(duration - 1000, 0x0, 0, 1000, 0, 1000))

    # A map prop without a rotation is, for a unit, a half turn.
    c =
      for {creature, opts} <- scene.actors, reduce: c do
        c -> add_actor(c, actor(creature, 0x6, :math.pi(), scene.origin, opts), [visual_effect(@whole_sequence)])
      end

    [{camera, _} | _] = scene.actors
    camera = get_actor(c, camera)

    shots =
      for {attachment, delay} <- scene.shots, reduce: [] do
        shots -> shots |> camera_attach(camera, delay, attachment) |> camera_transition(delay, 0)
      end

    c
    |> add_camera(shots)
    |> scale_transition(2, 1500, 0, 1500)
    |> add_keyframes(
      for({id, opts} <- Map.get(scene, :effects, []), do: visual_effect(id, viewer.guid, opts)) ++
        [visual_effect(@mute_game_audio, viewer.guid), visual_effect(scene.sound, viewer.guid)]
    )
  end
end
