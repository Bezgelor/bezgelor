defmodule BezgelorWorld.Zone.ChallengeRaceFinishTest do
  @moduledoc """
  Two timed races never ended at their finish: "Windrunner" (166, "Race to the top of Kel Vishal") and
  "Windy Climb" (1085, "Make it to the hut overlooking Skywind Ruins before time runs out"). Their rows name a list of creatures as well
  (8484, three Crimson Spiderbots; 1027, the number of challenge 1084's feathers), so a General challenge "with a
  target" waited for a kill, and arriving counted nothing.

  A player walks into the start marker, which starts the race, and on to the finish marker.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.Challenge

  @windrunner 166
  @windy_climb 1085
  # The other timed General challenges with a target: their numbers are no creatures' list, or they have a pane.
  @splashin_dash 477
  @back_to_basic 956

  test "Windrunner is finished by reaching the top of Kel Vishal" do
    run_race(@windrunner, 978)
  end

  test "Windy Climb is finished by reaching the hut" do
    run_race(@windy_climb, 4072)
  end

  test "killing what the row names neither starts nor ends a race" do
    now = 1_000_000

    for {id, creature} <- [{@windrunner, 18_901}, {@windy_climb, 11_379}] do
      kill = {:kill, creature, Challenge.creature_groups(creature)}
      {s, _} = Challenge.unlock(%Challenge{}, id, now)
      {s, _} = Challenge.event(s, kill, now, %{})
      refute Challenge.active?(s, id)

      {s, _} = Challenge.activate(s, id, now, %{force: true})
      assert Challenge.active?(s, id)
      {s, _} = Challenge.event(s, kill, now + 1_000, %{})
      assert Challenge.active?(s, id)
      assert Challenge.crediting(s, kill) == []
    end
  end

  test "a timed challenge whose target is no list of creatures keeps it and does not end at its indicator" do
    assert Challenge.info(@splashin_dash).target == 31_722
    assert Challenge.info(@back_to_basic).target == 44_441

    for id <- [@splashin_dash, @back_to_basic] do
      {:ok, finish} = BezgelorData.get_world_location(Challenge.info(id).indicator)
      now = 1_000_000
      {s, _} = Challenge.unlock(%Challenge{}, id, now)
      {s, _} = Challenge.activate(s, id, now, %{force: true})
      {s, _} = Challenge.tick(s, now + 1_000, %{position: place(finish)})
      assert Challenge.active?(s, id), "#{id} ended at its indicator"
    end
  end

  # The start marker is walked into from 60 m away; the way between the markers is not timed here.
  defp run_race(id, world_zone) do
    info = Challenge.info(id)
    {:ok, start} = BezgelorData.get_world_location(info.start_location)
    {:ok, finish} = BezgelorData.get_world_location(info.indicator)
    {x, y, z} = place(start)

    zone =
      start_zone(
        world_id: start.worldId,
        instance_id: 851_000 + System.unique_integer([:positive])
      )

    player =
      enter_sturdy(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: {x + 60.0, y, z},
        character: [level: 50, faction_id: 166]
      )

    Instance.zone_entered(zone, player, world_zone)
    assert eventually(fn -> unlocked?(zone, player, id) end, 3_000)
    # The first check only records where the player stands.
    Process.sleep(1_500)
    refute running?(zone, player, id)

    Instance.player_moved(zone, player, {x, y, z}, nil)
    assert eventually(fn -> running?(zone, player, id) end, 4_000), "the walk in did not start it"
    refute completed(zone, player, id) > 0

    Instance.player_moved(zone, player, place(finish), nil)
    assert eventually(fn -> completed(zone, player, id) == 1 end, 4_000), "arriving did not count"
    refute running?(zone, player, id)
    assert challenges(zone, player).records[id].best_tier == 3
    assert script_errors(zone) == []
  end

  defp place(wl), do: {wl.position0, wl.position1, wl.position2}

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges
  defp running?(zone, player, id), do: Map.has_key?(challenges(zone, player).active, id)

  defp unlocked?(zone, player, id),
    do: match?(%{unlocked: true}, challenges(zone, player).records[id])

  defp completed(zone, player, id) do
    case challenges(zone, player).records[id] do
      %{completion_count: n} -> n
      nil -> 0
    end
  end
end
