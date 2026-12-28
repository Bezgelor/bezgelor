defmodule BezgelorWorld.Cinematic.DepartmentWeapon do
  @moduledoc """
  The start of "The Weapon" (Exile 8105, Dominion 7691) behind the sick bays of the crashed ships of Western Grimvault:
  the force field of the paddock goes out and the beast in it wakes (`BezgelorWorld.Scripts.ShipDepartments`). One
  scene for each department. Retail: https://www.youtube.com/watch?v=iut8KFnDgkQ&t=543s (Department 5150) and
  https://www.youtube.com/watch?v=Bfzosh-Ny0w&t=573s (Department YYZ).

    * the camera is Spline2 20029 (5150) and 20028 (YYZ), 9.9 s in front of the paddock;
    * the beast is the unit made for the scene (Creature2 59233, 59232 "Cinematic Spawn"), where the capture has the
      boss itself (40386, 38871), and the field is the captured one (46982, 42455);
    * the field goes out 2 s in, as both recordings show it, to half a second.

  Open: the beast's own movements (it crouches, roars and rises); nothing found names them.
  """

  @duration 9_900
  @field_out 2_000

  @doc "How long the scene is (ms)."
  def duration_ms, do: @duration

  @doc false
  def scene(camera, {beast, beast_at}, {field, field_at}) do
    import BezgelorWorld.Cinematic

    field = actor(field, 0x6, 0.0, field_at)

    new(duration: @duration, flags: 0x7, cancel: 2)
    |> start_transition(transition(0, 0x1, 2, 750, 0, 750))
    |> end_transition(transition(@duration - 1_000, 0x0, 0, 1000, 0, 1000))
    |> add_actor(actor(beast, 0x6, :math.pi(), beast_at))
    |> add_actor(field)
    |> actor_visibility(field, @field_out, true)
    |> add_spline_shots([{camera, 0}])
  end

  defmodule BigBaby do
    @moduledoc "Big Baby in Department 5150 (`BezgelorWorld.Cinematic.DepartmentWeapon`)."
    use BezgelorWorld.Cinematic

    @impl true
    def name, do: "DepartmentWeapon, Big Baby"

    @impl true
    def build(_viewer),
      do:
        BezgelorWorld.Cinematic.DepartmentWeapon.scene(
          20_029,
          {59_233, {978.1, -1345.7, -3787.4}},
          {46_982, {978.0, -1345.7, -3814.9}}
        )
  end

  defmodule XPeriment do
    @moduledoc "The X-Periment in Department YYZ (`BezgelorWorld.Cinematic.DepartmentWeapon`)."
    use BezgelorWorld.Cinematic

    @impl true
    def name, do: "DepartmentWeapon, the X-Periment"

    @impl true
    def build(_viewer),
      do:
        BezgelorWorld.Cinematic.DepartmentWeapon.scene(
          20_028,
          {59_232, {978.1, -1345.7, -4000.7}},
          {42_455, {978.0, -1345.7, -4027.0}}
        )
  end
end
