defmodule BezgelorWorld.SecurityHubZoneTest do
  @moduledoc """
  "Construct Crusher" (challenge 335, Levian Bay, GitHub #1924, report 2503): on the ramps between the rooms of
  Security Hub Sigma (WorldZone 1310) the challenge counted down to its failure. The hub lies below Olyssia (3030, not
  a zone above the hub's), and on two of its ramps no marker stands within 40 m, so the server put the player in Olyssia
  there while the client, still in the hub, reported nothing.

  Positions lie on the straight lines between the hub's markers (WorldLocation2 19383, 19420, 19972). The tests need the
  generated zone maps (`BEZGELOR_TERRAIN_DIR`); the tag `:zone_map` skips them without.
  """
  use ExUnit.Case, async: false

  @moduletag :zone_map

  alias BezgelorData.{Terrain, ZoneMap}
  alias BezgelorProtocol.WorldZone

  @world 1387
  @hub 1310
  # Challenge 335's restriction zone, over the hub.
  @station 1306
  @olyssia 3030
  # The place the report was made at, beside marker 19323.
  @entry {-1767.0, -1047.5, -6025.3}
  # Marker 19383, the middle room.
  @middle {-1767.5, -1054.5, -5933.9}
  @north_ramp {-1767.9, -1050.2, -5886.4}
  # Marker 19420, the room north of it.
  @north {-1768.2, -1046.2, -5842.5}
  @west_ramp {-1808.9, -1056.7, -5933.6}
  # Marker 19972, the room west of it.
  @west {-1897.0, -1061.5, -5933.1}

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

  defp at(state, position), do: put_in(state.session_data.entity.position, position)
  defp zone(state), do: state.session_data.zone_id
  defp in_hub, do: WorldZone.reported(state(@entry, @olyssia), @olyssia, @hub)

  # Walk straight to `to` in steps of 2 m, the distance at which the server looks at the zone again.
  # `each` sees the state after every step.
  defp walk(state, {tx, ty, tz} = to, each \\ fn _ -> :ok end) do
    {x, y, z} = state.session_data.entity.position
    steps = max(1, trunc(:math.sqrt((tx - x) ** 2 + (tz - z) ** 2) / 2.0))

    walked =
      Enum.reduce(1..steps, state, fn n, state ->
        t = n / steps
        position = {x + (tx - x) * t, y + (ty - y) * t, z + (tz - z) * t}
        state = state |> at(position) |> WorldZone.moved(position)
        each.(state)
        state
      end)

    at(walked, to)
  end

  # The zone map alone, without the terrain's heights beside it.
  defp no_heights do
    dir = Path.join(System.tmp_dir!(), "bezgelor_hub_#{System.unique_integer([:positive])}")
    File.mkdir_p!(dir)
    zones = Terrain.map_name(@world) <> ".bzz"
    File.ln_s!(Path.join(Terrain.dir(), zones), Path.join(dir, zones))
    previous = Application.get_env(:bezgelor_data, :terrain_dir)
    Application.put_env(:bezgelor_data, :terrain_dir, dir)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_data, :terrain_dir, previous),
        else: Application.delete_env(:bezgelor_data, :terrain_dir)

      File.rm_rf!(dir)
    end)
  end

  setup ctx do
    # The hub has a marker whose circle (154 m) holds the ramps too, and under the terrain the client's word is taken in
    # it (`WorldZone.inside_circle?/3`). In a cave its markers reach 100 m, too (`cave_here?/4`). What holds for an interior
    # without either is tested here with the circles and the terrain's heights away.
    circles = {WorldZone, :circles, @world}
    if ctx[:no_circles], do: :persistent_term.put(circles, %{}), else: :persistent_term.erase(circles)
    on_exit(fn -> :persistent_term.erase(circles) end)
    if ctx[:no_circles], do: no_heights()

    # (A fixture map elsewhere may have left its markers' map zones behind.)
    :persistent_term.erase({WorldZone, :zoned_markers, @world})
    assert ZoneMap.available?(@world), "the zone maps are there, but not the Western one"
    :ok
  end

  test "the ramps lie under Olyssia, with no marker of the hub to tell" do
    assert @station in WorldZone.ancestors(@hub)
    refute @olyssia in WorldZone.ancestors(@hub)

    for ramp <- [@north_ramp, @west_ramp] do
      assert {:ok, @olyssia} = ZoneMap.zone_at(@world, ramp)
      refute WorldZone.marker_here?(@world, @hub, ramp)
    end
  end

  test "a player the client reported in the hub stays in it on every step over the ramps" do
    hub = in_hub()
    assert zone(hub) == @hub

    in_hub? = fn s ->
      assert zone(s) == @hub, "in #{zone(s)} at #{inspect(s.session_data.entity.position)}"
    end

    Enum.reduce(
      [@middle, @north_ramp, @north, @north_ramp, @middle, @west_ramp, @west, @west_ramp],
      hub,
      &walk(&2, &1, in_hub?)
    )
  end

  test "the client's report of Olyssia takes the player out, on a ramp too" do
    out = in_hub() |> walk(@middle) |> walk(@north_ramp) |> WorldZone.reported(@hub, @olyssia)
    assert zone(out) == @olyssia
    # (A step on: still between the markers.)
    {x, y, z} = @north_ramp
    assert zone(walk(out, {x, y, z + 2.2})) == @olyssia
  end

  @tag :no_circles
  test "a report the server ignores ends the client's word: on the ramp the map speaks again" do
    # Whitevale's zone 137 is nowhere near.
    hub = in_hub() |> walk(@middle) |> WorldZone.reported(@hub, 137)
    assert zone(hub) == @hub
    ramp = walk(hub, @north_ramp)
    assert zone(ramp) == @olyssia

    # The next report that is taken counts again.
    back = ramp |> walk(@middle) |> WorldZone.reported(@olyssia, @hub)
    assert zone(walk(back, @north_ramp)) == @hub
  end

  # The client reports its zone once, so a report made on a ramp (a login there, an arrival) is not repeated.
  @tag :no_circles
  test "a report ignored on the ramp is taken at the hub's next marker, and holds from there" do
    arrived = WorldZone.reported(state(@north_ramp, @olyssia), @olyssia, @hub)
    assert zone(arrived) == @olyssia

    at_marker = walk(arrived, @north)
    assert zone(at_marker) == @hub
    assert at_marker.session_data.zone_reported == true
    assert zone(walk(at_marker, @north_ramp)) == @hub
  end

  @tag :terrain
  test "with the hub's circle a report on the ramp is taken at once, and a teleport there stays in the hub" do
    assert WorldZone.inside_circle?(@world, @hub, @north_ramp)
    assert zone(WorldZone.reported(state(@north_ramp, @olyssia), @olyssia, @hub)) == @hub

    hub = walk(in_hub(), @middle)
    there = hub |> WorldZone.teleported(@north_ramp) |> at(@north_ramp) |> WorldZone.moved(@north_ramp)
    assert zone(there) == @hub

    # The client's word that it is out counts there as anywhere.
    assert zone(WorldZone.reported(there, @hub, @olyssia)) == @olyssia
  end

  @tag :no_circles
  test "the same for a report made while the world was loading" do
    loading =
      put_in(state(@north_ramp, @olyssia).session_data[:zone_reported_while_loading], @hub)

    arrived = loading |> WorldZone.moved(@north_ramp) |> WorldZone.arrived(@olyssia)
    assert zone(arrived) == @olyssia
    assert zone(arrived |> walk(@north) |> walk(@north_ramp)) == @hub
  end

  @tag :no_circles
  test "an ignored report is forgotten when the client reports another zone" do
    out =
      state(@north_ramp, @olyssia)
      |> WorldZone.reported(@olyssia, @hub)
      |> WorldZone.reported(@hub, @olyssia)

    # The marker alone still puts the player in the hub, as a guess that the ramp ends.
    at_marker = walk(out, @north)
    assert zone(at_marker) == @hub
    assert zone(walk(at_marker, @north_ramp)) == @olyssia
  end

  @tag :no_circles
  test "a teleport out of the hub ends the client's word; one within it does not" do
    hub = walk(in_hub(), @middle)

    out =
      hub |> WorldZone.teleported(@north_ramp) |> at(@north_ramp) |> WorldZone.moved(@north_ramp)

    assert zone(out) == @olyssia

    within = hub |> WorldZone.teleported(@north) |> at(@north) |> WorldZone.moved(@north)
    assert zone(within) == @hub
    assert zone(walk(within, @north_ramp)) == @hub
  end

  # Skeech Slayer (336, area 1346), report 2533: a marker of Olyssia (20019) stands on the deck of Engineering Sublevel
  # Theta, and the zone switched there while the client reported nothing.
  test "a marker of the zone above on the interior's deck does not take the player out" do
    deck = {-1905.6, -972.4, -6251.9}
    by_marker = {-1834.3, -956.8, -6235.2}
    assert {:ok, @olyssia} = ZoneMap.zone_at(@world, by_marker)

    theta = WorldZone.reported(state(deck, @olyssia), @olyssia, 1346)
    assert zone(theta) == 1346
    assert zone(walk(theta, by_marker)) == 1346
  end

  @tag :terrain
  test "without a report the markers put the player in the hub, and it stays in it on the ramp below the terrain" do
    guessed = state(@entry, @olyssia) |> WorldZone.moved(@entry)
    assert zone(guessed) == @hub
    assert zone(guessed |> walk(@middle) |> walk(@north_ramp)) == @hub
  end

  @tag :no_circles
  test "without a report the markers alone still put the player in the hub, not on the ramp" do
    guessed = state(@entry, @olyssia) |> WorldZone.moved(@entry)
    assert zone(guessed) == @hub
    assert zone(guessed |> walk(@middle) |> walk(@north_ramp)) == @olyssia
  end
end
