defmodule BezgelorWorld.Cinematic.OutpostM13Arrival do
  @moduledoc """
  "GC176 - Outpost M13 - Ship Arrival": the group's ship comes down to the asteroid, in the manner of an old black-and-white film,
  with the mission's title. Played to each player the Exit Panel takes down (world 1319, `BezgelorWorld.Scripts.OutpostM13`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=UXxj9Q5NgyA&t=237s to 4:31).

  From the client data:

    * the actors, Creature2 70287 (camera), 70288 (ship), 70289 (title), 70290 and 70291 (the creatures) and 70292 (a critter), and
      their sequence's 34 s;
    * the camera's attachments 7 to 10 are its four shots; "Cinematic_Misc_01" to "_04" cut them at 3.9 s, 7.567 s and 12.233 s
      (the recording's cuts are within 0.2 s of these);
    * where it stands: WorldLocation2 49828, which nothing else names. From there the ship's last frame is, place and heading, the
      landed ship the map has as prop 1050346, 26 m from where the group arrives. That prop is away meanwhile
      (`ShiphandScene`);
    * the sound, VisualEffect 48260 (Play_GC176_M13_Arrival_FullMix), and the subtitles, LocalizedText 721284, 721286 and 721287.

  From the recording: the subtitles' times, black and white until the camera passes behind a rock 26 s in, and a second and a half
  to black at the end. Guessed: that the black and white is VisualEffect 46873, the sky "CinematicVintageOuterspace", and the
  second it fades in over (the recording has it in full as the loading screen goes).
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.ShiphandScene

  @duration 34_000
  @scene %{
    origin: {-153.702515, -509.448792, -125.59024},
    duration: @duration,
    fade: {1_000, 1_500},
    actors: [70_287, 70_288, 70_289, 70_290, 70_291, 70_292],
    props_away: [{1_050_346, {-103.514, -526.743, -165.36}}],
    shots: [{7, 0}, {8, 3_900}, {9, 7_567}, {10, 12_233}],
    sound: 48_260,
    texts: [
      {721_284, 1_000, 8_400},
      {721_286, 8_500, 13_000},
      {721_287, 13_100, 22_400}
    ],
    effects: [{46_873, [duration: 26_000]}]
  }

  # (No cinematic id: the client's Cinematic table ends at 104.)
  @impl true
  def build(viewer), do: ShiphandScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
