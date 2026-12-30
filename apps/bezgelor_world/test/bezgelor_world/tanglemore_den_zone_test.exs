defmodule BezgelorWorld.TanglemoreDenZoneTest do
  @moduledoc """
  Tanglemore Den (WorldZone 381, its rooms 1817 and 1818, world 51, Celestion) runs below the terrain from Tanglewood Grove
  (307, its parent) under The Verdant Vale (301) and a zone without a name (1429). The terrain map gives those three on the
  way through, and some of the markers (WorldLocation2) that stand in the den carry them too. The server took a player the
  client had reported in the den for 301 and 1429 there and refused the client's report of the second room, so Tanglemore
  Terminator (challenge 510, area 381) warned of leaving the area and failed 10 s later in the middle of the den (issues
  #3294 and #4239, reports 3696, 4431, 4498 and 4654). In retail the challenge ran on through the den to the end of its
  time, the minimap at "Tanglemore Den" (https://www.youtube.com/watch?v=DN29rhKwvSU&t=494, 2014-06-29).

  The way and the two places where the client reports a room are those of the client on foot. The tests need the generated
  Eastern zone map and heights (`BEZGELOR_TERRAIN_DIR`) and are left out without them.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Challenge

  @moduletag :terrain

  @world 51
  @grove 307
  @vale 301
  @unnamed 1429
  @den 381
  @first_room 1817
  @second_room 1818
  @terminator 510
  # Another cave of Celestion, 1,000 m away: Darkloam Hole, and one of its graves.
  @darkloam 1606
  @in_darkloam {1722.9, -1001.2, -2306.9}

  # The mouth, where the client reports the first room; on under The Verdant Vale; where it reports the second room.
  @mouth {2098.7, -868.7, -1418.2}
  @to_the_border [
    {2100.9, -868.6, -1393.8},
    {2113.2, -868.5, -1358.6},
    {2122.0, -868.5, -1342.3},
    {2137.0, -868.5, -1323.9},
    {2148.2, -868.6, -1302.4},
    {2120.3, -868.5, -1295.2},
    {2108.5, -868.5, -1292.4}
  ]
  # On to the far end, under The Verdant Vale and then the zone without a name.
  @to_the_end [
    {2100.5, -868.7, -1290.5},
    {2080.0, -868.5, -1256.9},
    {2101.7, -868.6, -1224.6},
    {2126.7, -868.3, -1217.8},
    {2159.3, -867.8, -1218.3},
    {2194.8, -868.5, -1238.1},
    {2200.0, -868.0, -1200.0},
    {2181.0, -869.2, -1165.5}
  ]
  # In the den under The Verdant Vale: no marker of the den within 10 m, the nearest of all is one of the vale's.
  @under_the_vale {2137.0, -868.5, -1323.9}

  defp state(position, zone_id) do
    %{
      session_data: %{
        world_id: @world,
        entity: %{position: position},
        zone_id: zone_id,
        character_name: "Tester"
      }
    }
  end

  defp zone(state), do: state.session_data.zone_id
  defp in_den?(zone_id), do: zone_id == @den or @den in WorldZone.ancestors(zone_id)

  # The movement handler's order: the position is applied, then the zone is looked up.
  defp move(state, position) do
    WorldZone.moved(put_in(state.session_data.entity.position, position), position)
  end

  defp report(state, zone_id), do: WorldZone.reported(state, zone(state), zone_id)

  # On foot along `points`, 2 m a step: the state and where each step was, with the zone the session had there.
  defp walk(state, points) do
    Enum.reduce(points, {state, []}, fn {tx, ty, tz}, {state, steps} ->
      {fx, fy, fz} = state.session_data.entity.position
      n = max(1, ceil(:math.sqrt((tx - fx) ** 2 + (tz - fz) ** 2) / 2))

      Enum.reduce(1..n, {state, steps}, fn i, {state, steps} ->
        at = {fx + (tx - fx) * i / n, fy + (ty - fy) * i / n, fz + (tz - fz) * i / n}
        state = move(state, at)
        {state, steps ++ [{at, zone(state)}]}
      end)
    end)
  end

  defp at_the_mouth, do: @mouth |> state(@grove) |> move(@mouth) |> report(@first_room)

  defp through_the_den do
    {state, first} = walk(at_the_mouth(), @to_the_border)
    {state, second} = state |> report(@second_room) |> walk(@to_the_end)
    {state, first ++ second}
  end

  # The point of the terrain over `position`.
  defp above({x, _y, z}), do: {x, Terrain.height_at(@world, x, z), z}

  test "the map gives three zones over the den, and only the first is its parent" do
    assert {:ok, @grove} = ZoneMap.zone_at(@world, @mouth)
    assert {:ok, @vale} = ZoneMap.zone_at(@world, @under_the_vale)
    assert {:ok, @unnamed} = ZoneMap.zone_at(@world, {2159.3, -867.8, -1218.3})

    assert [@den, @grove | _] = WorldZone.ancestors(@first_room)
    assert [@den, @grove | _] = WorldZone.ancestors(@second_room)
    refute @vale in WorldZone.ancestors(@grove)
  end

  test "a player who walks through the den is in it all the way" do
    {state, steps} = through_the_den()

    out = for {at, zone} <- steps, not in_den?(zone), do: {at, zone}

    assert out == [],
           "#{length(out)} of #{length(steps)} steps outside the den, from #{inspect(List.first(out))}"

    assert zone(state) == @second_room
  end

  test "the client's report of the second room is taken where the client makes it" do
    {state, _} = walk(at_the_mouth(), @to_the_border)
    assert zone(report(state, @second_room)) == @second_room
  end

  test "Tanglemore Terminator runs on through the den with no warning of leaving its area" do
    {_, steps} = through_the_den()
    ctx = fn zone -> %{zones: [zone | WorldZone.ancestors(zone)]} end

    {s, _} =
      Challenge.activate(%Challenge{}, @terminator, 0, Map.put(ctx.(@first_room), :force, true))

    assert Challenge.active?(s, @terminator)

    # 2 m every 400 ms: the whole way takes less than the challenge's time.
    for {{at, zone}, i} <- Enum.with_index(steps, 1), reduce: s do
      s ->
        {s, out} = Challenge.tick(s, i * 400, ctx.(zone))
        assert out == [], "at #{inspect(at)}, in zone #{zone}: #{inspect(out)}"
        s
    end
  end

  describe "the server's say" do
    test "a far-off cave the client claims is refused, in the den as on the terrain over it" do
      in_den = at_the_mouth() |> walk(@to_the_border) |> elem(0) |> move(@under_the_vale)
      on_top = move(state(above(@under_the_vale), @vale), above(@under_the_vale))

      for {state, kept} <- [{in_den, zone(in_den)}, {on_top, @vale}] do
        log = capture_log(fn -> assert zone(report(state, @darkloam)) == kept end)
        assert log =~ "client reports zone #{@darkloam}"
        assert log =~ "ignored"
      end
    end

    test "the den itself is refused on the terrain over it" do
      on_top = above(@under_the_vale)
      capture_log(fn -> assert zone(report(state(on_top, @vale), @first_room)) == @vale end)
    end
  end

  # What takes a player out of the den before the client has reported another zone: a way up to the terrain (a lift, a
  # shaft, a jump, a recall, the Holo-Crypt) or into another cave.
  describe "out of the den without a report" do
    test "on the terrain over it the map's zone is back" do
      {in_den, _} = walk(at_the_mouth(), Enum.take(@to_the_border, 5))
      assert zone(move(in_den, above(@under_the_vale))) == @vale
    end

    test "in another cave the den is left" do
      {in_den, _} = walk(at_the_mouth(), Enum.take(@to_the_border, 5))
      refute in_den?(zone(move(in_den, @in_darkloam)))
    end
  end

  # Without the heights of the terrain nothing tells the den from the vale over it: the map's zone, as before.
  test "a server without the world's heights takes the map's zone under the vale" do
    dir = Path.join(System.tmp_dir!(), "bezgelor_den_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    File.ln_s!(Path.join(Terrain.dir(), "Eastern.bzz"), Path.join(dir, "Eastern.bzz"))
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)

    assert Terrain.height_at(@world, 2137.0, -1323.9) == nil
    assert ZoneMap.available?(@world)

    {state, _} = walk(at_the_mouth(), Enum.take(@to_the_border, 4))
    assert zone(state) == @vale
    capture_log(fn -> assert zone(report(state, @second_room)) == @vale end)
  end
end
