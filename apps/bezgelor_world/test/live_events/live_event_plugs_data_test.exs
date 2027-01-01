defmodule BezgelorWorld.LiveEvents.PlugsDataTest do
  @moduledoc """
  The rows of `designed_live_event_plugs.json` (docs/design/live-events.md, "The city plugs"): the
  file is whole, a row that is not is refused rather than filled in, and a row's packet is a
  housing plug's with other numbers in it.
  """
  use ExUnit.Case, async: true

  import ExUnit.CaptureLog, only: [with_log: 1]

  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketWriter}
  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.LiveEvents.{Plugs, SafeSpots}
  alias BezgelorWorld.LivePlugWire

  # The capital and the map its plugs are cut from.
  @maps %{51 => "Map\\Eastern51Plugs", 22 => "Map\\Western22Plugs"}

  # Metres a listed place may lie outside its district: props hang that far over a neighbour that stays bare.
  @overhang 16

  @good %{
    "world_id" => 51,
    "socket_id" => 1976,
    "plug_id" => 3245,
    "flags" => 63,
    "area" => [3520, -1760, 3776, -1568],
    "provenance" => "derived",
    "basis" => "a test"
  }

  defp file, do: read("designed_live_event_plugs.json")

  defp read(name) do
    :bezgelor_data
    |> :code.priv_dir()
    |> Path.join("data/" <> name)
    |> File.read!()
    |> Jason.decode!()
  end

  defp parse(entries), do: Plugs.parse(%{"events" => %{"winterfest" => %{"plugs" => entries}}})

  test "the committed file is whole: every row is read, and says where it comes from" do
    entries = for {_event, doc} <- file()["events"], entry <- doc["plugs"], do: entry
    assert entries != []

    {rows, errors} = Plugs.parse(file())
    assert errors == []

    assert length(for {_e, worlds} <- rows, {_w, rows} <- worlds, r <- rows, do: r) ==
             length(entries)

    for entry <- entries do
      assert entry["provenance"] in ["derived", "guess"], inspect(entry)
      assert is_binary(entry["basis"]) and entry["basis"] != "", inspect(entry)
    end
  end

  test "every committed plug is a plug world of its capital's plug map" do
    for {_event, worlds} <- elem(Plugs.parse(file()), 0),
        {world_id, rows} <- worlds,
        row <- rows do
      assert {:ok, world} = Store.get(:worlds, row.plug_id), "no World row #{row.plug_id}"
      assert {world.type, world.assetPath} == {4, @maps[world_id]}, inspect(row)
    end
  end

  # Not decorated yet (docs/design/live-events.md, "The city plugs"): the plug buries people who give a quest or a
  # service, or lets too much hang in the air, or its end shuts too many players in.
  @buried [1972, 1973, 1975, 1977, 2294, 2297, 2299, 2302, 2303]
  @hanging [1967, 1971, 2286, 2287, 2288, 2289, 2290, 2292, 2295, 2300]
  @shut_in_after [1969, 1970, 1978, 2301]
  @undecorated @buried ++ @hanging ++ @shut_in_after

  test "no committed row is for a district that must wait" do
    sockets =
      for {_e, worlds} <- elem(Plugs.parse(file()), 0),
          {_w, rows} <- worlds,
          r <- rows,
          do: r.socket_id

    assert sockets != []
    assert sockets -- @undecorated == sockets
  end

  test "each unit a committed row names is one unit of that event in that world, named once" do
    rows =
      for {event, worlds} <- elem(Plugs.parse(file()), 0),
          {w, rows} <- worlds,
          r <- rows,
          do: {event, w, r}

    named = for {event, world, row} <- rows, unit <- row.units, do: {event, world, unit}
    assert named != []
    assert Enum.uniq_by(named, fn {_, world, u} -> {world, u.creature_id, u.at} end) == named

    for {event, world, unit} <- named do
      defs =
        for d <- read("designed_live_event_spawns.json")["events"][event]["spawns"],
            d["world_id"] == world,
            do: d

      assert [_one] =
               Enum.filter(
                 defs,
                 &Plugs.unit?(unit, %{creature_id: &1["creature_id"], position: &1["position"]})
               ),
             "#{inspect(unit)} is not one row of #{event} in world #{world}"
    end
  end

  test "every committed row has its safe spots, worked out for its flags, and none leads into another place" do
    spots = SafeSpots.parse(read("designed_live_event_safe_spots.json"))

    rows =
      for {_e, worlds} <- elem(Plugs.parse(file()), 0), {_w, rows} <- worlds, r <- rows, do: r

    assert rows != []

    for %{socket_id: socket, world_id: world, flags: flags, area: area} <- rows do
      assert %{flags: ^flags, places: places} = spots.sockets[socket],
             "socket #{socket} has no list for flags #{flags}"

      assert places != %{}

      for {iz, runs} <- places, {ix0, ix1, low, high, target} <- runs do
        assert low < high

        for ix <- [ix0, ix1] do
          assert near_district?({ix, iz}, spots.cell, area),
                 "socket #{socket}: the place at #{ix * spots.cell}, #{iz * spots.cell} is more than #{@overhang} m outside #{inspect(area)}"
        end

        # All of a city's plugs are there together, so a free spot is free of every one of them.
        assert listed_in(spots, rows, world, target) == [],
               "socket #{socket}: #{inspect(target)} is itself a listed place"
      end
    end
  end

  test "every committed row has the places it leaves behind, worked out for its flags, and none leads into another" do
    spots = SafeSpots.parse(read("designed_live_event_after_spots.json"))

    rows =
      for {_e, worlds} <- elem(Plugs.parse(file()), 0), {_w, rows} <- worlds, r <- rows, do: r

    assert Enum.sort(Map.keys(spots.sockets)) == Enum.sort(for r <- rows, do: r.socket_id)

    for %{socket_id: socket, plug_id: plug, world_id: world, flags: flags, area: area} <- rows do
      assert %{plug_id: ^plug, flags: ^flags, places: places} = spots.sockets[socket],
             "socket #{socket}: its list of places after the plug is not for plug #{plug} with flags #{flags}"

      assert places != %{}

      for {iz, runs} <- places, {ix0, ix1, low, high, {x, _, z} = target} <- runs do
        assert low < high

        for ix <- [ix0, ix1] do
          assert near_district?({ix, iz}, spots.cell, area),
                 "socket #{socket}: the place at #{ix * spots.cell}, #{iz * spots.cell} is more than #{@overhang} m outside #{inspect(area)}"
        end

        # The way down is a short one: the nearest floor of the city, not one across the district.
        assert :math.sqrt((x - ix0 * spots.cell) ** 2 + (z - iz * spots.cell) ** 2) < 32

        assert listed_in(spots, rows, world, target) == [],
               "socket #{socket}: #{inspect(target)} is itself a listed place"
      end
    end
  end

  test "places that do not fit the plug of their socket are named, one line for each socket" do
    row = %{socket_id: 2293, plug_id: 3244, flags: 63}
    entry = %{"plug_id" => 3244, "flags" => 63, "targets" => [], "places" => []}
    lists = &SafeSpots.parse(%{"cell" => 0.5, "sockets" => &1})
    assert SafeSpots.misfits(lists.(%{"2293" => entry}), [row]) == []

    for {what, sockets, rows, says} <- [
          {"another plug", %{"2293" => %{entry | "plug_id" => 3264}}, [row], ["2293", "3264"]},
          {"other flags", %{"2293" => %{entry | "flags" => 62}}, [row], ["2293", "62"]},
          {"no list", %{}, [row], ["2293", "3244"]},
          {"no plug", %{"2293" => entry, "2296" => entry}, [row], ["2296", "no plug"]}
        ] do
      assert [line] = SafeSpots.misfits(lists.(sockets), rows), what
      for word <- says, do: assert(line =~ word, "#{what}: #{line}")
    end
  end

  # The sockets of `world` that list `position`.
  defp listed_in(spots, rows, world, {x, y, z}) do
    ix = floor(x / spots.cell)

    for %{socket_id: id, world_id: ^world} <- rows,
        {ix0, ix1, low, high, _} <-
          get_in(spots.sockets, [id, :places, floor(z / spots.cell)]) || [],
        ix in ix0..ix1 and y >= low and y <= high,
        do: id
  end

  describe "a wrong entry of the safe spots" do
    # Socket 1967 is whole: a run of three cells, and one of one cell to the second target.
    @whole %{
      "flags" => 62,
      "targets" => [[10.0, 1.0, 20.0], [30.0, 1.0, 40.0]],
      "places" => [[5, 1, 3, -1.0, 0.5, 0], [6, 1, 1, -1.0, 0.5, 1]]
    }
    @whole_places %{
      5 => [{1, 3, -1.0, 0.5, {10.0, 1.0, 20.0}}],
      6 => [{1, 1, -1.0, 0.5, {30.0, 1.0, 40.0}}]
    }

    defp list(sockets), do: %{"cell" => 2, "sockets" => Map.put(sockets, "1967", @whole)}

    # The list read, and its lines in the log.
    defp read_list(json) do
      {spots, log} = with_log(fn -> SafeSpots.parse(json) end)
      {spots, for(line <- String.split(log, "\n"), line =~ "safe spots", do: line)}
    end

    test "a whole list says nothing, and the committed one is whole" do
      assert {%{cell: 2, sockets: sockets}, []} = read_list(list(%{}))
      assert sockets == %{1967 => %{flags: 62, plug_id: nil, places: @whole_places}}

      for file <- ["designed_live_event_safe_spots.json", "designed_live_event_after_spots.json"] do
        assert {%{sockets: sockets}, []} = read_list(read(file))
        assert map_size(sockets) > 0
      end

      # No file (said where it is read): no spots.
      assert {%{sockets: none}, []} = read_list(%{})
      assert none == %{}
    end

    test "a wrong place is left out with one line that names it; every other place stays" do
      for {what, wrong} <- [
            {"a target that is not there", [5, 7, 7, -1.0, 0.5, 2]},
            {"a target below 0", [5, 7, 7, -1.0, 0.5, -1]},
            {"a target that is a broken one", [5, 7, 7, -1.0, 0.5, 1]},
            {"five numbers", [5, 7, 7, -1.0, 0.5]},
            {"no list", "x"},
            {"a cell that is no whole number", [5, 7.5, 8, -1.0, 0.5, 0]},
            {"a row of cells that is none", [nil, 7, 7, -1.0, 0.5, 0]},
            {"a run backwards", [5, 8, 7, -1.0, 0.5, 0]},
            {"a run across the world", [5, 0, 1_000_000_000, -1.0, 0.5, 0]},
            {"a height that is text", [5, 7, 7, "-1", 0.5, 0]},
            {"heights the wrong way round", [5, 7, 7, 0.5, -1.0, 0]}
          ] do
        socket = %{
          "flags" => 62,
          "targets" => [[1.0, 2.0, 3.0], [4.0, 5.0]],
          "places" => [[5, 4, 4, -1.0, 0.5, 0], wrong, [5, 9, 9, -1.0, 0.5, 0]]
        }

        {spots, lines} = read_list(list(%{"2293" => socket}))

        assert [{4, 4, _, _, _}, {9, 9, _, _, _}] = Enum.sort(spots.sockets[2293].places[5]), what
        assert Map.keys(spots.sockets[2293].places) == [5], what
        assert spots.sockets[1967].places == @whole_places, what
        assert [line] = lines, "#{what}: #{inspect(lines)}"
        assert line =~ "2293" and line =~ inspect(wrong), "#{what}: #{line}"
      end
    end

    test "a wrong socket is left out with one line that names it; the others stay" do
      for {what, id, socket} <- [
            {"no number", "x", @whole},
            {"a number and more", "2293b", @whole},
            {"no flags", "2293", Map.delete(@whole, "flags")},
            {"flags out of range", "2293", %{@whole | "flags" => 64}},
            {"no targets", "2293", Map.delete(@whole, "targets")},
            {"no places", "2293", Map.delete(@whole, "places")},
            {"no object", "2293", 7}
          ] do
        {spots, lines} = read_list(list(%{id => socket}))
        assert spots.sockets == %{1967 => %{flags: 62, plug_id: nil, places: @whole_places}}, what
        assert [line] = lines, "#{what}: #{inspect(lines)}"
        assert line =~ id, "#{what}: #{line}"
      end
    end

    test "a list whose cells have no size, or that is none, moves nobody and says so" do
      for wrong <- [
            %{list(%{}) | "cell" => 0},
            Map.delete(list(%{}), "cell"),
            %{list(%{}) | "sockets" => []},
            []
          ] do
        assert {%{sockets: none}, [_line]} = read_list(wrong)
        assert none == %{}
      end
    end
  end

  test "a listed place may lie #{@overhang} m outside its district, on every side, and no farther" do
    # Cells of 2 m; the district is x 0..100, z 0..200.
    area = {0, 0, 100, 200}

    for cell <- [{-9, 50}, {58, 50}, {25, -9}, {25, 108}],
        do: assert(near_district?(cell, 2, area), inspect(cell))

    for cell <- [{-10, 50}, {59, 50}, {25, -10}, {25, 109}],
        do: refute(near_district?(cell, 2, area), inspect(cell))
  end

  test "a player gets a city's plugs from 1,536 m of a district on, on every side of it, and not from farther" do
    # The district is x 0..100, z 0..200. World 51 is a whole continent: half of it lies in the same strip as Thayd.
    row = %{world_id: 51, socket_id: 1976, plug_id: 3245, flags: 62, area: {0, 0, 100, 200}}
    wanted? = fn x, z -> Plugs.wanted([row], [], {x, -800.0, z}) == [row] end

    for {side, near, far} <- [
          {"west", {-1_536.0, 100.0}, {-1_537.0, 100.0}},
          {"east", {1_636.0, 100.0}, {1_637.0, 100.0}},
          {"north", {50.0, -1_536.0}, {50.0, -1_537.0}},
          {"south", {50.0, 1_736.0}, {50.0, 1_737.0}},
          # Off a corner both distances count: 1,414 m and 1,556 m.
          {"south-east", {1_100.0, 1_200.0}, {1_200.0, 1_300.0}}
        ] do
      {x, z} = near
      assert wanted?.(x, z), "#{side}: no plugs at #{x}, #{z}"
      {x, z} = far
      refute wanted?.(x, z), "#{side}: plugs already at #{x}, #{z}"
    end

    assert wanted?.(50.0, 100.0)
  end

  test "a unit in the way: moved, gone, or the row is refused" do
    at = [3700.0, -842.0, -1650.0]

    defs =
      for {id, p} <- [{1, at}, {1, [3700.2, -842.0, -1650.0]}, {2, at}],
          do: %{creature_id: id, position: p, rotation: [1.0, 0.0, 0.0]}

    row = fn unit ->
      parse([Map.put(@good, "units", [Map.merge(%{"creature_id" => 1, "at" => at}, unit)])])
    end

    {%{"winterfest" => %{51 => moved}}, []} = row.(%{"to" => [3701, -842, -1651]})

    assert [%{position: [3701, -842, -1651], rotation: [1.0, 0.0, 0.0]} | rest] =
             Plugs.place(defs, moved)

    assert rest == tl(defs)

    {%{"winterfest" => %{51 => gone}}, []} = row.(%{"gone" => true})
    assert Plugs.place(defs, gone) == tl(defs)
    assert Plugs.place(defs, []) == defs

    for bad <- [
          %{},
          %{"gone" => false},
          %{"gone" => true, "to" => at},
          %{"to" => [1, 2]},
          %{"at" => nil, "gone" => true}
        ] do
      assert {rows, [error]} = row.(bad), "#{inspect(bad)} passes"
      assert rows == %{}
      assert error =~ "unit"
    end
  end

  test "a unit of the world on the plug's ground: at its place there, turned or not, and at its own without the plug" do
    at = [3700.0, -842.0, -1650.0]
    def = %{creature_id: 1, position: at, rotation: [1.0, 0.0, 0.0], level: 3}
    other = %{creature_id: 1, position: [3700.2, -842.0, -1650.0], rotation: [1.0, 0.0, 0.0]}

    row = fn unit ->
      unit = Map.merge(%{"creature_id" => 1, "at" => at}, unit)
      parse([Map.put(@good, "world_units", [unit])])
    end

    for {turn, faces} <- [{%{}, [1.0, 0.0, 0.0]}, {%{"rotation" => [2, 0, 0]}, [2.0, 0.0, 0.0]}] do
      {%{"winterfest" => %{51 => [%{world_units: units}]}}, []} =
        row.(Map.put(turn, "to", [3700, -839, -1650]))

      stands = Plugs.stand(def, units)
      assert %{position: [3700.0, -839.0, -1650.0], rotation: ^faces, level: 3} = stands
      assert Plugs.stand(stands, units) == stands
      assert Plugs.stand(stands, []) == def
      assert Plugs.stand(other, units) == other
    end

    assert {%{"winterfest" => %{51 => [%{world_units: []}]}}, []} = parse([@good])

    for bad <- [
          %{},
          %{"gone" => true},
          %{"to" => [1, 2]},
          %{"to" => "up"},
          %{"to" => at, "rotation" => 2.0},
          %{"to" => at, "at" => nil},
          %{"to" => at, "creature_id" => nil}
        ] do
      assert {rows, [error]} = row.(bad), "#{inspect(bad)} passes"
      assert rows == %{}
      assert error =~ "world unit"
    end
  end

  test "a row that misses a value, or has one out of range, is refused: no default stands in" do
    assert {%{"winterfest" => %{51 => [%{flags: 63, socket_id: 1976}]}}, []} = parse([@good])

    for key <- ["world_id", "socket_id", "plug_id", "flags", "area"] do
      assert {rows, [error]} = parse([Map.delete(@good, key)]), "a row without #{key} passes"
      assert rows == %{}
      assert error =~ "#{key} is nil"
    end

    for {key, value} <- [{"flags", 0}, {"flags", 64}, {"flags", "63"}, {"socket_id", 0x4000}],
        do: assert({_, [_]} = parse([Map.put(@good, key, value)]))

    assert {_, [twice]} = parse([@good, Map.put(@good, "plug_id", 3114)])
    assert twice =~ "socket 1976 is there twice"
  end

  test "the flags of a row are the flags on the wire, whatever they are" do
    for flags <- [63, 62, 16, 1] do
      {%{"winterfest" => %{51 => rows}}, []} = parse([Map.put(@good, "flags", flags)])

      assert [{:up, _guid, {1976, 3245, ^flags}}] = LivePlugWire.plugs(Plugs.change([], rows))
    end
  end

  test "the packet is a housing plug's, field for field, but for the four numbers it is about" do
    {%{"winterfest" => %{51 => [row]}}, []} = parse([@good])
    [{:server_entity_create, payload}] = Plugs.change([], [row])

    # The entity BezgelorWorld.Zone.HousingHooks puts a plot's plug up with.
    housing = %ServerEntityCreate{
      guid: Plugs.guid(1976),
      entity_type: ServerEntityCreate.plug_type(),
      socket_id: 1976,
      plug_id: 3245,
      plug_flags: 63,
      faction1: 0,
      faction2: 0
    }

    {:ok, writer} = ServerEntityCreate.write(housing, PacketWriter.new())
    assert payload == PacketWriter.to_binary(writer)
  end

  @tag :client_oracle
  test "the client's parser takes the create and the destroy whole" do
    {%{"winterfest" => %{51 => [row]}}, []} = parse([@good])

    for {opcode, payload} <- Plugs.change([], [row]) ++ Plugs.change([row], []) do
      assert :ok = ClientOracle.accepts?(opcode, payload)
      cut = binary_part(payload, 0, byte_size(payload) - 1)
      assert {:error, _} = ClientOracle.accepts?(opcode, cut)
    end
  end

  # Is the cell's nearest edge within `@overhang` of the district?
  defp near_district?({ix, iz}, size, {x0, z0, x1, z1}) do
    (ix + 1) * size >= x0 - @overhang and ix * size <= x1 + @overhang and
      (iz + 1) * size >= z0 - @overhang and iz * size <= z1 + @overhang
  end
end
