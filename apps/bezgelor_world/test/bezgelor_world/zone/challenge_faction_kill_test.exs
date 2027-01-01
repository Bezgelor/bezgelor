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

  defp unlocked(state),
    do: Challenge.summary(PlayerChallenges.get(state, @guid).challenges, 0).unlocked

  defp in_world_zone(world_zone, faction \\ nil) do
    state = %{
      zone_id: 51,
      player_challenges: %{
        @guid => %{challenges: %Challenge{}, character_id: nil, zones: nil}
      },
      player_info: if(faction, do: %{@guid => %{character: %{faction_id: faction}}}, else: %{}),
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

  # Sonic Plaza in the Defile (WorldZone 2228): "Kill Dominion scientists" and "Kill Exile scientists".
  test "Brain Drain is the one against the other side" do
    for {faction, own, others} <- [{167, 1075, 1076}, {166, 1076, 1075}] do
      state = in_world_zone(2228, faction)
      assert own in unlocked(state)
      refute others in unlocked(state)
    end
  end

  test "Firestorm Fighter, against the Dominion's forces, is not for a Dominion player" do
    assert @firestorm_fighter in unlocked(in_world_zone(@emberwood, 167))
    refute @firestorm_fighter in unlocked(in_world_zone(@emberwood, 166))
  end

  test "a challenge against creatures of nobody's side is for both" do
    # Buzz Off (48), and Chompacabra Challenger (221) in the Palerock Wilds (141): some of its creatures
    # are friendly to all.
    for faction <- [166, 167], {zone, id} <- [{988, 48}, {141, 221}] do
      assert id in unlocked(in_world_zone(zone, faction))
    end
  end

  test "one that a character unlocked before is locked again" do
    records = for id <- [1075, 1076], into: %{}, do: {id, %{unlocked_at: DateTime.utc_now()}}

    blank = %{
      completion_count: 0,
      failure_count: 0,
      best_tier: 0,
      last_tier: 0,
      reward_points: 0,
      cooldown_until: nil
    }

    s = Challenge.load(Map.new(records, fn {id, r} -> {id, Map.merge(blank, r)} end))

    assert Challenge.summary(Challenge.lock_other_side(s, 166), 0).unlocked == [1076]
    assert Challenge.summary(Challenge.lock_other_side(s, 167), 0).unlocked == [1075]
    assert Challenge.summary(Challenge.lock_other_side(s, nil), 0).unlocked == [1075, 1076]
  end

  test "a creature of another faction does not count" do
    # Scorched Tangleroot (30437), faction 498, in the same area.
    state = in_emberwood() |> kill(30_437)

    assert PlayerChallenges.get(state, @guid).challenges.active == %{}
  end
end
