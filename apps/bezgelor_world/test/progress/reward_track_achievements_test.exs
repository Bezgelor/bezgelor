defmodule BezgelorWorld.Progress.RewardTrackAchievementsTest do
  @moduledoc """
  "You completed the Arcterra Reward Track one time", five and ten times (achievements 6095 to 6097, the only ones of type
  129): what a finished Challenge reward track counts for. That a track is finished is in
  `BezgelorWorld.Rewards.RewardsTest`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.{Achievements, Engine}
  alias BezgelorWorld.Rewards.TrackRules

  @now ~U[2026-12-30 12:00:00Z]
  @arcterra 36
  @once 6095
  @five_times 6096
  @ten_times 6097

  # In Thayd: the last reward can be claimed anywhere.
  @here 51

  defp engine do
    character = %{
      level: 50,
      race: 1,
      class: 1,
      faction_id: 167,
      active_path: 0,
      world_id: @here,
      world_zone_id: 0
    }

    Engine.new(1, "Snowy", character, %{
      achievements: [],
      titles: [],
      active_title: 0,
      reputations: %{}
    })
  end

  defp finish(state, track_id, times) do
    track = TrackRules.get(track_id)
    event = {:reward_track_finished, length(track.costs), track.world_id}
    Enum.reduce(1..times, state, fn _, state -> elem(Engine.handle(state, event, @now), 0) end)
  end

  defp done(state), do: Achievements.completed_ids(state.achievements)

  test "Arcterra's track counts wherever the player stands: once, five times, ten times" do
    assert %{world_id: 3335, costs: [300, 600, 900, 1_200]} = TrackRules.get(@arcterra)

    state = finish(engine(), @arcterra, 1)
    assert done(state) == [@once]
    assert state.character.world_id == @here

    state = finish(state, @arcterra, 3)
    assert done(state) == [@once]
    assert state.achievements.rows[@five_times].data0 == 4

    state = finish(state, @arcterra, 1)
    assert done(state) == [@once, @five_times]

    assert done(finish(state, @arcterra, 4)) == [@once, @five_times]
    assert done(finish(state, @arcterra, 5)) == [@once, @five_times, @ten_times]
  end

  test "another track does not count, not even for a player in Arcterra" do
    in_arcterra = put_in(engine().character.world_id, 3335)

    # Whitevale's, and the capital cities' one, whose challenges lie in more than one world.
    for track_id <- [23, 15] do
      assert done(finish(in_arcterra, track_id, 10)) == [], "track #{track_id}"
    end
  end
end
