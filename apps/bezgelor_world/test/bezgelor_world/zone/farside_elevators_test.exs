defmodule BezgelorWorld.Zone.FarsideElevatorsTest do
  @moduledoc """
  GitHub #4892 and #4893: "Tell Us Everything" (6163 Exile, 6495 Dominion) climbs from the ground of Farside's Crescent
  Heights to the Datacube Uplinks and on to Commander Durek, and no elevator stood there. Four Eldan Elevators
  (Creature2 26388) run on the client's own splines, back and forth without being called (`designed_lifts.json`, `runs`).
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.{Entity, Spline}
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Lifts, Platforms}

  @world 1421
  @elevator 26_388
  # {spline, the height of the floor above, the height of the floor below}: the client's own map.
  @paths [
    {8183, -661.2, -685.1},
    {8184, -661.2, -685.1},
    {7906, -582.4, -661.25},
    {7909, -582.4, -661.25}
  ]
  @durek {3062.5, -582.4, -6260.2}

  defp elevators do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
    Enum.filter(defs, &(&1.creature_id == @elevator))
  end

  defp loaded(now) do
    {_, creatures} = Creatures.load_spawns(Creatures.new(@world), spawns: elevators())
    Platforms.index(creatures, now)
  end

  defp on_spline({_creatures, platforms}, id),
    do: Enum.find(platforms, fn {_guid, platform} -> platform.spline.spline_id == id end)

  # There and back, every quarter of a second.
  defp round_trip(platform), do: 0..(2 * ceil(platform.spline.cycle_ms))//250

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  test "four elevators stand on the client's four paths, each at the start of its own" do
    assert elevators() |> Enum.map(& &1.platform_spline.spline_id) |> Enum.sort() == [
             7906,
             7909,
             8183,
             8184
           ]

    assert {:ok, %{creation_type: 11}} = BezgelorData.get_creature(@elevator)

    for d <- elevators() do
      assert d.entity_type == 11 and d.plain and d.keep_height

      assert {:ok, %{world_id: @world, nodes: [_, first | _]}} =
               Store.get_spline(d.platform_spline.spline_id)

      [x, y, z] = d.position
      assert dist({x, y, z}, {first.position0, first.position1, first.position2}) < 0.01
      assert_in_delta hd(d.rotation), 2 * :math.atan2(first.facing1, first.facing3), 0.001
    end
  end

  test "none of them waits to be called, so nothing else moves them" do
    {creatures, platforms} = loaded(0)
    assert map_size(platforms) == 4
    assert Lifts.index(creatures) == %{}
  end

  test "each goes from floor to floor and back, again and again" do
    world = loaded(0)

    for {id, above, below} <- @paths do
      {_guid, platform} = on_spline(world, id)
      refute Spline.terminates?(platform.spline)

      for start <- [0, 2 * 300 * ceil(platform.spline.cycle_ms)] do
        heights =
          for ms <- round_trip(platform),
              do: platform |> Platforms.position(start + ms) |> elem(1)

        assert_in_delta Enum.max(heights), above, 1.5, "#{id} above"
        assert_in_delta Enum.min(heights), below, 1.5, "#{id} below"
      end
    end
  end

  test "a player who steps on at the uplinks' level is carried up to Commander Durek's" do
    {creatures, platforms} = world = loaded(0)
    {guid, platform} = on_spline(world, 7906)
    boards = Enum.min_by(round_trip(platform), &elem(Platforms.position(platform, &1), 1))
    foot = Platforms.position(platform, boards)

    state = %{
      zone_creatures: creatures,
      platforms: platforms,
      players: MapSet.new([1]),
      player_info: %{1 => %{connection: self()}},
      entities: %{1 => %Entity{guid: 1, type: :player, position: foot}},
      spatial_grid: BezgelorCore.SpatialGrid.new(50.0)
    }

    {places, _state} =
      platform
      |> round_trip()
      |> Enum.map_reduce(Platforms.platform_changed(state, 1, guid, boards), fn ms, state ->
        state = Platforms.tick(state, boards + ms)
        {state.entities[1].position, state}
      end)

    top = Enum.min_by(places, &dist(&1, @durek))
    assert elem(top, 1) - elem(foot, 1) > 75.0
    assert_in_delta elem(top, 1), elem(@durek, 1), 1.5
    assert dist(top, @durek) < 30.0
  end
end
