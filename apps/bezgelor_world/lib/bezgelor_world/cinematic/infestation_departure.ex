defmodule BezgelorWorld.Cinematic.InfestationDeparture do
  @moduledoc """
  "GC182 - Infestation Departure": the ship leaves with its haul, something is aboard, and the film's end title. Played to a player
  who takes "Return to Nexus" when the mission is done, before they leave (world 1232,
  `BezgelorWorld.Scripts.InfestationCinematics`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=iTLWx8Evla8&t=1246s to 21:10).

  From the client data:

    * the actors, Creature2 70353 (camera), 70354 (ship), 70355 (ekose), 70356 (space), 70357 (human) and 70358 (title), and their
      sequence's 20 s;
    * the camera's attachments 7 to 9 are its three shots, cut at 6.3 s and 13.033 s;
    * the sound, VisualEffect 48270 (Play_GC182_Infestation_Departure_FullMix), and the subtitles, LocalizedText 721482, 721484 and
      721485.

  From the recording: the subtitles' times, the fades, and that the first shot is in colour and the rest black and white. Guessed:
  where it stands, WorldLocation2 49655 (aboard the Blue Sparrow, beside the arrival's, and nothing else names it), and that the
  black and white is VisualEffect 46873, as in `InfestationArrival`.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.ShiphandScene

  @duration 20_000
  @inside 6_300
  @scene %{
    origin: {0.031111, -499.916656, -7.792266},
    duration: @duration,
    fade: {1_000, 1_000},
    actors: [70_353, 70_354, 70_355, 70_356, 70_357, 70_358],
    props_away: [],
    shots: [{7, 0}, {8, @inside}, {9, 13_033}],
    sound: 48_270,
    texts: [
      {721_482, 1_300, 6_800},
      {721_484, 7_300, 12_300},
      {721_485, 12_800, 19_200}
    ],
    effects: [{46_873, [delay: @inside, duration: @duration - @inside]}]
  }

  @impl true
  def build(viewer), do: ShiphandScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
