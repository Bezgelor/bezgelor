defmodule BezgelorWorld.Combat.SightTest do
  @moduledoc """
  `BezgelorWorld.Sight`: the view range and the units kept from a player, the line of
  sight over the terrain (on a written heightmap: flat, a ridge, a unit under the terrain,
  no terrain), and the reach of a targeted spell, the same either way between a player and
  a creature.
  """
  use ExUnit.Case, async: false

  alias BezgelorWorld.Sight

  @tmp Path.join(System.tmp_dir!(), "bezgelor_sight_test_#{System.unique_integer([:positive])}")
  # World 51's map is "Eastern" (World.assetPath); the test writes its own Eastern.bzt.
  @world 51

  # One area of the map (grid gx, gz) whose 16 x 16 cells all have heights `fun.(x, z)`
  # at world coordinates (the layout of BezgelorData.Terrain).
  defp write_map(map, gx, gz, fun) do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cells_at = grid_at + 256 * 4
    cell_bytes = 17 * 17 * 2

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == gz * 128 + gx, do: grid_at, else: 0)::little-32>>

    cell_index = for i <- 0..255, into: <<>>, do: <<cells_at + i * cell_bytes::little-32>>

    cells =
      for cz <- 0..15, cx <- 0..15, into: <<>> do
        for vz <- 0..16, vx <- 0..16, into: <<>> do
          x = (gx - 64) * 512 + cx * 32 + vx * 2
          z = (gz - 64) * 512 + cz * 32 + vz * 2
          <<round((fun.(x, z) + 2048) * 8)::little-16>>
        end
      end

    File.write!(Path.join(@tmp, map <> ".bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      cells
    ])
  end

  setup do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # Grid (64, 64): x and z 0..512. Ground at -100, and a 6 m ridge along x = 100..104.
  defp ridge(x, _z), do: if(x >= 100 and x <= 104, do: -94.0, else: -100.0)

  describe "in view" do
    test "within the view range and not kept from the player" do
      player = %{position: {0.0, 0.0, 0.0}, unseen: MapSet.new([7])}
      assert Sight.view_range() == BezgelorProtocol.CreatureView.view_range()
      assert Sight.in_view?(player, 1, {199.0, 0.0, 0.0})
      refute Sight.in_view?(player, 1, {201.0, 0.0, 0.0})
      refute Sight.in_view?(player, 7, {5.0, 0.0, 0.0})
      assert Sight.in_view?(Map.delete(player, :unseen), 7, {5.0, 0.0, 0.0})
    end
  end

  describe "line of sight over the terrain" do
    test "flat ground is clear; a ridge between the two is not" do
      write_map("Eastern", 64, 64, &ridge/2)

      assert Sight.clear?(@world, {10.0, -100.0, 50.0}, {90.0, -100.0, 50.0})
      refute Sight.clear?(@world, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
      # Either way.
      refute Sight.clear?(@world, {120.0, -100.0, 50.0}, {80.0, -100.0, 50.0})
      # Along the ridge's top, and from high above it.
      assert Sight.clear?(@world, {102.0, -94.0, 10.0}, {102.0, -94.0, 90.0})
      assert Sight.clear?(@world, {80.0, -80.0, 50.0}, {120.0, -80.0, 50.0})
    end

    test "a line of any length is answered within a small heap" do
      write_map("Eastern", 64, 64, &ridge/2)
      test = self()

      for far <- [1.0e6, 1.0e9, 3.4e38] do
        {_pid, ref} =
          :erlang.spawn_opt(
            fn -> send(test, {far, Sight.clear?(@world, {10.0, -100.0, 50.0}, {far, 0.0, 0.0})}) end,
            [:monitor, max_heap_size: %{size: 1_000_000, kill: true, error_logger: false}]
          )

        assert_receive {:DOWN, ^ref, :process, _, reason}, 20_000
        assert {far, reason} == {far, :normal}
        assert_received {^far, answer} when is_boolean(answer)
      end
    end

    test "a unit under the terrain (a cave), no terrain, no world: taken as clear" do
      write_map("Eastern", 64, 64, &ridge/2)
      assert Sight.clear?(@world, {80.0, -110.0, 50.0}, {120.0, -100.0, 50.0})
      assert Sight.clear?(nil, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
      # Grid (63, 64) has no heightmap.
      assert Sight.clear?(@world, {-120.0, -100.0, 50.0}, {-80.0, -100.0, 50.0})
      File.rm_rf!(@tmp)
      assert Sight.clear?(@world, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
    end
  end

  describe "a targeted spell's reach, either way" do
    setup do
      write_map("Eastern", 64, 64, &ridge/2)

      player = %{
        guid: 1,
        type: :player,
        position: {80.0, -100.0, 50.0},
        hit_radius: 1.0,
        unseen: MapSet.new()
      }

      creature = %{guid: 2, type: :creature, position: {90.0, -100.0, 50.0}, hit_radius: 2.0}
      {:ok, player: player, creature: creature, attack: %{id: 372, max_range: 5.0}}
    end

    test "within range plus both hit radii and the margin", %{
      player: p,
      creature: c,
      attack: attack
    } do
      # 10 m apart: 5 + 1 + 2 + 3 = 11.
      assert Sight.reaches(c, p, attack, @world) == :ok
      assert Sight.reaches(p, c, attack, @world) == :ok

      far = %{c | position: {92.0, -100.0, 50.0}}
      assert {:out_of_range, 12.0, 11.0} = Sight.reaches(far, p, attack, @world)
      assert {:out_of_range, 12.0, 11.0} = Sight.reaches(p, far, attack, @world)
    end

    test "not through the ridge", %{player: p, creature: c} do
      behind = %{c | position: {120.0, -100.0, 50.0}}
      bolt = %{id: 1, max_range: 50.0}
      assert Sight.reaches(behind, p, bolt, @world) == :no_line_of_sight
      assert Sight.reaches(p, behind, bolt, @world) == :no_line_of_sight
    end

    test "not by a creature the player's client is not shown", %{
      player: p,
      creature: c,
      attack: attack
    } do
      hidden = %{p | unseen: MapSet.new([c.guid])}
      assert Sight.reaches(c, hidden, attack, @world) == :out_of_view
      assert Sight.reaches(hidden, c, attack, @world) == :out_of_view
    end

    test "a unit seen from afar is in view as far as it is sent", %{player: p, creature: c} do
      far = %{c | position: {80.0, -100.0, 260.0}}
      rocket = %{id: 32_565, max_range: 300.0}
      assert Sight.reaches(p, far, rocket, @world) == :out_of_view
      assert Sight.reaches(p, Map.put(far, :spawn_def, %{far_view: true}), rocket, @world) == :ok

      assert Sight.reaches(p, Map.put(far, :spawn_def, %{far_view: 205.0}), rocket, @world) ==
               :out_of_view
    end

    test "a unit that is there for another player alone is not in view", %{
      player: p,
      creature: c,
      attack: attack
    } do
      assert Sight.reaches(p, Map.put(c, :spawn_def, %{only_for: p.guid}), attack, @world) == :ok
      theirs = Map.put(c, :spawn_def, %{only_for: p.guid + 100})
      assert Sight.reaches(p, theirs, attack, @world) == :out_of_view
      assert Sight.reaches(theirs, p, attack, @world) == :out_of_view
    end

    test "a spell with no range is held to the view range", %{player: p, creature: c} do
      assert Sight.reaches(c, p, %{id: 1, max_range: 0.0}, @world) == :ok
      far = %{c | position: {80.0, -100.0, 260.0}}
      assert Sight.reaches(far, p, %{id: 1, max_range: 0.0}, @world) == :out_of_view
    end
  end
end
