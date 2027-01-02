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

  defp write_map(map, gx, gz, fun), do: BezgelorWorld.FloorsFixture.write_map(@tmp, map, gx, gz, fun)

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

  describe "a step too steep to dash over" do
    test "a rise of more than a metre for each metre along the line; not a slope of 45 degrees, not a drop" do
      # The ridge, then 20 m of a slope from x = 200 (45 degrees) and from x = 300 (steeper).
      slope = fn x, from -> min(max(x - from, 0.0), 20.0) end
      write_map("Eastern", 64, 64, fn x, z -> ridge(x, z) + slope.(x, 200.0) + 1.25 * slope.(x, 300.0) end)
      assert Sight.steep?(@world, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
      assert Sight.steep?(@world, {120.0, -100.0, 50.0}, {80.0, -100.0, 50.0})
      # On the flat, and off the ridge.
      refute Sight.steep?(@world, {10.0, -100.0, 50.0}, {90.0, -100.0, 50.0})
      refute Sight.steep?(@world, {102.0, -94.0, 50.0}, {120.0, -100.0, 50.0})

      refute Sight.steep?(@world, {190.3, -100.0, 50.0}, {230.0, -80.0, 50.0})
      assert Sight.steep?(@world, {290.3, -80.0, 50.0}, {330.0, -55.0, 50.0})
    end

    test "no terrain, no world: nothing is steep" do
      refute Sight.steep?(nil, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
      refute Sight.steep?(@world, {80.0, -100.0, 50.0}, {120.0, -100.0, 50.0})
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
