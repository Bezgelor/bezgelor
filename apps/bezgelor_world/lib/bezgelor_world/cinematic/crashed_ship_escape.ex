defmodule BezgelorWorld.Cinematic.CrashedShipEscape do
  @moduledoc """
  The end of "Blaze of Glory" (Exile 8099, Dominion 7685) in Western Grimvault: the crashed ship blows up, and the cryo
  pod with the player in it comes down beside the wreck (`BezgelorWorld.Scripts.CrashedShipEscape`). One scene for each
  ship. Retail: https://www.youtube.com/watch?v=iut8KFnDgkQ&t=776s (Widowmaker) and
  https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=676s (Fist of Azrion).

  No capture holds the scene; it is put together from the client data, the captured units and those recordings:

    * the camera is Spline2 19811 (Widowmaker) and 12652 (Fist of Azrion): ten seconds round the wreck and down to the
      ground, where it stays. The client's map, seen from the path's end, lies on the recording's picture line by line;
    * the explosions stand where the captures have the three "Transport Ship FX Emitters" (42090, 42222, 42545). The
      flashes of both recordings lie on these units;
    * the pod is the one made for the scene (50725, 42145), at the client's point 44887 and at the captured "Cryopod
      Landing FX Emitter" (42224);
    * the times are the Dominion recording's, to a quarter of a second. The Exile one stalls, and agrees from the pod on.

  Designed: which effect each flash is. No Spell4 or table names them, so they are the client's own large ship
  explosions, chosen by colour and size (the yellow and the blue `Explosion_Ground_5m`), and its dirt explosion.
  """

  # Emitters 1 to 3, as captured.
  @emitters %{
    1 => {42_090, {777.863, -1021.987, -4044.247}},
    2 => {42_222, {753.444, -985.771, -4089.334}},
    3 => {42_545, {795.450, -1006.137, -4065.867}}
  }

  @small 18_109
  @yellow 20_245
  # These two wait before they show (VisualEffect startDelay), so they are sent that much earlier.
  @blue {20_248, 2_000}
  @large_blue {20_247, 750}
  @dirt 22_713
  @impact 20_240

  @flashes [
    {1_000, 2, @small},
    {3_100, 2, @small},
    {4_000, 2, @yellow},
    {5_100, 2, @small},
    {6_900, 2, @yellow},
    {7_200, 1, @blue},
    {8_200, 3, @large_blue}
  ]

  @pod_lands 11_200
  @fades 14_000
  @duration 15_000

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @doc "When the pod comes down (ms)."
  def pod_lands_ms, do: @pod_lands

  @doc "The explosions: `{ms, emitter, VisualEffect}`, the effect's own wait taken off."
  def flashes do
    for {at, emitter, effect} <- @flashes do
      case effect do
        {id, wait} -> {at - wait, emitter, id}
        id -> {at, emitter, id}
      end
    end
  end

  @doc false
  def scene(camera, pod_creature, pod_at) do
    import BezgelorWorld.Cinematic

    emitters =
      Map.new(@emitters, fn {n, {creature, at}} -> {n, actor(creature, 0x6, :math.pi(), at)} end)

    pod = actor(pod_creature, 0x6, 0.0, pod_at)

    scene =
      new(duration: @duration, flags: 0x7, cancel: 2)
      |> start_transition(transition(0, 0x1, 2, 0, 750, 500))
      |> end_transition(transition(@fades, 0x0, 0, 1000, 0, 1000))

    scene =
      Enum.reduce(Enum.sort(emitters), scene, fn {_n, emitter}, c -> add_actor(c, emitter) end)

    scene
    |> add_actor(pod)
    |> actor_visibility(pod, 0, true)
    |> actor_visibility(pod, @pod_lands, false)
    |> add_spline_shots([{camera, 0}])
    |> add_keyframes(
      for {at, emitter, effect} <- flashes() do
        visual_effect(effect, emitters[emitter].unit_id, delay: at)
      end
    )
    |> add_keyframes([
      visual_effect(@dirt, pod.unit_id, delay: @pod_lands),
      visual_effect(@impact, pod.unit_id, delay: @pod_lands)
    ])
  end

  defmodule Widowmaker do
    @moduledoc "The end of the Widowmaker (`BezgelorWorld.Cinematic.CrashedShipEscape`)."
    use BezgelorWorld.Cinematic

    @impl true
    def name, do: "CrashedShipEscape, Widowmaker"

    # The pod at WorldLocation2 44887.
    @impl true
    def build(_viewer),
      do:
        BezgelorWorld.Cinematic.CrashedShipEscape.scene(
          19_811,
          50_725,
          {906.0, -1021.6, -4145.2}
        )
  end

  defmodule FistOfAzrion do
    @moduledoc "The end of the Fist of Azrion (`BezgelorWorld.Cinematic.CrashedShipEscape`)."
    use BezgelorWorld.Cinematic

    @impl true
    def name, do: "CrashedShipEscape, Fist of Azrion"

    # The pod at the captured landing emitter 42224.
    @impl true
    def build(_viewer),
      do:
        BezgelorWorld.Cinematic.CrashedShipEscape.scene(
          12_652,
          42_145,
          {590.645, -1036.772, -3988.263}
        )
  end
end
