defmodule BezgelorWorld.Quest.DiluvianDepthsTest do
  @moduledoc """
  GitHub #4819: beyond the entrance and the north-west, the Diluvian Depths (Ellevar) had no creatures. The Jabbithole
  archive's users saw Ikthians, Spineclaws and probes in every hall, and Roboticist Anglefin of path mission 1732 with his
  machine on a path of the client's, 150 m from where he stood.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.DesignedSpawns
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @world 22
  @dominion 166

  @implementer 30_538
  @slicer 30_553
  @spineclaw 32_096
  @sentinel 34_952
  @probe 31_474
  @roboticist 31_173
  @protector 31_172

  # A place in each hall the captures leave empty, and who stands within 40 m of it.
  @halls [
    {"north", {-752.0, -640.8, -3434.0}, [@implementer, @slicer, @spineclaw, @sentinel]},
    {"far north", {-751.0, -640.8, -3394.0}, [@implementer, @spineclaw, @sentinel]},
    {"middle", {-711.0, -640.6, -3490.0}, [@implementer, @slicer, @sentinel]},
    {"north-east", {-668.0, -640.8, -3400.0}, [@implementer, @slicer, @sentinel]},
    {"east", {-662.0, -640.6, -3493.0}, [@implementer, @sentinel]},
    {"south-east", {-556.0, -640.1, -3507.0}, [@implementer, @slicer, @spineclaw, @sentinel]},
    {"lower, east", {-500.0, -660.0, -3605.0}, [@implementer, @spineclaw]}
  ]

  # Where the player of the report stood, in the lower hall before the Cortex's lab.
  @reported {-611.7, -653.6, -3634.1}

  setup_all do
    %{designed: Enum.filter(DesignedSpawns.for_world(@world), &in_cave?/1)}
  end

  defp in_cave?(%{position: [x, _, z]}), do: x > -955 and x < -470 and z > -3680 and z < -3370

  test "a player meets creatures in every hall" do
    zone = cave()

    for {hall, place, kinds} <- @halls do
      seen =
        zone |> Instance.creatures_in_view(place, 40.0) |> MapSet.new(& &1.entity.creature_id)

      assert MapSet.subset?(MapSet.new(kinds), seen), "#{hall}: #{inspect(seen)}"
    end

    probes =
      for c <- Instance.creatures_in_view(zone, @reported, 70.0),
          c.entity.creature_id == @probe,
          do: c

    assert length(probes) == 3
  end

  test "its enemies attack on sight", %{designed: designed} do
    halls = Enum.filter(designed, &(&1.quest_id == 6638))
    assert length(halls) == 27

    for spawn_def <- halls do
      {1, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
      [c] = Map.values(cs.creatures)
      {x, y, z} = c.entity.position

      player = %{
        alive?: true,
        position: {x + 3.0, y, z},
        hit_radius: 0.5,
        level: 14,
        faction: @dominion
      }

      refute CreatureCombat.holds_fire?(c)
      assert CreatureCombat.aggro_target(c, %{1 => player}, c.entity.position) == 1
    end
  end

  test "Roboticist Anglefin walks the mission's circle with his machine behind him" do
    zone = cave()

    # Path mission 1732, its second location.
    {:ok, circle} = Store.get_world_location(24_279)
    middle = {circle.position0, circle.position1, circle.position2}

    assert [roboticist] = creatures_of(zone, @roboticist, middle, circle.radius + 5.0)
    assert [protector] = creatures_of(zone, @protector, middle, circle.radius + 5.0)

    for unit <- [roboticist, protector] do
      assert %{spline_id: 9134, mode: 8} = unit.ai.patrol_spline
    end

    behind = roboticist.ai.patrol_spline_elapsed - protector.ai.patrol_spline_elapsed
    assert behind > 1_000 and behind < 4_000
  end

  test "three probes go along the cave's own paths", %{designed: designed} do
    paths = for %{creature_id: @probe, patrol_path_id: id} when id != nil <- designed, do: id
    assert Enum.sort(paths) == [9639, 14_191, 14_192]
  end

  defp cave do
    start_zone(
      world_id: @world,
      instance_id: 855_000 + System.unique_integer([:positive]),
      load_timeout: 60_000
    )
  end
end
