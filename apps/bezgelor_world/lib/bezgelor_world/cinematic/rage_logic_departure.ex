defmodule BezgelorWorld.Cinematic.RageLogicDeparture do
  @moduledoc """
  "GC185 - Rage Logic Departure": the ship leaves the asteroid, and what is left of Axiom in the control room, with the film's end
  title. Played to a player who takes an Escape Pod, before they leave (world 1627, `BezgelorWorld.Scripts.RageLogicAxiom`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=FuS35KQq2RQ&t=815s to 13:59).

  From the client data: the actors, Creature2 70063 (camera), 70064 (space), 70065 (Axiom), 70066 (title) and 70067 (ship); their
  sequence's 22.033 s; the camera's two shots, the second from the frame its first bone jumps from space to the control room
  (10.433 s); the sound, VisualEffect 48272. Where it stands: WorldLocation2 49651, the boss intro's place once more, which nothing
  else names.

  From the recording: in colour for the first five seconds, then black and white to the end. Guessed: that the black and white is
  VisualEffect 46875, the arrival's sky "CinematicVintageOuterspace" with a second's fade.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.RageLogicScene

  @duration 22_033
  @scene %{
    origin: {-161.97589, -837.27057, -63.936806},
    duration: @duration,
    actors: [{70_063, []}, {70_064, []}, {70_065, []}, {70_066, []}, {70_067, []}],
    shots: [{7, 0}, {8, 10_433}],
    sound: 48_272,
    effects: [{46_875, [delay: 5_200, duration: @duration - 5_200]}]
  }

  @impl true
  def build(viewer), do: RageLogicScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
