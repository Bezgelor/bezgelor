defmodule BezgelorWorld.Cinematic.TerraformerSelfDestruct do
  @moduledoc """
  The Eldan Terraformer of the Blasted Fields (Whitevale) breaks: the end of "Mutually Assured Destruction" (5707, Exile, and
  5727, Dominion; `BezgelorWorld.Scripts.MutuallyAssuredDestruction`).

  Two recordings of the released game show it, both the Dominion's: FlamingGnats, Wildstar Dominion Playthrough 27 (2018),
  https://www.youtube.com/watch?v=uueIsInCGe8&t=2859s, and BezScemy, Wildstar Medic Gameplay Part 20 (2016),
  https://www.youtube.com/watch?v=FZv9IY_ZUGE&t=2543s. The Exile quest has the same tower and conditions in the client's
  tables and is taken to show the same.

    * The camera goes once round the tower on Spline2 10703, a circle of 160 m about it. The row's times run from 0 to 1, so the
      speed was measured in the client: at 0.05 the camera is where the recording's is through the whole scene (at 0.1 it
      goes round in 5.2 s).
    * The world stays in view: the tower is the world's own unit (Creature2 35456), and so is the end of its beam (67996).
      Neither is an actor here. The client itself turns them to their broken look when the player's quest is achieved (their
      animation priorities, prerequisite 13480), so the script does the quest's last step `broken_ms/0` into the scene.
    * It fades to black and back at both ends, half a second each way, and lasts 10.5 s.

  The client's Cinematic row is not known (0).
  """
  use BezgelorWorld.Cinematic

  @camera 10_703
  @camera_speed 0.05
  @fade 500
  @duration 10_500
  @broken 3_000

  @impl true
  def build(_viewer) do
    new(id: 0, duration: @duration, flags: 0x7, cancel: 2, hide_units: false)
    |> start_transition(transition(0, 0x1, 2, @fade, 0, @fade))
    |> end_transition(transition(@duration - @fade, 0x0, 0, @fade, 0, @fade))
    |> add_camera(
      spline_camera(@camera, 0, 0, @camera_speed)
      |> camera_transition(0, 0, @fade, 0, @fade)
    )
  end

  @doc "How long it lasts (ms)."
  def duration_ms, do: @duration

  @doc "How far into it the tower breaks (ms)."
  def broken_ms, do: @broken
end
