defmodule BezgelorWorld.Cinematic.ExoLabX39Ravager do
  @moduledoc """
  Straining to be Heard: Drusera is found as she leads the player out of Exo-Lab X39, and what she held down gets up.

  Two shots of a recording (FD5bjh9uK10, 16:02 to 16:17): she stands in the shut door at the hall's south end and
  turns; then the hall from the south, the Strain Ravager down in her blue light before the red screens, who gets up,
  comes out of the light and roars, and stands when the picture goes white. The cameras are estimates from its frames
  and the map's props (the door is prop 9617, the Ravager's platform prop 7496); no table names the scene. What she
  says in it is said by the map script, in the chat and in a bubble over her as the recording has it. The script also
  takes the hall's own Ravager from the viewers for the scene's length: he stands in the same place and would cover
  this one.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorProtocol.Packets.World

  @duration 15_000
  # The second shot: 7.5 s after the first.
  @cut 7_500
  @drusera {-3.2, -8.2, 45.2}
  @ravager {-4.41, -5.73, -54.4}
  # Going down, on the ground, and up when it ends (sequences 5438, 5439 and 5440 of his model); the same from the ground
  # on; and the blue light over his whole body, which takes a second to go out.
  # Rows that draw what the recording shows; none names the lab.
  @goes_down 6_320
  @down 13_066
  @light 13_912
  @roar 760
  # Read off the frames: the cut at 16:09.7, up from 16:11.4, out of the light at 16:12.4, the roar right after it.
  @up_ms @cut + 1_700
  @free_ms @cut + 2_700

  def duration_ms, do: @duration
  @doc "When the Ravager is seen (ms)."
  def cut_ms, do: @cut

  @doc "The effects that show the hall's own Ravager going down and held there: the pose and the light."
  def held_down, do: [@goes_down, @light]

  @doc """
  The unit id of the scene's Drusera for the player `guid`: her lines name it, so that their bubble is over her
  (`Scripts.TheStrain`). At the end of the range a scene's actors have, which the counter of `Cinematic.next_id/0` is
  far from.
  """
  def drusera_id(guid), do: 0x7F000000 + rem(guid, 0xFFFFFF)

  @impl true
  def build(viewer) do
    # Her own unit and the Ravager's are the zone's: what is in the scene is a copy of each.
    drusera = %{actor(49_290, 0x6, 0.0, @drusera) | unit_id: drusera_id(viewer.guid)}
    ravager = actor(49_391, 0x6, :math.pi(), @ravager)

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 1_000, 0, 500))
    # (the shutter 7 is the white one)
    |> end_transition(transition(@duration - 1_000, 0x0, 1, 1_000, 0, 1_500))
    |> add_actor(drusera, [])
    |> add_actor(ravager, [
      visual_effect(@down, 0, duration: @up_ms),
      visual_effect(@light, 0, duration: @free_ms - 1_000),
      visual_effect(@roar, 0, delay: @free_ms)
    ])
    |> add_camera(door())
    |> add_camera(hall())
    # (a scene hides the player otherwise; the recording has them stand before her at the door)
    |> add_keyframes([
      %World.ServerCinematicActorVisibility{delay: 50, unit_id: viewer.guid, hide: false},
      visual_effect(42_841, viewer.guid, remove_on_camera_end: true)
    ])
  end

  # From the west side of the door, over the growth, at her and the player before her.
  defp door do
    [
      %World.ServerCinematicCameraPosVel{delay: 0, position: {-16.0, -2.7, 38.4}},
      %World.ServerCinematicCameraPosVel{delay: 0, position: {-5.0, -6.2, 45.6}, target: true}
    ]
    |> camera_transition(0, 0, 500, 0, 500)
  end

  # From the hall's middle, straight at the platform. (With no blend at all the client showed this shot first.)
  defp hall do
    [
      %World.ServerCinematicCameraPosVel{delay: @cut, position: {-4.4, -5.6, -6.0}},
      %World.ServerCinematicCameraPosVel{delay: @cut, position: {-4.4, -1.6, -54.4}, target: true}
    ]
    |> camera_transition(@cut, 0, 250, 0, 250)
  end
end
