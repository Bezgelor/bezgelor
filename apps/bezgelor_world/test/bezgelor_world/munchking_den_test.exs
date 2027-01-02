defmodule BezgelorWorld.MunchkingDenTest do
  @moduledoc """
  "ASSASSINATION: The Munchking" (path mission 1837, Soldier, of Celestion's episode 256): the Munchking (33439) stands in the
  lowest part of Tanglemore Den (WorldZone 381, world 51), 216 m below the terrain and 157 m from the nearest marker
  (WorldLocation2) of the den's rooms. The terrain above is Whitevale's (137), so the server took a player on the way down
  for Whitevale: its own Soldier episode (124) became the current one, the mission left the list and the kill counted nothing
  (issue #2890). In retail's closed beta the minimap says "Tanglemore Den" down there, the mission
  stays in the tracker and the kill completes it (https://www.youtube.com/watch?v=umF8zZq0zhk, 2014-01-17).

  The way and the three places where the client reports a room are those of the client on foot. It reports the third room
  (1819) on the way down and nothing after it. No marker of that room exists, so the report is refused, and the player stays in
  the second room, which is as good: nothing on the server asks for one of them. The tests need the generated Eastern zone map
  and heights (`BEZGELOR_TERRAIN_DIR`) and are left out without them.
  """
  use BezgelorWorld.ScriptCase

  import ExUnit.CaptureLog

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.WorldZone
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :terrain

  @world 51
  @grove 307
  @whitevale 137
  @den 381
  @first_room 1817
  @second_room 1818
  @third_room 1819

  @soldier 0
  @celestion_episode 256
  @mission 1837
  @beacon 33_440
  @munchking 33_439

  # From the beacon to the mouth, where the client reports the first room.
  @beside_the_beacon {2114.3, -870.8, -1448.0}
  @mouth {2098.7, -868.7, -1418.2}
  # The first room, to where the client reports the second.
  @to_the_border [
    {2100.9, -868.6, -1393.8},
    {2113.2, -868.5, -1358.6},
    {2122.0, -868.5, -1342.3},
    {2137.0, -868.5, -1323.9},
    {2148.2, -868.6, -1302.4},
    {2120.3, -868.5, -1295.2},
    {2108.5, -868.5, -1292.4}
  ]
  @through_the_second_room [
    {2100.5, -868.7, -1290.5},
    {2080.0, -868.5, -1256.9},
    {2101.7, -868.6, -1224.6},
    {2126.7, -868.3, -1217.8},
    {2161.9, -868.7, -1188.6},
    {2183.9, -869.4, -1160.2}
  ]
  # On down to where the client reports the third room, and to the Munchking.
  @to_the_third_room [
    {2167.4, -868.6, -1148.2},
    {2195.9, -867.5, -1127.2},
    {2218.4, -867.7, -1124.2},
    {2227.4, -868.6, -1114.0}
  ]
  @down_to_the_munchking [
    {2236.4, -873.7, -1104.7},
    {2236.4, -881.9, -1086.7},
    {2218.4, -885.4, -1070.2},
    {2188.4, -885.6, -1056.7},
    {2158.4, -885.4, -1043.2},
    {2128.4, -885.4, -1029.7}
  ]
  @beside_the_munchking {2110.0, -885.2, -1021.0}

  defp session(position, zone_id, more \\ %{}) do
    %{
      session_data:
        Map.merge(
          %{
            world_id: @world,
            entity: %{position: position},
            zone_id: zone_id,
            character_name: "Tester"
          },
          more
        )
    }
  end

  defp zone(state), do: state.session_data.zone_id
  defp in_den?(zone_id), do: zone_id == @den or @den in WorldZone.ancestors(zone_id)

  # The movement handler's order: the position is applied, then the zone is looked up.
  defp move(state, position),
    do: WorldZone.moved(put_in(state.session_data.entity.position, position), position)

  defp report(state, zone_id), do: WorldZone.reported(state, zone(state), zone_id)

  # On foot along `points`, 2 m a step.
  defp walk(state, points) do
    Enum.reduce(points, state, fn {tx, ty, tz}, state ->
      {fx, fy, fz} = state.session_data.entity.position
      n = max(1, ceil(:math.sqrt((tx - fx) ** 2 + (tz - fz) ** 2) / 2))

      Enum.reduce(1..n, state, fn i, state ->
        move(state, {fx + (tx - fx) * i / n, fy + (ty - fy) * i / n, fz + (tz - fz) * i / n})
      end)
    end)
  end

  defp to_the_third_room(state) do
    state =
      state
      |> walk([@mouth])
      |> report(@first_room)
      |> walk(@to_the_border)
      |> report(@second_room)
      |> walk(@through_the_second_room ++ @to_the_third_room)

    {state, log} = with_log(fn -> report(state, @third_room) end)
    assert log =~ "client reports zone #{@third_room}"
    state
  end

  defp at_the_munchking do
    @mouth
    |> session(@grove)
    |> move(@mouth)
    |> to_the_third_room()
    |> walk(@down_to_the_munchking ++ [@beside_the_munchking])
  end

  # The point of the terrain over `position`.
  defp above({x, _y, z}), do: {x, Terrain.height_at(@world, x, z), z}

  defp path({world_id, instance_id}, guid),
    do: :sys.get_state(Instance.via_tuple(world_id, instance_id)).player_info[guid].path

  test "the mission stays on the list all the way down, and the Munchking's death completes it" do
    id = 9_128_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone = start_zone(world_id: @world, instance_id: 2_890_000 + id, load_timeout: 120_000)

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside_the_beacon,
        health: 1_000_000,
        character: [active_path: @soldier, world_zone_id: @grove, level: 10]
      )

    [beacon] = creatures_of(zone, @beacon, @beside_the_beacon, 10.0)
    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain)

    assert eventually(
             fn -> match?(%{state_flags: 1}, path(zone, guid).missions[@mission]) end,
             5_000
           )

    state =
      session(@beside_the_beacon, @grove, %{instance_id: elem(zone, 1), entity_guid: guid})
      |> to_the_third_room()

    # (each point on the way down: the current episode's missions are the ones on the list, and the only ones a kill counts for)
    state =
      Enum.reduce(@down_to_the_munchking ++ [@beside_the_munchking], state, fn point, state ->
        state = walk(state, [point])

        assert path(zone, guid).episode == @celestion_episode,
               "off the list at #{inspect(point)}: the server has zone #{zone(state)}, episode #{path(zone, guid).episode}"

        state
      end)

    assert in_den?(zone(state))
    Instance.player_moved(zone, guid, @beside_the_munchking, {0.0, 0.0, 0.0})

    [munchking] = creatures_of(zone, @munchking, @beside_the_munchking, 20.0)

    assert {:ok, :killed, _} =
             Instance.damage_creature(zone, munchking.entity.guid, guid, 1_000_000)

    assert eventually(
             fn -> match?(%{completed: true}, path(zone, guid).missions[@mission]) end,
             5_000
           )
  end

  test "the terrain over the Munchking is Whitevale's, and nothing but the way there tells the den from it" do
    assert {:ok, @whitevale} = ZoneMap.zone_at(@world, @beside_the_munchking)
    {_x, y, _z} = @beside_the_munchking
    {_x, top, _z} = above(@beside_the_munchking)
    assert_in_delta top - y, 218, 3

    assert zone(move(session(@beside_the_munchking, nil), @beside_the_munchking)) == @whitevale
  end

  describe "out of the den" do
    # (4 m aside: a lookup takes 2 m on the ground plane)
    test "on the terrain over the Munchking the player is in Whitevale" do
      {x, y, z} = @beside_the_munchking
      assert zone(move(at_the_munchking(), above({x + 4.0, y, z}))) == @whitevale
    end

    test "at its mouth the player is in Tanglewood Grove once the client says so" do
      outside = {2098.1, -868.2, -1440.0}
      assert zone(at_the_munchking() |> move(outside) |> report(@grove)) == @grove
    end

    test "250 m on at the Munchking's level it is not the den, though the terrain is still over it" do
      {x, y, z} = @beside_the_munchking
      assert Terrain.height_at(@world, x - 250.0, z) - y > 100.0
      assert zone(move(at_the_munchking(), {x - 250.0, y, z})) == @whitevale
    end
  end

  # The longer reach is for a player whom the client itself has put in the den.
  test "a player the server put in the den by its markers alone is in Whitevale down there" do
    at = List.last(@through_the_second_room)
    state = move(session(at, nil), at)
    assert zone(state) == @second_room

    way = @to_the_third_room ++ @down_to_the_munchking ++ [@beside_the_munchking]
    refute in_den?(zone(walk(state, way)))
  end

  # (A marker of the second room has a circle that holds the place: `WorldZone.inside_circle?/3`.)
  test "a report of the den made beside the Munchking itself is taken" do
    assert WorldZone.inside_circle?(@world, @second_room, @beside_the_munchking)
    state = session(@beside_the_munchking, @whitevale)
    assert zone(report(state, @second_room)) == @second_room
  end
end
