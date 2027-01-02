defmodule BezgelorWorld.Zone.ChallengeSplashinDashTest do
  @moduledoc """
  Splashin' Dash (challenge 477, "Run from geyser to geyser as they erupt", Western Ellevar) could not be
  finished: its target 31722 is the plain activation of other units, so the twenty Water Geysers that stand on
  its way counted nothing, and its goal was read as 120,000, a time in ms.

  A player walks into the start marker, which starts the race, and runs to each geyser.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.Challenge

  @moduletag timeout: 180_000

  @challenge 477
  @world 22
  @geyser 52_251
  # The Stormseeker Commune's subzone where the first geysers stand.
  @subzone 396
  # The top of a geyser's rise over its captured place, at the ground (Spline2 16516 to 16535).
  @ground 16.3

  test "the race calls at the twenty geysers that stand, and no other challenge has stops" do
    geysers =
      for %{creature_id: @geyser, position: [x, y, z]} <- Store.get_object_spawns(@world),
          do: {x, y, z}

    info = Challenge.info(@challenge)
    assert length(geysers) == 20
    assert Enum.sort(info.stops) == Enum.sort(geysers)
    assert Challenge.goal(info, 0) == 20

    with_stops =
      for c <- Store.list(:challenges), Challenge.info(c.id).stops != [], do: c.id

    assert with_stops == [@challenge]
  end

  test "using something else with the target's spell counts nothing" do
    now = 1_000_000
    {s, _} = Challenge.unlock(%Challenge{}, @challenge, now)
    {s, _} = Challenge.activate(s, @challenge, now, %{force: true})
    {s, _} = Challenge.event(s, {:cast, 31_722}, now + 1_000, %{})
    assert s.active[@challenge].count == 0
  end

  test "a geyser run past between two checks counts, one 7 m to the side does not" do
    now = 1_000_000
    {x, y, z} = hd(route())
    {s, _} = Challenge.unlock(%Challenge{}, @challenge, now)
    {s, _} = Challenge.activate(s, @challenge, now, %{force: true})
    at = fn s, ms, position -> elem(Challenge.tick(s, now + ms, %{position: position}), 0) end

    s = s |> at.(1_000, {x - 9.0, y, z + 7.0}) |> at.(2_000, {x + 9.0, y, z + 7.0})
    assert s.active[@challenge].count == 0
    s = s |> at.(3_000, {x + 9.0, y, z}) |> at.(4_000, {x - 9.0, y, z})
    assert s.active[@challenge].count == 1
  end

  test "a player runs from geyser to geyser and finishes" do
    {:ok, start} = BezgelorData.get_world_location(Challenge.info(@challenge).start_location)
    {x, y, z} = {start.position0, start.position1, start.position2}

    zone =
      start_zone(world_id: @world, instance_id: 477_000 + System.unique_integer([:positive]))

    player =
      enter_sturdy(zone, connection(),
        id: 77_000 + System.unique_integer([:positive]),
        position: {x - 60.0, y, z},
        character: [level: 10, faction_id: 166]
      )

    Instance.zone_entered(zone, player, @subzone)
    assert eventually(fn -> match?(%{unlocked: true}, record(zone, player)) end, 3_000)
    # The first check only records where the player stands.
    assert eventually(fn -> challenges(zone, player).inside != nil end, 3_000)
    assert count(zone, player) == :none

    Instance.player_moved(zone, player, {x, y, z}, nil)
    assert eventually(fn -> count(zone, player) == 0 end, 4_000), "the walk in did not start it"

    [first, second | rest] = route()
    call_at(zone, player, first, 1)
    call_at(zone, player, second, 2)

    # Back at the first one: it has counted in this run. The next one counts 3, not 4.
    Instance.player_moved(zone, player, ground(first), nil)
    assert eventually(fn -> run(zone, player).from == ground(first) end, 3_000)
    assert count(zone, player) == 2

    {last, between} = List.pop_at(rest, -1)
    for {geyser, n} <- Enum.with_index(between, 3), do: call_at(zone, player, geyser, n)
    assert Map.get(record(zone, player), :completion_count) == 0

    Instance.player_moved(zone, player, ground(last), nil)
    assert eventually(fn -> record(zone, player).completion_count == 1 end, 4_000)
    assert count(zone, player) == :none
    assert script_errors(zone) == []
  end

  # The geysers from the start on: each time the nearest of those left.
  defp route do
    {:ok, wl} = BezgelorData.get_world_location(Challenge.info(@challenge).start_location)
    route({wl.position0, wl.position1, wl.position2}, Challenge.info(@challenge).stops)
  end

  defp route(_from, []), do: []

  defp route({x, _, z}, left) do
    next = Enum.min_by(left, fn {gx, _, gz} -> (gx - x) ** 2 + (gz - z) ** 2 end)
    [next | route(next, left -- [next])]
  end

  defp call_at(zone, player, geyser, n) do
    Instance.player_moved(zone, player, ground(geyser), nil)
    assert eventually(fn -> count(zone, player) == n end, 4_000), "geyser #{n} did not count"
  end

  defp ground({x, y, z}), do: {x, y + @ground, z}

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp record(zone, player), do: challenges(zone, player).records[@challenge]
  defp run(zone, player), do: challenges(zone, player).active[@challenge]

  defp count(zone, player) do
    case run(zone, player) do
      %{count: n} -> n
      nil -> :none
    end
  end
end
