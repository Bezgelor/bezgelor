defmodule BezgelorWorld.Zone.CapturedPatrolSplineTest do
  @moduledoc """
  A captured patrol (a spawn matched to a NexusForever entity_spline, which the data load enriches
  with the spline's nodes as waypoints) follows the client's own Spline2 spline, with its captured
  mode and speed, not the nodes as a cyclic list of straight legs.

  The Highland Hunter (Creature2 61534) at the lake in Larallen Highlands (Ellevar, world 22)
  patrols Spline2 13812 in mode 8, out and back along the lake's west and north shores. As a
  cyclic waypoint list it walked straight back from the last node to the first, across the lake,
  10 m above the lake bed at its middle (player report 2315: "walks in the air above the water").
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Spline
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  @world 22
  @hunter 61_534
  # The captured spawn of the hunter on Spline2 13812.
  @spawn_position {-3312.795, -777.4369, -3882.53}
  # The report's x/z, in the lake under the old straight leg back.
  @lake {-3294.2, -3850.6}

  defp enriched(spawn) do
    # As the data load enriches it (Store.do_enrich_creature_spawns_with_splines), built here so the
    # test does not depend on whether the Store was started from the enriched cache.
    [x, y, z] = spawn.position
    assert {:ok, config} = Store.find_entity_spline(@world, spawn.creature_id, {x, y, z})
    assert {:ok, patrol} = Store.get_spline_as_patrol(config.spline_id)

    Map.merge(spawn, %{
      spline_config: config,
      patrol_waypoints: patrol.waypoints,
      patrol_mode: :cyclic,
      patrol_speed: if(config.speed < 0, do: 3.0, else: config.speed)
    })
  end

  defp hunter_spawn do
    assert {:ok, %{creature_spawns: spawns}} = Store.get_creature_spawns(@world)
    {sx, _, sz} = @spawn_position

    assert [spawn] =
             Enum.filter(spawns, fn %{creature_id: id, position: [x, _, z]} ->
               id == @hunter and abs(x - sx) < 0.01 and abs(z - sz) < 0.01
             end)

    spawn
  end

  test "the lake's Highland Hunter follows its Spline2 spline in its captured mode" do
    spawn = enriched(hunter_spawn())
    assert {1, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn])
    assert [%{ai: ai}] = Creatures.list(creatures)

    assert %Spline{spline_id: 13_812, mode: 8} = spline = ai.patrol_spline

    # Out and back along the shore: never over the middle of the lake.
    {lx, lz} = @lake

    for step <- 0..200 do
      {x, _y, z} = Spline.position_at(spline, spline.cycle_ms * step / 100)
      assert :math.sqrt((x - lx) ** 2 + (z - lz) ** 2) > 15.0
    end
  end

  test "a captured patrol whose spline cannot be built keeps its waypoints" do
    spawn =
      hunter_spawn()
      |> enriched()
      |> Map.update!(:spline_config, &%{&1 | spline_id: 0})

    assert {1, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn])
    assert [%{ai: ai}] = Creatures.list(creatures)

    assert ai.patrol_spline == nil
    assert length(ai.patrol_waypoints) > 1
  end
end
