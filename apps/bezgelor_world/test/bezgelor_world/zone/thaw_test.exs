defmodule BezgelorWorld.Zone.ThawTest do
  # (The ground is found by the map's name in the World table, so only the last test runs without the client's tables.)
  use ExUnit.Case, async: false

  alias BezgelorWorld.Zone.Thaw

  @tmp Path.join(System.tmp_dir!(), "bezgelor_thaw_test_#{System.unique_integer([:positive])}")

  # A 2x2-cell map on World 51's "Eastern": grid (72, 59) is x 4096..4608, z -2560..-2048.
  # Cells (0, 0), (1, 0), (0, 1), (1, 1) are x 4096..4160, z -2560..-2496, with heights
  # `fun.(cx, cz, vx, vz)`; every other cell is absent.
  defp write_map(fun) do
    File.mkdir_p!(@tmp)
    grid_at = 8 + 128 * 128 * 4
    cell_at = grid_at + 256 * 4
    cells = [{0, 0}, {1, 0}, {0, 1}, {1, 1}]
    slots = Map.new(Enum.with_index(cells), fn {c, i} -> {c, i} end)

    grid_index =
      for i <- 0..(128 * 128 - 1),
          into: <<>>,
          do: <<if(i == 59 * 128 + 72, do: grid_at, else: 0)::little-32>>

    cell_index =
      for i <- 0..255, into: <<>> do
        case Map.get(slots, {rem(i, 16), div(i, 16)}) do
          nil -> <<0::little-32>>
          slot -> <<cell_at + slot * 17 * 17 * 2::little-32>>
        end
      end

    heights =
      for {cx, cz} <- cells, vz <- 0..16, vx <- 0..16, into: <<>> do
        <<round((fun.(cx, cz, vx, vz) + 2048) * 8)::little-16>>
      end

    File.write!(Path.join(@tmp, "Eastern.bzt"), [
      "BZTR",
      <<1::little-32>>,
      grid_index,
      cell_index,
      heights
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

  test "away from the player on flat ground: 16 m, a point every 2 m at the ground's height" do
    write_map(fn _, _, _, _ -> -800.0 end)

    from = {4124.0, -799.0, -2550.0}
    player = {4132.0, -799.0, -2550.0}
    way = Thaw.way(51, from, player)

    assert length(way) == 8
    # West of the animal, away from the player.
    for {x, y, z} <- way do
      assert x < 4124.0
      assert_in_delta z, -2550.0, 0.001
      assert_in_delta y, -799.0, 0.001
    end

    assert_in_delta elem(hd(way), 0), 4122.0, 0.001
    assert_in_delta elem(List.last(way), 0), 4108.0, 0.001
    assert Thaw.duration_ms(way) == 2000
  end

  test "a cliff ahead turns the run" do
    # Flat at -800 east of the animal, a slope rising 2 m a meter west of it.
    write_map(fn cx, _cz, vx, _vz ->
      x = 4096 + cx * 32 + vx * 2
      if x >= 4124, do: -800.0, else: -800.0 + (4124 - x) * 2.0
    end)

    from = {4124.0, -799.0, -2550.0}
    player = {4132.0, -799.0, -2550.0}
    way = Thaw.way(51, from, player)

    assert length(way) >= 2
    # It was turned away from the west (the wall) and still runs at least 4 m.
    [{x1, _, _} | _] = way
    refute_in_delta x1, 4122.0, 0.5
    assert length(way) >= 2
  end

  test "a player who stands in it doesn't keep it from running" do
    write_map(fn _, _, _, _ -> -800.0 end)
    from = {4124.0, -799.0, -2540.0}
    assert length(Thaw.way(51, from, from)) >= 2
  end

  test "an animal on a rock, more than 1 m off the terrain, doesn't run off it through the air" do
    write_map(fn _, _, _, _ -> -800.0 end)
    player = {4132.0, -799.0, -2550.0}
    assert Thaw.way(51, {4124.0, -798.5, -2550.0}, player) == nil
    assert Thaw.way(51, {4124.0, -799.5, -2550.0}, player) != nil
  end

  @tag :no_client_data
  test "no terrain gives nil" do
    assert Thaw.way(51, {4124.0, 0.0, -2550.0}, {4132.0, 0.0, -2550.0}) == nil
    assert Thaw.way(999_999, {4124.0, 0.0, -2550.0}, {4132.0, 0.0, -2550.0}) == nil
  end
end
