defmodule BezgelorWorld.Cinematic.ForestFightsBack do
  @moduledoc """
  "GC068 - Forest Fights Back" (Cinematic 68, Celestion): Greenbough Guardians rise out of the forest against the
  Dominion's loggers. Played as the player climbs onto the Guardian that takes them to Woodhaven ("Journey to
  Woodhaven", 6805, `BezgelorWorld.Scripts.JourneyToWoodhaven`), over the first part of the ride.

  No capture holds it: it is a reconstruction from the client data and two retail recordings
  (https://www.youtube.com/watch?v=Locb3H-F3X4, 0:19.7 to 1:02.3, and https://www.youtube.com/watch?v=UAxCB21ogxQ, 0:01.9
  to 0:40.9).

  From the client data:

    * the actors are the ten creatures named for it, Creature2 42000 and 42001 (Chua), 42002 (Camera), 42003 (Draken),
      42004 (Mechari), 42005 to 42007 and 42009 (the giants) and 42008 (RockFX). Their models share one origin and one
      timeline of five sequences, Cinematic_Misc_01 to 05 (ModelSequence 5645 to 5649), back to back over 39 s;
    * the Camera's model carries five cameras, numbers 7 to 11, one for each sequence. The cuts of both recordings fall on
      the sequences' starts to within 0.1 s;
    * the sound is VisualEffect 29994 (Play_gc068_Forest_Fghts_Back), with 21853 muting the game's audio as in the other
      cinematics. No text belongs to it, and the recordings show none.

  From the recordings: the fades. The game goes to black in 1.5 s, the scene begins 0.9 s later and comes out of the black
  in 1.4 s; it goes to black 1.3 s before its end, and the ride is back 0.4 s after it, in 0.9 s.

  Derived: the origin is WorldLocation2 33677, unrotated, which no table names (the origins of GC083 and GC105 are such
  rows too). With it the feet of the models stand on the terrain, the Draken's to 0.03 m.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @origin {1523.670044, -874.219971, -3150.580078}
  # A captured unit on an unrotated prop has this yaw.
  @angle 3.1415929794311523

  @camera 42_002
  @others [42_000, 42_001, 42_003, 42_004, 42_005, 42_006, 42_007, 42_008, 42_009]

  # The way in: {the game to black, black, the scene out of it}, and the way out. Every time below is counted from the
  # moment the first black ends.
  @way_in {1_500, 900, 1_400}
  @way_out {1_300, 400, 900}
  @to_black_ms elem(@way_in, 0)
  @lead_ms @to_black_ms + elem(@way_in, 1)

  # {start (ms), the VisualEffect that plays the take's sequence, camera}
  @takes [
    {0, 11_096, 7},
    {11_500, 11_097, 8},
    {18_700, 11_098, 9},
    {22_533, 15_318, 10},
    {24_933, 15_319, 11}
  ]
  @duration 39_000

  @sound 29_994
  @mute_game_audio 21_853

  @doc "The takes: `{start in ms, VisualEffect, camera}`, from the beginning of the scene, `lead_ms/0` after it is played."
  def takes, do: @takes

  @doc "From the climb to the beginning of the scene (ms)."
  def lead_ms, do: @lead_ms

  @impl true
  def build(viewer) do
    camera = actor(@camera, 0x6, @angle, @origin)
    actors = [camera | for(creature <- @others, do: actor(creature, 0x6, @angle, @origin))]

    {to_black, black, back} = @way_out
    ending = @lead_ms + @duration - to_black

    # (the world is in the picture until it is black: the Guardian walks off under the fade)
    c =
      new(id: 68, duration: @lead_ms + @duration, flags: 0x7, cancel: 2, hide_units: false)
      # (the way out; the way in is the first camera's)
      |> start_transition(transition(0, 0x1, 2, to_black, black, back))
      |> end_transition(transition(ending, 0x0, 0, to_black, black, back))

    actors
    |> Enum.reduce(c, &add_actor(&2, &1, sequences()))
    |> add_camera(shots(camera))
    |> add_keyframes([
      %World.ServerCinematicActorVisibility{delay: @to_black_ms, unit_id: 0, hide: true},
      visual_effect(@mute_game_audio, viewer.guid, delay: @lead_ms),
      visual_effect(@sound, viewer.guid, delay: @lead_ms)
    ])
  end

  defp sequences,
    do:
      for(
        {start, effect, _camera} <- @takes,
        do: visual_effect(effect, 0, delay: @lead_ms + start)
      )

  # One camera from take to take, on the Camera's model. The first comes through black (type 2): the client changes to it
  # as the screen is black, and needs up to half a second for it.
  defp shots(rig) do
    [{0, _effect, first} | rest] = @takes
    {to_black, black, out_of_black} = @way_in

    Enum.reduce(
      rest,
      actor_camera(rig, first, 0, true, 2, to_black, black, out_of_black),
      fn {start, _effect, number}, camera ->
        camera
        |> camera_attach(rig, @lead_ms + start, number)
        |> camera_transition(@lead_ms + start, 0, 0, 0, 0)
      end
    )
  end
end
