defmodule BezgelorData.IdleWanderTest do
  @moduledoc """
  The walks of idle creatures as a file (`idle_wander.json`, #1291): one that is missing or broken is an error in the
  log, once, and nobody walks.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorData.IdleWander

  @moduletag :no_client_data
  @moduletag :tmp_dir

  @row [7, 1.5, 2.0, 3.0, "roan", "race", 6.5, [100, 0, 50], [[0, 1, [50, 10, 25]]]]
  @ours [8, 4.0, 0.0, 1.0, "our choice: animal", "ours", 5.0, [100, 0, 0], [[0, 1, []]]]
  @post [9, 5.0, 0.0, 1.0, "our choice: post", "ours", 5.5, [100, 0, 0], [[0, 1, []]]]
  @fly [10, 6.0, 0.0, 1.0, "our choice: flyer", "ours", 6.0, [100, 0, 0], [[0, 1, []]]]
  @file_ok %{
    "kinds" => %{
      "roan" => %{"home" => 0.2},
      "our choice: animal" => %{"home" => 0.12},
      "our choice: post" => %{"home" => 0.5, "post" => true},
      "our choice: flyer" => %{"home" => 0.12, "fly" => true, "quick" => true}
    },
    "worlds" => %{"51" => [@row]}
  }

  # The real walks are for the whole test run: put them back.
  setup do
    before = IdleWander.all()
    streets = IdleWander.streets()

    on_exit(fn ->
      :persistent_term.put({IdleWander, :all}, before)
      :persistent_term.put({IdleWander, :streets}, streets)
    end)

    {:ok, before: before, streets: streets}
  end

  # The app's own log formatter lives in bezgelor_core, which this app's test run does not have.
  defp log_of(fun), do: capture_log([format: "[$level] $message\n"], fun)

  defp write(dir, content) do
    path = Path.join(dir, "idle_wander.json")
    File.write!(path, if(is_binary(content), do: content, else: Jason.encode!(content)))
    path
  end

  test "the file the server ships is whole", %{before: before} do
    assert {:ok, all} =
             IdleWander.read(Application.app_dir(:bezgelor_data, "priv/data/idle_wander.json"))

    assert all == before
    assert Enum.sort(Map.keys(all)) == [22, 51, 426, 870, 990, 1061, 1387, 1421, 1658, 2979, 2997, 3460]

    evidence = for {_, units} <- all, {_, entry} <- units, uniq: true, do: entry.evidence
    assert Enum.sort(evidence) == [:name, :ours, :race]
  end

  test "an entry says what its evidence is", %{tmp_dir: dir} do
    path = write(dir, put_in(@file_ok, ["worlds", "51"], [@row, @ours, @post, @fly]))
    assert log_of(fn -> IdleWander.load(path) end) == ""

    assert IdleWander.get(51, 7, {1.5, 2, 3}) == %{
             kind: "roan",
             home: 0.2,
             evidence: :race,
             post: false,
             fly: false,
             quick: false,
             restless: false,
             raised: false,
             swims: false,
             radius: 6.5,
             speed: nil,
             places: {100, 0, 50},
             legs: [{0, 1, {50, 10, 25}}]
           }

    assert IdleWander.get(51, 8, {4, 0, 1}) == %{
             kind: "our choice: animal",
             home: 0.12,
             evidence: :ours,
             post: false,
             fly: false,
             quick: false,
             restless: false,
             raised: false,
             swims: false,
             radius: 5.0,
             speed: nil,
             places: {100, 0, 0},
             legs: [{0, 1, {}}]
           }

    assert %{post: true, fly: false, home: 0.5, evidence: :ours} =
             IdleWander.get(51, 9, {5, 0, 1})

    assert %{post: false, fly: true, quick: true, evidence: :ours} =
             IdleWander.get(51, 10, {6, 0, 1})
  end

  test "one whose row names no model has the speed of its look, by its creature", %{tmp_dir: dir} do
    file = put_in(@file_ok, ["worlds", "51"], [@row, @ours]) |> Map.put("speeds", %{"8" => 2})
    IdleWander.load(write(dir, file))
    assert %{speed: nil} = IdleWander.get(51, 7, {1.5, 2, 3})
    assert %{speed: 2.0} = IdleWander.get(51, 8, {4, 0, 1})

    assert {:error, "a broken entry" <> _} =
             IdleWander.read(write(dir, Map.put(file, "speeds", %{"8" => "fast"})))
  end

  test "a walk on a prop of the map has a 1 behind its legs", %{tmp_dir: dir} do
    path = write(dir, put_in(@file_ok, ["worlds", "51"], [@row ++ [1]]))
    assert %{51 => units} = IdleWander.load(path)
    assert [%{raised: true, swims: false, places: {100, 0, 50}}] = Map.values(units)

    # A 2: its ways are in deep water.
    assert %{51 => units} =
             IdleWander.load(write(dir, put_in(@file_ok, ["worlds", "51"], [@row ++ [2]])))

    assert [%{raised: true, swims: true}] = Map.values(units)

    assert {:error, "a broken entry" <> _} =
             IdleWander.read(write(dir, put_in(@file_ok, ["worlds", "51"], [@row ++ [3]])))
  end

  test "a missing file is one error in the log, and nobody walks", %{tmp_dir: dir} do
    path = Path.join(dir, "gone.json")
    log = log_of(fn -> assert IdleWander.load(path) == %{} end)
    assert log =~ "[error]"
    assert log =~ path
    assert log =~ "no such file"

    # Asked again and again by the zones: not read or logged a second time.
    assert log_of(fn ->
             for _ <- 1..3, do: assert(IdleWander.get(51, 7, {1.5, 2.0, 3.0}) == nil)
             assert IdleWander.all() == %{}
           end) == ""
  end

  test "so is a broken one: cut off, another shape, or with a row that is none", %{tmp_dir: dir} do
    short = List.delete_at(@row, 5)
    bad_places = List.replace_at(@row, 7, [100, 0])
    no_such_place = List.replace_at(@row, 8, [[0, 2, []]])
    unknown_kind = List.replace_at(@row, 4, "no such kind")

    broken =
      [String.slice(Jason.encode!(@file_ok), 0..-9//1), "", "[]", %{"worlds" => %{}}] ++
        for(
          row <- [short, bad_places, no_such_place, unknown_kind],
          do: put_in(@file_ok, ["worlds", "51"], [@row, row])
        )

    for content <- broken do
      path = write(dir, content)
      log = log_of(fn -> assert IdleWander.load(path) == %{} end)
      assert length(String.split(log, "[error]")) == 2, "#{inspect(content)}: #{log}"
    end
  end

  # Those who walk a whole street (`street_walks.json`): in the other file too, with the walks they have without it.

  @street [
    7,
    1.5,
    2.0,
    3.0,
    "our choice: street",
    "ours",
    80.0,
    [8000, 0, 0],
    [[0, 1, [4000, 5, 0]]]
  ]
  @streets_ok %{
    "kinds" => %{"our choice: street" => %{"home" => 0.12}},
    "worlds" => %{"51" => [@street]}
  }

  defp write_streets(dir, content) do
    path = Path.join(dir, "street_walks.json")
    File.write!(path, Jason.encode!(content))
    path
  end

  test "who walks a street has that walk, and all others theirs", %{tmp_dir: dir} do
    IdleWander.load(write(dir, put_in(@file_ok, ["worlds", "51"], [@row, @ours])))
    assert log_of(fn -> IdleWander.load_streets(write_streets(dir, @streets_ok)) end) == ""

    assert %{street: true, kind: "our choice: street", places: {8000, 0, 0}, post: false} =
             IdleWander.get(51, 7, {1.5, 2, 3})

    assert %{kind: "our choice: animal"} = other = IdleWander.get(51, 8, {4, 0, 1})
    refute Map.has_key?(other, :street)
    # Another world's creature is not this one.
    assert IdleWander.get(22, 7, {1.5, 2, 3}) == nil
  end

  test "without a whole file of the streets those people walk about like the rest", %{
    tmp_dir: dir
  } do
    IdleWander.load(write(dir, @file_ok))
    broken = put_in(@streets_ok, ["worlds", "51"], [@street, List.delete_at(@street, 5)])

    for path <- [Path.join(dir, "gone.json"), write_streets(dir, broken)] do
      log = log_of(fn -> assert IdleWander.load_streets(path) == %{} end)
      assert length(String.split(log, "[error]")) == 2, log
      assert log =~ path

      assert log_of(fn ->
               assert %{kind: "roan"} = walks = IdleWander.get(51, 7, {1.5, 2, 3})
               refute Map.has_key?(walks, :street)
             end) == ""
    end
  end

  test "the streets the server ships: people who walk about anyway, up to 150 m in one go",
       %{before: before, streets: streets} do
    path = Application.app_dir(:bezgelor_data, "priv/data/street_walks.json")
    assert {:ok, read} = IdleWander.read(path)

    assert Map.new(read, fn {w, units} -> {w, Map.keys(units)} end) ==
             Map.new(streets, fn {w, units} -> {w, Map.keys(units)} end)

    all = for {world, units} <- streets, {unit, walks} <- units, do: {world, unit, walks}
    assert all != []

    for {world, unit, walks} <- all do
      assert is_map_key(before[world], unit), "#{inspect(unit)} does not walk about"
      # As fast as in its circle, also when its row names no model.
      assert walks.speed == before[world][unit].speed
      assert walks.street and not walks.post and not walks.fly and not walks.raised
      # From the far end it goes home less often than not, but it does: `CreatureWander.way/4`.
      assert walks.home < 0.5

      reached = for {0, to, _bends} <- walks.legs, do: to
      assert reached == Enum.to_list(1..div(tuple_size(walks.places), 3))

      for {from, to, bends} <- walks.legs do
        line = [place(walks, from)] ++ points(bends) ++ [place(walks, to)]

        metres =
          line |> Enum.zip(tl(line)) |> Enum.map(fn {a, b} -> apart(a, b) end) |> Enum.sum()

        assert metres > 20.0 and metres <= 150.0, "#{inspect(unit)}: #{metres} m"
        for p <- line, do: assert(apart(p, {0, 0, 0}) <= walks.radius + 0.1)
      end
    end
  end

  defp place(_walks, 0), do: {0, 0, 0}
  defp place(walks, i), do: walks.places |> points() |> Enum.at(i - 1)

  defp points(cm),
    do:
      cm
      |> Tuple.to_list()
      |> Enum.chunk_every(3)
      |> Enum.map(fn [x, y, z] -> {x / 100, y / 100, z / 100} end)

  defp apart({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
