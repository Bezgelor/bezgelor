defmodule BezgelorWorld.Cinematic.OutpostM13Departure do
  @moduledoc """
  "GC179 - Outpost 13 Departure": the shuttle takes off from the asteroid with something on board, and the film's end title.
  Played to a player who takes the shuttle's ladder, before they leave (world 1319, `BezgelorWorld.Scripts.OutpostM13`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=UXxj9Q5NgyA&t=1004s to 17:13).

  From the client data:

    * the actors, Creature2 70337 (camera), 70338 (ship), 70339 (the terminite) and 70340 (title), and their sequence's 28.667 s;
    * the camera's attachments 7 and 8 are its two shots, the second from 16.5 s;
    * where it stands: WorldLocation2 49672, which nothing else names. It is the place of the parked shuttle the map has as prop
      1250626, beside the ladder. That prop is away meanwhile (`ShiphandScene`);
    * the sound, VisualEffect 48261 (Play_GC179_M13_Departure_FullMix), and the subtitles, LocalizedText 721293 to 721295.

  From the recording: the subtitles' times, the second and a half it fades in and out over, and that it is in colour until 11.6 s
  and black and white from there. Guessed: that the black and white is VisualEffect 46875, the arrival's sky
  "CinematicVintageOuterspace" with a second's fade.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.ShiphandScene

  @duration 28_667
  @scene %{
    origin: {-414.235168, -487.490021, 109.543701},
    duration: @duration,
    fade: {1_500, 1_500},
    actors: [70_337, 70_338, 70_339, 70_340],
    props_away: [{1_250_626, {-414.235, -487.49, 109.544}}],
    shots: [{7, 0}, {8, 16_500}],
    sound: 48_261,
    texts: [
      {721_293, 1_000, 8_800},
      {721_294, 8_900, 15_300},
      {721_295, 15_400, 21_600}
    ],
    effects: [{46_875, [delay: 11_600, duration: @duration - 11_600]}]
  }

  @impl true
  def build(viewer), do: ShiphandScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
