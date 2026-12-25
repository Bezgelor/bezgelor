defmodule BezgelorData.FloorsTest do
  @moduledoc """
  The surfaces of buildings and props (`BezgelorData.Floors`) from a `.bzf` file: the layout
  `tools/terrain/extract_floors.py` writes, and nothing where there is no usable file.
  """
  use ExUnit.Case, async: false

  @moduletag :no_client_data

  alias BezgelorData.Floors

  @tmp Path.join(System.tmp_dir!(), "bezgelor_floors_test_#{System.unique_integer([:positive])}")

  setup do
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, @tmp)
    File.mkdir_p!(@tmp)

    for map <- ~w(House Cut Old Garbled Short Nowhere),
        do: :persistent_term.erase({Floors, :unusable, map})

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(@tmp)
    end)

    :ok
  end

  # A map with one cell, {cx, cz} of area {gx, gz}: `squares` is %{{x, z} in the cell => raw heights, upwards}.
  defp write_map(map, squares, {gx, gz} \\ {64, 64}, {cx, cz} \\ {0, 0}) do
    raw = for z <- 0..31, x <- 0..31, do: Map.get(squares, {x, z}, [])
    all = List.flatten(raw)

    cell =
      [
        for(heights <- raw, do: length(heights)),
        for(h <- all, do: rem(h, 256)),
        for(h <- all, do: div(h, 256))
      ]
      |> :erlang.iolist_to_binary()
      |> :zlib.compress()

    write_file(map, <<byte_size(cell)::little-32, cell::binary>>, gz * 128 + gx, cz * 16 + cx)
  end

  defp write_file(map, cell, area, index) do
    grid_at = 8 + 128 * 128 * 4

    File.write!(Path.join(@tmp, map <> ".bzf"), [
      "BZFL",
      <<1::little-32>>,
      :binary.copy(<<0::32>>, area),
      <<grid_at::little-32>>,
      :binary.copy(<<0::32>>, 128 * 128 - area - 1),
      :binary.copy(<<0::32>>, index),
      <<grid_at + 256 * 4::little-32>>,
      :binary.copy(<<0::32>>, 255 - index),
      cell
    ])
  end

  defp raw(y), do: round((y + 2048) * 8)
  defp raw_terrain(y), do: raw(y) + 0x8000

  test "the surfaces of a square, upwards, floors above one another" do
    write_map("House", %{
      {5, 7} => [raw(-20.0), raw(-10.5), raw(300.25)],
      {6, 7} => [raw(-15.0)]
    })

    assert Floors.levels("House", 5.2, 7.9) == [
             {-20.0, :floor},
             {-10.5, :floor},
             {300.25, :floor}
           ]

    # The next square has its own, the one after none.
    assert Floors.levels("House", 6.0, 7.0) == [{-15.0, :floor}]
    assert Floors.levels("House", 7.0, 7.0) == []
  end

  test "the terrain a file holds is told from the floors" do
    write_map("Cave", %{{0, 0} => [raw(-60.0), raw_terrain(-20.0), raw(-5.0)]})

    assert Floors.levels("Cave", 0.5, 0.5) == [
             {-60.0, :floor},
             {-20.0, :terrain},
             {-5.0, :floor}
           ]
  end

  # Area {61, 47}, cell {10, 3}: x -1536 + 320 .. + 32, z -8704 + 96 .. + 32.
  test "the squares of an area west and north of the origin" do
    write_map("Far", %{{31, 0} => [raw(-952.5)]}, {61, 47}, {10, 3})

    assert Floors.levels("Far", -1184.5, -8607.5) == [{-952.5, :floor}]
    assert Floors.levels("Far", -1185.5, -8607.5) == []
    assert Floors.levels("Far", -1184.5, -8606.5) == []
    assert Floors.levels("Far", -1183.5, -8607.5) == :unknown
  end

  test "unknown without a file, or outside its cells and the map; nothing where it was read" do
    write_map("House", %{{5, 7} => [raw(-20.0)]})

    assert Floors.levels("Nowhere", 5.0, 7.0) == :unknown
    assert Floors.levels("House", 5.0, 700.0) == :unknown
    assert Floors.levels("House", 40.0, 7.0) == :unknown
    assert Floors.levels("House", 1.0e9, 7.0) == :unknown

    # The cell beside it was read and has no surface: that is no fault of the file.
    path = Path.join(@tmp, "House.bzf")
    <<head::binary-size(8 + 128 * 128 * 4 + 4), _::32, rest::binary>> = File.read!(path)
    File.write!(path, [head, <<1::little-32>>, rest])
    assert Floors.levels("House", 40.0, 7.0) == []
    assert Floors.levels("House", 5.0, 7.0) == [{-20.0, :floor}]
    assert reason("House") == nil
  end

  test "a file that cannot be used says why, and knows nothing" do
    house = %{{5, 7} => [raw(-20.0)]}
    write_map("Cut", house)
    path = Path.join(@tmp, "Cut.bzf")
    whole = File.read!(path)
    File.write!(path, binary_part(whole, 0, byte_size(whole) - 4))
    assert Floors.levels("Cut", 5.0, 7.0) == :unknown
    assert reason("Cut") == :cut_short

    # Another version, with a surface there.
    <<"BZFL", 1::little-32, rest::binary>> = whole
    File.write!(Path.join(@tmp, "Old.bzf"), ["BZFL", <<2::little-32>>, rest])
    assert Floors.levels("Old", 5.0, 7.0) == :unknown
    assert reason("Old") == :bad_version

    area = 64 * 128 + 64
    write_file("Garbled", <<4::little-32, "nope">>, area, 0)
    assert Floors.levels("Garbled", 5.0, 7.0) == :unknown
    assert reason("Garbled") == :bad_cell

    short = :zlib.compress(:binary.copy(<<1>>, 1024) <> <<0, 0>>)
    write_file("Short", <<byte_size(short)::little-32, short::binary>>, area, 0)
    assert Floors.levels("Short", 5.0, 7.0) == :unknown
    assert reason("Short") == :bad_cell
  end

  # Why a map's file was last refused (it is logged once per map and reason).
  defp reason(map), do: :persistent_term.get({Floors, :unusable, map}, nil)
end
