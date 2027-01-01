defmodule BezgelorWorld.Combat.ChaseTerrainTest do
  @moduledoc """
  A chase over rising ground (`BezgelorWorld.Zone.ChaseTerrain`), on a written heightmap: a creature
  goes over a hill, not through it, and the straight line stays where the terrain does not describe
  the ground the units stand on (a cave, a bridge) or where the map has no terrain file.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.{AI, Entity}
  alias BezgelorData.Terrain
  alias BezgelorWorld.Zone.{ChaseTerrain, CreatureCombat, Creatures}

  @tmp Path.join(System.tmp_dir!(), "bezgelor_chase_terrain_#{System.unique_integer([:positive])}")
  # World 51's map is "Eastern" (World.assetPath); the test writes its own Eastern.bzt.
  @world 51
  # World 22's is "Western", which has no file in the test's directory.
  @no_file 22
  @player 10
  @z 100.0

  # Ground at -100, a 6 m hill peaking at x = 120 and a 6 m ravine bottoming at x = 220.
  defp ground(x) do
    -100.0 + max(0.0, 6.0 - abs(x - 120) * 0.6) - max(0.0, 6.0 - abs(x - 220) * 0.6)
  end

  # One area of the map (grid 64, 64: x and z 0..512) in the layout of BezgelorData.Terrain.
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
      restore(:bezgelor_data, :terrain_dir, dir)
      File.rm_rf!(@tmp)
    end)
  end

  defp restore(app, key, nil), do: Application.delete_env(app, key)
  defp restore(app, key, value), do: Application.put_env(app, key, value)

  defp creature(position) do
    %{
      entity: %Entity{guid: 1, type: :creature, creature_id: 11_441, level: 3, health: 100, max_health: 100, position: position},
      ai: AI.new(position, wander_enabled: false),
      spawn_def: %{faction1: 171, faction2: 171, entity_type: 0},
      spawn_position: position,
      script_flags: %{},
      leash_range: 500.0
    }
  end

  defp player(position, world),
    do: %{
      position: position,
      hit_radius: 1.0,
      faction: 166,
      alive?: true,
      level: 3,
      connection: nil,
      unseen: MapSet.new(),
      world_id: world
    }

  # Chase a still player for 5 s; every 50 ms where the creature is, and the legs it took.
  defp chase(from, to, world \\ @world) do
    c = creature(from)
    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat(from)

    {seen, _} =
      Enum.map_reduce(0..100, c, fn n, c ->
        now = 1_000_000 + n * 50

        c =
          if rem(n, 5) == 0,
            do: c |> CreatureCombat.tick(%{@player => player(to, world)}, now) |> elem(0),
            else: c

        {{CreatureCombat.current_position(c, now), Map.get(c, :move)}, c}
      end)

    {Enum.map(seen, &elem(&1, 0)), seen |> Enum.map(&elem(&1, 1)) |> Enum.reject(&is_nil/1) |> Enum.uniq()}
  end

  # The deepest the creature went under the ground.
  defp depth(positions), do: positions |> Enum.map(fn {x, y, _} -> ground(x) - y end) |> Enum.max()

  test "a creature chasing over a hill goes over it, not through it" do
    {positions, legs} = chase({100.0, -100.0, @z}, {140.0, -100.0, @z})

    assert depth(positions) < 0.7, "it went #{depth(positions)} m under the ground"
    {x, _, _} = List.last(positions)
    assert x > 130.0, "it did not arrive: x #{x}"
    # A still player: the lifted leg is kept, not planned again every tick.
    assert length(legs) == 1
  end

  test "a destination inside the hill is put on the ground" do
    {positions, _} = chase({100.0, -100.0, @z}, {126.0, ground(126.0), @z})

    assert depth(positions) < 0.7, "it went #{depth(positions)} m under the ground"
  end

  test "a creature that gives up walks home over the hill, not through it, to the very place it left" do
    home = {100.0, -100.3, @z}
    c = home |> creature() |> Map.put(:world_id, @world)
    c = %{c | ai: AI.enter_combat(c.ai, @player)} |> CreatureCombat.entered_combat(home)
    c = %{c | entity: %{c.entity | position: {140.0, -100.0, @z}}}

    # Nobody is left to fight.
    {positions, c} =
      Enum.map_reduce(0..400, c, fn n, c ->
        now = 1_000_000 + n * 50
        c = if rem(n, 5) == 0, do: c |> CreatureCombat.tick(%{}, now) |> elem(0), else: c
        {CreatureCombat.current_position(c, now), c}
      end)

    assert Enum.any?(positions, fn {x, _, _} -> abs(x - 120) < 2 end)
    assert depth(positions) < 0.7, "it went #{depth(positions)} m under the ground"
    assert c.ai.state == :idle
    assert c.entity.position == home
  end

  test "a push into the hill ends on it; off the ground, over the ravine and without terrain it is as sent" do
    into = {115.0, -100.0, @z}

    push = fn world, from, to ->
      {{:ok, guid}, cs} =
        Creatures.spawn_dynamic(Creatures.new(world), %{
          creature_id: 11_441,
          position: Tuple.to_list(from)
        })

      cs = Creatures.pushed(cs, guid, to, 1_000_000)
      cs.creatures[guid].entity.position
    end

    assert {115.0, y, @z} = push.(@world, {100.0, -100.0, @z}, into)
    assert_in_delta y, ground(115.0), 0.3

    over_ravine = {220.0, -100.0, @z}
    assert push.(@world, {205.0, -100.0, @z}, over_ravine) == over_ravine
    assert push.(@world, {100.0, -120.0, @z}, {115.0, -120.0, @z}) == {115.0, -120.0, @z}
    assert push.(@no_file, {100.0, -100.0, @z}, into) == into
  end

  test "on a map with no terrain file the leg is the straight line" do
    assert is_binary(Terrain.map_name(@no_file))
    {positions, [leg | _]} = chase({100.0, -100.0, @z}, {140.0, -100.0, @z}, @no_file)

    assert Enum.all?(positions, fn {_, y, _} -> y == -100.0 end)
    refute Map.has_key?(leg, :points)
  end

  test "units under the terrain (a cave) keep the straight line" do
    {positions, [leg | _]} = chase({100.0, -120.0, @z}, {140.0, -120.0, @z})

    assert Enum.all?(positions, fn {_, y, _} -> y == -120.0 end)
    refute Map.has_key?(leg, :points)
  end

  test "a line over a ravine (a bridge) is not lowered into it" do
    {positions, [leg | _]} = chase({200.0, -100.0, @z}, {240.0, -100.0, @z})

    assert Enum.all?(positions, fn {_, y, _} -> y == -100.0 end)
    refute Map.has_key?(leg, :points)
  end

  test "a long leg takes no more than the cap of points" do
    path = ChaseTerrain.path(@world, {10.0, -100.0, @z}, {400.0, -100.0, @z}, {400.0, -100.0, @z})

    assert length(path) <= ChaseTerrain.max_points()
  end
end
