defmodule BezgelorWorld.Cinematic.TreacherousTerritory do
  @moduledoc """
  The cutscene "Treacherous Territory" (quest 6589, Ellevar) starts with: the Stormseeker High Priest appears 30 m from
  the poisoned spirit-walker, calls on Hydris and closes himself in a sphere of water, before the first attackers come.
  Played by `BezgelorWorld.Scripts.QuestHoldouts` to those who take part as the holdout starts.

  No capture holds it. It is a reconstruction from a recording of the retail quest (BezScemy, Chua Medic Gameplay Part 9,
  2016, https://www.youtube.com/watch?v=witCtMjHAUY&t=2288, 38:08 to 38:18) and the client's tables:

    * the camera is Spline2 11023 (world 22, 9.933 s), which goes from the spirit-walker towards the High Priest
      and ends 11 m from him;
    * his words are text 711623, on the screen from 2 s to the end;
    * he is the zone's own unit (Creature2 30220), not an actor: the client plays his coming, his staff and the sphere by
      itself as he is spawned (Creature2ActionSet 867 "Q6589 - Stormseeker High-Shaman": the cast at 2 s, "Water Shield"
      at 3 s), and the sphere stays round him afterwards.

  Read off the recording to about a quarter of a second: it goes through white at the start (half a second each way) and
  in its last second; the client does that for transition type 3, where 2 goes through black. The cinematic's own id is
  not known (0, as in a capture of another one that is a camera alone, `BezgelorWorld.Cinematic.NorthernWildsEmpoweredTower`),
  nor whether his words have a voice.
  """
  use BezgelorWorld.Cinematic

  @camera 11_023
  @duration 9_933
  @words 711_623

  @impl true
  def build(_viewer) do
    new(id: 0, duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 3, 500, 0, 500))
    |> end_transition(transition(@duration - 1000, 0x0, 0, 1000, 0, 1000))
    |> add_text(@words, 2000, @duration)
    |> add_camera(spline_camera(@camera, 0, 0, 1.0) |> camera_transition(0, 3, 500, 0, 500))
  end
end
