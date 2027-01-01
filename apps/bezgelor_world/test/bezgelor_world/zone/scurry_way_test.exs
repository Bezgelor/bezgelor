defmodule BezgelorWorld.Zone.ScurryWayTest do
  @moduledoc """
  Where a crab that dug itself out of a mining node runs (`Zone.Creatures.scurry_target/4`), on a
  written heightmap: straight away from the player over open ground, over a low hump, around a wall of rock rather
  than through it, and nowhere where the terrain does not describe its ground (a cave) or there is
  no terrain file.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures}

  @tmp Path.join(System.tmp_dir!(), "bezgelor_scurry_way_#{System.unique_integer([:positive])}")
  # World 51's map is "Eastern" (World.assetPath); the test writes its own Eastern.bzt.
  @world 51
  @z 100.0
  @wall 300
  @iron_node 18_563

  # Flat ground at -100, a low hump of 0.9 m round x = 108, and from x = 300 on a wall of rock rising 5 m a metre to 20 m.
  defp ground(x),
    do: -100.0 + max(0.9 - abs(x - 108) * 0.15, 0.0) + min(max(x - @wall, 0) * 5.0, 20.0)

  # One area of the map (grid 64, 64: x and z 0..512) in the layout of BezgelorData.Terrain
  # (as Combat.ChaseTerrainTest writes it).
  defp write_map do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4

    grid_index =
      for i <- 0..(128 * 128 - 1), into: <<>>, do: <<if(i == 64 * 128 + 64, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * 578::little-32>>

    cells =
      for _cz <- 0..15, cx <- 0..15, into: <<>> do
        for _vz <- 0..16, vx <- 0..16, into: <<>>,
          do: <<round((ground(cx * 32 + vx * 2) + 2048) * 8)::little-16>>
      end

    File.write!(Path.join(@tmp, "Eastern.bzt"), ["BZTR", <<1::little-32>>, grid_index, cell_index, cells])
  end

  setup do
    write_map()
    dir = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if dir, do: Application.put_env(:bezgelor_data, :terrain_dir, dir), else: Application.delete_env(:bezgelor_data, :terrain_dir)
      File.rm_rf!(@tmp)
    end)
  end

  defp flat_distance({x0, _, z0}, {x1, _, z1}), do: :math.sqrt((x1 - x0) * (x1 - x0) + (z1 - z0) * (z1 - z0))

  test "over open ground it runs 15 m straight away from the player, on the ground" do
    assert {:ok, {x, y, z}} = Creatures.scurry_target(@world, {200.0, -100.0, @z}, {190.0, -100.0, @z}, 0.0)
    assert_in_delta x, 215.0, 0.01
    assert_in_delta z, @z, 0.01
    assert_in_delta y, -100.0, 0.2
  end

  test "it does not run through a wall of rock: it turns aside, and stays this side of it" do
    # Straight away from the player is into the wall 5 m ahead.
    from = {295.0, -100.0, @z}
    assert {:ok, {x, y, _z} = to} = Creatures.scurry_target(@world, from, {285.0, -100.0, @z}, 0.0)
    assert x < @wall
    assert_in_delta y, -100.0, 0.2
    assert flat_distance(from, to) >= 5.99
    # Still away from the player rather than back towards it.
    assert flat_distance({285.0, -100.0, @z}, to) > 10.0
  end

  test "it runs over a low hump on its way, not through it" do
    {:ok, zone} = Store.get_creature_spawns(22)
    spawn_def = Enum.find(zone.object_spawns, &(&1.creature_id == @iron_node))
    {_count, cs} = Creatures.load_spawns(Creatures.new(@world), spawns: [spawn_def])
    {guid, node} = Enum.find(cs.creatures, fn {_, c} -> c.entity.creature_id == @iron_node end)

    node =
      Map.put(%{node | entity: %{node.entity | position: {100.0, -100.0, @z}}}, :scurried, true)

    cs = %{cs | creatures: Map.put(cs.creatures, guid, node)}

    now = System.monotonic_time(:millisecond)
    cs = Creatures.scurry_run(cs, guid, now, {90.0, -100.0, @z})
    %{move: move} = node = Map.fetch!(cs.creatures, guid)

    way =
      for ms <- 0..(move.arrives_at - now)//50,
          do: CreatureCombat.current_position(node, now + ms)

    assert Enum.any?(way, fn {x, _, _} -> abs(x - 108) < 1 end)

    for {x, y, _z} <- way,
        do: assert(y >= ground(x) - 0.3, "#{ground(x) - y} m in the ground at #{x}")
  end

  test "it stays where the terrain does not describe its ground (a cave) or there is none" do
    # 20 m under the ground.
    assert Creatures.scurry_target(@world, {200.0, -120.0, @z}, {190.0, -120.0, @z}, 0.0) == :stay
    # A world without a map, no world.
    assert Creatures.scurry_target(nil, {200.0, -100.0, @z}, nil, 0.0) == :stay

    Application.put_env(:bezgelor_data, :terrain_dir, Path.join(@tmp, "none"))
    assert Creatures.scurry_target(@world, {200.0, -100.0, @z}, nil, 0.0) == :stay
  end
end
