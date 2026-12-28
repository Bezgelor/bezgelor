defmodule BezgelorWorld.Cinematic.DarkspurKaraoke do
  @moduledoc """
  The song of "Darkspur Karaoke" (quest 7154, Malgrave): the camera goes round the stage of the Speakeasy while the
  player sings, a cloud of notes round them (`BezgelorWorld.Scripts.DarkspurKaraoke`). 15 s for a song of three lines,
  20 s for one of four.

  From the client data:

    * Spline2 10751 of world 1061: a circle of 6 m round the Darkspur Microphone, 4 m over the stage, each node turned
      to its middle and 20 degrees down. It starts behind the singer. Its own round takes 34.2 s;
    * VisualEffects 17553 and 17554, the notes (`Music_NatureTrail.m3`, at twice its size) for 15 s and for 20 s, one
      row after the other. No Spell4 uses either.

  From four recordings of the released game (docs/design/designed-values.md): how long it lasts; that the screen goes
  black and comes back at its start (1.5 s each), the camera changing in the dark, with the first line; that it ends with
  no fade; that the microphone and the people of the bar stay in view; and that nothing offers to skip it. The camera goes
  1.5 times as fast as the spline's own times: seven landmarks that cross the middle of the picture do so at the
  recording's times, to 0.1 s, in the client.
  """

  alias BezgelorWorld.Cinematic

  @camera 10_751
  @pace 1.5
  @fade_ms 1_500
  # CameraAddFlags: the cinematic has a camera of its own (without it the client keeps the player's).
  @add_camera 0x1
  # The kinds of transition, as the client showed them: a cut, and to black and back, the cameras changing in between.
  @cut 0
  @through_black 2

  @doc false
  def scene(viewer, ms, notes) do
    import Cinematic

    camera =
      spline_camera(@camera, 0, 0, @pace)
      |> camera_transition(0, @through_black, @fade_ms, 0, @fade_ms)

    # (no cancel mode: it cannot be skipped)
    new(duration: ms, flags: 0x7, hide_units: false)
    |> start_transition(transition(0, @add_camera, @cut, @fade_ms, 0, @fade_ms))
    |> add_camera(camera)
    |> add_keyframes([visual_effect(notes, viewer.guid, delay: @fade_ms)])
  end

  defmodule ThreeLines do
    @moduledoc "The scene of a song of three lines (`BezgelorWorld.Cinematic.DarkspurKaraoke`)."
    use BezgelorWorld.Cinematic

    def ms, do: 15_000

    @impl true
    def name, do: "DarkspurKaraoke, three lines"

    @impl true
    def build(viewer), do: BezgelorWorld.Cinematic.DarkspurKaraoke.scene(viewer, ms(), 17_553)
  end

  defmodule FourLines do
    @moduledoc "The scene of a song of four lines (`BezgelorWorld.Cinematic.DarkspurKaraoke`)."
    use BezgelorWorld.Cinematic

    def ms, do: 20_000

    @impl true
    def name, do: "DarkspurKaraoke, four lines"

    @impl true
    def build(viewer), do: BezgelorWorld.Cinematic.DarkspurKaraoke.scene(viewer, ms(), 17_554)
  end
end
