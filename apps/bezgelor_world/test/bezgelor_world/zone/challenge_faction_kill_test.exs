defmodule BezgelorWorld.Zone.ChallengeFactionKillTest do
  @moduledoc """
  A Combat challenge whose target is a FactionIdGroup (TargetGroup type 3) counts the kills of
  creatures of that faction or of a faction under it. "Firestorm Fighter" (449, Emberwood, flag
  0x20: it starts on a qualifying kill) targets TargetGroup 3619 = faction 170 "Dominion NPC";
  the Firestorm units of its area are faction 170 (Firestorm Pyroslinger 30400). The kill path
  read only creature lists (types 1 and 9) and groups of groups, so no kill ever matched it:
  production reports 538 and 608, and on production none of the 32 Combat challenges with a
  faction target had been completed (151 records, 0 completions).

  The real client's sequence: the player walks into Emberwood (ClientZoneChange, the challenge
  unlocks), then kills a Firestorm unit.
  """
  use ExUnit.Case, async: true

  alias BezgelorCore.Entity
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.PlayerChallenges

  @firestorm_fighter 449
  @pyroslinger 30_400
  # Emberwood's WorldZone where reports 608 stood (1585, under 1560, 1558 and the challenge's 2044).
  @emberwood 1585
  @guid 1

  setup do
    if Challenge.info(@firestorm_fighter) == nil, do: flunk("client tables are not loaded")
    :ok
  end

  defp effect, do: fn state, _ -> state end

  defp in_emberwood, do: in_world_zone(@emberwood)

  defp in_world_zone(world_zone) do
    state = %{
      zone_id: 51,
      player_challenges: %{
        @guid => %{challenges: %Challenge{}, character_id: nil, zones: nil}
      },
      player_info: %{},
      entities: %{}
    }

    PlayerChallenges.zone_entered(state, @guid, world_zone, effect())
  end

  defp kill(state, creature_id) do
    PlayerChallenges.killed(
      state,
      [@guid],
      %Entity{guid: 900, type: :creature, creature_id: creature_id},
      effect()
    )
  end

  test "walking into Emberwood unlocks Firestorm Fighter" do
    state = in_emberwood()

    assert @firestorm_fighter in Challenge.summary(
             PlayerChallenges.get(state, @guid).challenges,
             0
           ).unlocked
  end

  test "killing a Firestorm Pyroslinger starts Firestorm Fighter and counts the kill" do
    state = in_emberwood() |> kill(@pyroslinger)

    s = PlayerChallenges.get(state, @guid).challenges
    assert Map.has_key?(s.active, @firestorm_fighter)

    # A Pyroslinger is a Challenger, but Firestorm Fighter has flags 0x20 and 0x80: it counts 1,
    # as on retail (19% to 39% of 5, https://www.youtube.com/watch?v=lOU0VZM5j_E&t=280).
    assert s.active[@firestorm_fighter].count == 1
  end

  test "a started Firestorm Fighter counts every Firestorm kill" do
    state = in_emberwood() |> kill(@pyroslinger) |> kill(@pyroslinger) |> kill(@pyroslinger)

    assert PlayerChallenges.get(state, @guid).challenges.active[@firestorm_fighter].count == 3
  end

  test "a kill through the zone's kill path counts the creature's weight" do
    # Buzz Off (48, flag 0x20, tiers 4/6/8) in WorldZone 988: a Whimwood Barbtail (Superior, 1.75)
    # starts it, over the challenge's 0.52 a count.
    state = in_world_zone(988) |> kill(61_754)

    count = PlayerChallenges.get(state, @guid).challenges.active[48].count
    assert_in_delta count, 1.75 / 0.52, 1.0e-5
  end

  # {challenge, WorldZone in its area, a creature placed there}. Tanglemore Terminator's (510) Gobbler
  # stands just outside of Tanglemore Den, where none of its faction is placed.
  @by_faction [
    {74, 974, 17_099},
    {449, 1585, 30_400},
    {450, 1573, 57_148},
    {468, 396, 30_464},
    {510, 1817, 32_912},
    {646, 2114, 37_962},
    {1008, 2889, 52_020},
    {1021, 1709, 23_885},
    {1093, 4203, 57_168},
    {1102, 4154, 54_996},
    {1118, 2686, 37_963}
  ]

  test "each named Combat challenge with a faction target starts on a kill of that faction and counts it" do
    for {id, area, creature_id} <- @by_faction do
      %{type: 0, target: target} = Challenge.info(id)
      assert {:ok, %{type: 3}} = BezgelorData.Store.get(:target_groups, target)

      # Only this challenge is unlocked: an area can have a second Combat challenge, and one runs at a time.
      {only, _} = Challenge.unlock(%Challenge{}, id, 0)
      state = in_world_zone(area)
      assert id in Challenge.summary(PlayerChallenges.get(state, @guid).challenges, 0).unlocked

      state = put_in(state.player_challenges[@guid].challenges, only) |> kill(creature_id)

      assert %{^id => %{count: count}} = PlayerChallenges.get(state, @guid).challenges.active
      assert count > 0, "challenge #{id}"
    end
  end

  test "a creature of another faction does not count" do
    # Scorched Tangleroot (30437), faction 498, in the same area.
    state = in_emberwood() |> kill(30_437)

    assert PlayerChallenges.get(state, @guid).challenges.active == %{}
  end
end
