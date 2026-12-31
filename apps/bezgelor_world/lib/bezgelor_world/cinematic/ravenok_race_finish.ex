defmodule BezgelorWorld.Cinematic.RavenokRaceFinish do
  @moduledoc """
  The scene at the finish of "Ravenok Racer" (Challenge 511): the picture goes through black, and the camera circles the
  finish while the crowd cheers and the rivals come in.

  No capture holds it. It is a reconstruction from a recording of the retail race
  (https://www.youtube.com/watch?v=6E0y0Kt7RiA&t=275, 4:35.5 to 4:46.3) and the client's tables: Spline2 10236, which nothing
  else uses, is a circle of 20 m round (-2345, -3391), 5 m over the ground, that starts on the far side of the finish, where
  the recording's camera looks back up the road. The world's units stay in the picture. The cinematic's own id is not known (0).
  """
  use BezgelorWorld.Cinematic

  @camera 10_236
  # Its nodes run in 0.0916 s of their own time for three quarters of the circle; the recording shows some 140 degrees in 9.5 s.
  @speed 0.005
  @duration 10_300

  def duration, do: @duration

  @impl true
  def build(_viewer) do
    new(id: 0, duration: @duration, flags: 0x7, cancel: 2, hide_units: false)
    |> start_transition(transition(0, 0x1, 2, 500, 0, 500))
    |> end_transition(transition(@duration - 500, 0x0, 0, 500, 0, 500))
    |> add_camera(
      spline_camera(@camera, 0, 0, @speed)
      |> camera_transition(0, 2, 500, 0, 500)
    )
  end
end
