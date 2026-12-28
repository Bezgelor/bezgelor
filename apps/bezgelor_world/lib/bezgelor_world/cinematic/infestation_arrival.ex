defmodule BezgelorWorld.Cinematic.InfestationArrival do
  @moduledoc """
  "GC180 - Infestation Arrival": Captain Tolben's ship comes to a derelict in deep space, in the manner of an old black-and-white
  film, something moves in its vents, and the last shot, in colour, ends behind the group aboard the Blue Sparrow. Played to each
  player who begins the mission (world 1232, `BezgelorWorld.Scripts.InfestationCinematics`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=iTLWx8Evla8&t=5s to 0:32).

  From the client data:

    * the actors, Creature2 70347 (camera), 70348 (ship), 70349 (space), 70350 (title), 70351 (space station) and 70352 (player),
      and their sequence's 26.667 s;
    * the camera's attachments 7 to 10 are its four shots; "Cinematic_Misc_01" to "_04" cut them at 8.033 s, 11.633 s and 19.5 s
      (the recording's cuts are within 0.2 s of these);
    * where it stands: WorldLocation2 49654, where the players appear. From there the last shot shows Captain Tolben, a player at
      the entrance and the viewer where the recording does;
    * the viewer stands on attachment 22 of the "Player" model, about 6.5 m behind the entrance, facing the ship's bow;
    * the sound, VisualEffect 48269 (Play_GC180_Infestation_Arrival_FullMix), and the subtitles, LocalizedText 721473 to 721476.

  From the recording: the subtitles' times, black and white until the last shot, that this shot comes out of black and shows the
  world (Tolben, the rest of the group, the enemies beyond), and a second to black at the end. Guessed: that the black and white
  is VisualEffect 46873, the sky "CinematicVintageOuterspace".
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.ShiphandScene

  @duration 26_667
  @aboard 19_500
  @scene %{
    origin: {0.029314, -499.916656, 11.480595},
    duration: @duration,
    fade: {1_000, 1_000},
    actors: [70_347, 70_348, 70_349, 70_350, 70_351, 70_352],
    props_away: [],
    shots: [{7, 0}, {8, 8_033}, {9, 11_633}, {10, @aboard, 1_200}],
    sound: 48_269,
    texts: [
      {721_473, 500, 3_600},
      {721_476, 3_900, 8_300},
      {721_474, 8_700, 11_500},
      {721_475, 12_700, 18_900}
    ],
    effects: [{46_873, [duration: @aboard]}],
    arrive: {70_352, 22, @aboard}
  }

  # (No cinematic id: the client's Cinematic table ends at 104.)
  @impl true
  def build(viewer), do: ShiphandScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
