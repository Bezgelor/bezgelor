defmodule BezgelorWorld.Cinematic.RageLogicBossIntro do
  @moduledoc """
  "GC184 - Rage Logic - Boss Intro": Axiom in the control room, before the fight. Played to each player of the group when it has
  entered the room (world 1627, `BezgelorWorld.Scripts.RageLogicAxiom`).

  No capture holds it: it is a reconstruction from the client's data and a retail recording
  (https://www.youtube.com/watch?v=FuS35KQq2RQ&t=751s to 12:47).

  From the client data: the actors, Creature2 70515 (camera), 70516 (the science bot) and 70517 (Axiom); their sequence's 15.667 s;
  the camera's three shots, cut by "Cinematic_Misc_01" to "_03" at 7.833 s and 12.4 s (the cuts of the recording); the sound,
  VisualEffect 48371. Where it stands: WorldLocation2 49650, which nothing else names. It is the row after 49649, the arrival's own
  place; from there the camera is a metre over the floor of the pit Axiom stands in.
  """
  use BezgelorWorld.Cinematic

  alias BezgelorWorld.Cinematic.RageLogicScene

  @duration 15_667
  @scene %{
    origin: {-161.97589, -837.27057, -63.936806},
    duration: @duration,
    actors: [{70_515, []}, {70_516, []}, {70_517, []}],
    shots: [{7, 0}, {8, 7_833}, {9, 12_400}],
    sound: 48_371
  }

  @impl true
  def build(viewer), do: RageLogicScene.build(viewer, @scene)

  @doc "How long it runs (ms)."
  def duration_ms, do: @duration
end
