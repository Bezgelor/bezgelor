defmodule BezgelorWorld.Cinematic.CalidorsAugmentation do
  @moduledoc """
  "GC065 - Calidor's Augmentation" (Cinematic 65, the Recombination Chamber in Ellevar): the beaten
  Calidor Antevian crawls into the recombination machine and comes out half machine. Played when the
  player uses the Exit Teleporter Panel for "Blinding Light" (quest 6882,
  `BezgelorWorld.Scripts.BlindingLight`).

  No capture holds it: it is a reconstruction from the client data and a retail recording
  (https://www.youtube.com/watch?v=B46Igugjx3c, the scene from 14:49 to 15:49).

  From the client data:

    * Cinematic 65; the actors are the three creatures named for it, Creature2 43370 (Calidor), 50782
      (Calidor Augmented, the same model in other clothes) and 69756 (Teleport FX);
    * the machine is the map's own prop 2643522 (Cine_Ellevar_CallidorsAugmentation_EXPORT_augmentor.m3),
      and the captured unit 34156, "Cinematic Active Prop Controller 1", stands on it, bound to it: an
      effect played on that unit moves the prop. The prop's place, unrotated, is the origin of all
      the scene's models;
    * every model has the same ten sequences, Cinematic_Misc_01 to 10 (ModelSequence 5645 to 5654), back
      to back over 59.967 s, and Calidor's model carries ten cameras, numbers 7 to 16, one for each.
      The cuts of the recording fall on the sequences' starts to within 0.1 s;
    * the sound is VisualEffect 47139 (Play_GC065_CallidorsAugmentation_FullMix, 63.7 s, kept with the
      spoken lines), with 21853 muting the game's audio as in the other cinematics;
    * the five lines are the texts 578518 to 578522, "Yes!" to "Soon all will know the truth that I
      have seen...".

  From the recording: when each line shows (to a third of a second) and the fade to black at the end.
  Chosen here: one Calidor makes way for the other on the cut to the seventh take, where the beam
  fills the picture and the first mechanical foot comes out of it.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {-2911.69482421875, -1090.8062744140625, -2565.310791015625}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  @calidor 43_370
  @augmented 50_782
  @teleport_fx 69_756
  @controller 34_156
  @machine_prop 2_643_522

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {4_367, 11_097, 8},
    {10_300, 11_098, 9},
    {17_000, 15_318, 10},
    {24_033, 15_319, 11},
    {28_033, 15_320, 12},
    {30_367, 15_321, 13},
    {41_500, 15_322, 14},
    {49_533, 18_572, 15},
    {52_867, 18_190, 16}
  ]
  @augmented_from 30_367
  @duration 59_967

  @lines [
    {578_518, 42_400, 44_100},
    {578_519, 44_400, 46_300},
    {578_520, 46_800, 50_600},
    {578_521, 50_800, 53_600},
    {578_522, 53_800, 58_900}
  ]

  @full_mix 47_139
  @mute_game_audio 21_853

  @doc "The takes: `{start in ms, VisualEffect, camera}`."
  def takes, do: @takes

  @impl true
  def build(viewer) do
    calidor = actor(@calidor, 0x6, @angle, @origin)
    augmented = actor(@augmented, 0x6, @angle, @origin)

    {machine_actors, machine_frames} = machine(viewer)

    c =
      new(id: 65, duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 1000, 0, 1500))
      |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
      |> add_actor(calidor, sequences())
      |> actor_visibility(calidor, @augmented_from, true)
      |> add_actor(augmented, sequences())
      |> actor_visibility(augmented, 0, true)
      |> actor_visibility(augmented, @augmented_from, false)
      |> add_actor(actor(@teleport_fx, 0x6, @angle, @origin), sequences())

    c = Enum.reduce(machine_actors, c, &add_actor(&2, &1, sequences()))
    c = Enum.reduce(@lines, c, fn {text, from, to}, c -> add_text(c, text, from, to) end)

    c
    |> add_camera(camera(calidor, augmented))
    |> add_keyframes(
      machine_frames ++
        [
          visual_effect(@mute_game_audio, viewer.guid),
          visual_effect(@full_mix, viewer.guid)
        ]
    )
  end

  defp sequences(unit_id \\ 0),
    do: for({start, effect, _camera} <- @takes, do: visual_effect(effect, unit_id, delay: start))

  # The machine plays on the world's own controller unit, which a cinematic hides with every other unit
  # at its start and the prop with it: shown again at once. Without one in view, an actor is bound to the prop.
  defp machine(viewer) do
    case controller(viewer) do
      nil ->
        {[actor(@controller, 0x6, @angle, @origin, prop: @machine_prop)], []}

      guid ->
        shown = %World.ServerCinematicActorVisibility{delay: 50, unit_id: guid, hide: false}
        {[], [shown | sequences(guid)]}
    end
  end

  defp controller(%{visible_creature: fun}) when is_function(fun, 1), do: fun.(@controller)
  defp controller(_viewer), do: nil

  # One camera from take to take, on the Calidor the take shows.
  defp camera(calidor, augmented) do
    [{0, _, first} | rest] = @takes

    Enum.reduce(rest, actor_camera(calidor, first, 0, true, 0), fn {start, _effect, number},
                                                                   camera ->
      on = if start < @augmented_from, do: calidor, else: augmented

      camera
      |> camera_attach(on, start, number)
      |> camera_transition(start, 0, 1500, 0, 1500)
    end)
  end
end
