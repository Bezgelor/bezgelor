defmodule BezgelorWorld.Zone.ChallengeArrivalTest do
  @moduledoc """
  Player reports 686, 687 and 706: a challenge sat unlocked in the log and never started while the
  player stood where it takes place (Arachnicide and Egg Smasher in Venombite Pass on Crimson
  Isle, Pilfering Pearls in Seaspine Cove). Only Combat challenges flagged 0x20 started by
  themselves, on a kill. Now a challenge without flag 0x04 (all three) starts on its first counted
  kill or use, as the retail recordings show (Arachnicide came up at 2% and Pilfering Pearls at 1/6
  in FlamingGnats' playthrough, October 2018), and one with the flag starts when the player walks
  into its start location, else its indicator location (`Challenge.arrived/3`, run on the zone's
  activity tick).

  The real Crimson Isle (world 870), as a level 3 Dominion player arrives: world entry in the
  island's zone unlocks both challenges, the player walks from the beach to Venombite Pass.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.Challenge

  @arachnicide 252
  @egg_smasher 253
  @pilfering_pearls 328
  @flitterfly_chaser 410
  # Grimvoid Rampage (Deradune): flag 0x04 and no unit that starts it, its indicator 43997 (radius 200) is its
  # start place. (Falkrin War Banners stood here before: its torch starts it, challenge_starter_test.exs.)
  @grimvoid 326
  @place_inside {-4759.8, -950.3, 224.3}
  @place_outside {-4359.8, -950.3, 224.3}
  @deradune [583, 483]
  # A zone outside the challenge's area.
  @elsewhere [3030]
  @skeech_slayer 336
  @mollusk 26_462

  # Mondo's Beachhead (report 679), far from both challenges' places.
  @beach {-7990.8, -974.5, -246.6}
  # Where the reporter of 686 stood (Venombite Pass, WorldZone 1320).
  @venombite {-7259.7, -993.6, -488.6}

  test "walking into Venombite Pass starts neither Arachnicide nor Egg Smasher: they start on their first kill or smash" do
    zone = start_zone(world_id: 870, instance_id: 870_000 + System.unique_integer([:positive]))

    player =
      enter_sturdy(zone, connection(),
        position: @beach,
        character: [level: 3, faction_id: 166, world_zone_id: 1236]
      )

    assert eventually(
             fn ->
               unlocked?(zone, player, @arachnicide) and unlocked?(zone, player, @egg_smasher)
             end,
             3_000
           )

    Instance.player_moved(zone, player, @venombite, nil)
    Instance.zone_entered(zone, player, 1320)
    Process.sleep(2_500)
    assert active(zone, player) == []
  end

  test "a Venombite Spider killed in Crimson Isle starts Arachnicide, and the kill counts" do
    spider = hd(BezgelorData.Paths.target_group_creatures(Challenge.info(@arachnicide).target))
    groups = Challenge.creature_groups(spider)
    {s, _} = Challenge.unlock(%Challenge{}, @arachnicide, 0)

    {s, _out} = Challenge.event(s, {:kill, spider, groups}, 1_000, %{zones: [622]})
    assert s.active[@arachnicide].count == 1

    # Elsewhere (another zone) a kill starts nothing.
    {s2, _} = Challenge.unlock(%Challenge{}, @arachnicide, 0)
    {s2, _} = Challenge.event(s2, {:kill, spider, groups}, 1_000, %{zones: [483]})
    refute Challenge.active?(s2, @arachnicide)
  end

  test "the zone ends a run at the message of its clock" do
    zone = start_zone(world_id: 870, instance_id: 870_000 + System.unique_integer([:positive]))
    player = enter(zone, connection(), position: @beach, character: [level: 3, faction_id: 166, world_zone_id: 1236])
    assert eventually(fn -> unlocked?(zone, player, @arachnicide) end, 3_000)

    {world_id, instance_id} = zone
    pid = GenServer.whereis(Instance.via_tuple(world_id, instance_id))
    path = [:player_challenges, player, Access.key(:challenges)]

    state =
      :sys.replace_state(pid, fn state ->
        update_in(state, path, fn s ->
          {s, _} = Challenge.activate(s, @arachnicide, System.system_time(:millisecond), %{})
          s
        end)
      end)

    assert %{deadline: at} = get_in(state, path).active[@arachnicide]
    send(pid, {:challenge_clock, player, at - 1})
    assert active(zone, player) == [@arachnicide]
    send(pid, {:challenge_clock, player, at})
    assert active(zone, player) == []
  end

  # Report 1311: a player who logs in inside a start place has not walked in, so the first check
  # after login starts nothing (Flitterfly Chaser then, Grimvoid Rampage here: a challenge with
  # flag 0x04, which starts at its start place).
  test "a player who is already in a start place at the first check (login) does not start it" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @grimvoid, 0)
    ctx = %{position: @place_inside, zones: [583, 483]}

    {s, out} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @grimvoid)
    assert out == []

    # Walking out and back in is a walk in: it starts.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: @place_outside})
    {s, _} = Challenge.arrived(s, now, ctx)
    assert Challenge.active?(s, @grimvoid)
  end

  # Flitterfly Chaser (410, no flag 0x04) starts on the first flitterfly caught, not on walking
  # into the grove (worldLocation 22406, radius 2514).
  test "walking into Everstar Grove does not start Flitterfly Chaser" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @flitterfly_chaser, 0)
    ctx = %{position: {-387.1, -1014.3, -3512.1}, zones: [1414]}

    {s, _} = Challenge.arrived(s, now, %{ctx | position: {-3213.9, -905.2, -536.8}})
    {s, _} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @flitterfly_chaser)
  end

  test "Pilfering Pearls starts on the first mollusk used, not at its indicator, and not while on cooldown" do
    {s, _} = Challenge.unlock(%Challenge{}, @pilfering_pearls, 0)
    now = System.system_time(:millisecond)
    # The reporter of 706 stood here, in Seaspine Cove (WorldZone 1364, under 1305 and 1304).
    ctx = %{position: {-3508.0, -997.1, -5921.6}, zones: [1364, 1305, 1304]}

    # Walking in starts nothing.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: @beach})
    {s, _} = Challenge.arrived(s, now, ctx)
    refute Challenge.active?(s, @pilfering_pearls)

    use =
      {:activate, @mollusk,
       BezgelorWorld.Quest.Relations.target_groups(@mollusk) ++
         Challenge.creature_groups(@mollusk)}

    # On cooldown (failed or completed a moment ago): a mollusk starts nothing.
    cooled = put_in(s.records[@pilfering_pearls].cooldown_until, now + 60_000)
    assert {%{active: active}, _} = Challenge.event(cooled, use, now, ctx)
    assert active == %{}

    # Off cooldown: the first mollusk starts it at 1/6.
    {s, out} = Challenge.event(s, use, now, ctx)
    assert s.active[@pilfering_pearls].count == 1

    assert Enum.any?(
             out,
             &match?({:send, %{result: :activate, challenge_id: @pilfering_pearls}}, &1)
           )
  end

  # Report 2533: Skeech Slayer (336, Combat, flags 0, area WorldZone 1346 Engineering Sublevel Theta, indicator
  # WorldLocation2 43705 of radius 76) started again at each switch of the server's zone near the deck. It has
  # no flag 0x04, so it starts on its first kill, not on a walk in.
  test "Skeech Slayer starts on its first kill, not on walking into its indicator's circle" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @skeech_slayer, 0)
    ctx = %{position: {-1868.7, -964.6, -6243.5}, zones: [1346, 1306, 1304], world_id: 1387}

    # 147 m from the circle's centre, then inside it.
    {s, _} = Challenge.arrived(s, now, %{ctx | position: {-1868.2, -978.0, -6400.0}})
    {s, out} = Challenge.arrived(s, now + 1_000, ctx)
    refute Challenge.active?(s, @skeech_slayer)
    assert out == []

    skeech = hd(BezgelorData.Paths.target_group_creatures(Challenge.info(@skeech_slayer).target))
    kill = {:kill, skeech, Challenge.creature_groups(skeech)}
    {s, _} = Challenge.event(s, kill, now + 2_000, ctx)
    assert s.active[@skeech_slayer].count == 1
  end

  # The same report's rule, on a challenge that starts at its start place: the position alone says whether the
  # player is inside, so a switch of the server's zone while they stay inside is not a walk in.
  test "a zone switch while the player stays inside the start place is not a walk in" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @grimvoid, 0)

    # Walked in while the server's zone is another one: outside the challenge's area, no start.
    {s, _} = Challenge.arrived(s, now, at(@place_outside, @deradune))
    {s, _} = Challenge.arrived(s, now + 1_000, at(@place_inside, @elsewhere))
    {s, _} = Challenge.arrived(s, now + 2_000, at(@place_inside, @elsewhere))
    refute Challenge.active?(s, @grimvoid)

    # The zone switches to the challenge's area and back: the player has not walked in again.
    {s, out} = Challenge.arrived(s, now + 3_000, at(@place_inside, @deradune))
    refute Challenge.active?(s, @grimvoid)
    assert out == []
    {s, _} = Challenge.arrived(s, now + 4_000, at(@place_inside, @elsewhere))
    {s, _} = Challenge.arrived(s, now + 5_000, at(@place_inside, @deradune))
    refute Challenge.active?(s, @grimvoid)

    # Out of the place and back in, inside the area: a walk in, it starts.
    {s, _} = Challenge.arrived(s, now + 6_000, at(@place_outside, @deradune))
    {s, _} = Challenge.arrived(s, now + 7_000, at(@place_inside, @deradune))
    assert Challenge.active?(s, @grimvoid)
  end

  test "a walk in whose zone change comes one check after the move still starts the challenge" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @grimvoid, 0)

    {s, _} = Challenge.arrived(s, now, at(@place_outside, @elsewhere))
    # The move is seen before the zone change that comes with it.
    {s, _} = Challenge.arrived(s, now + 1_000, at(@place_inside, @elsewhere))
    refute Challenge.active?(s, @grimvoid)
    {s, _} = Challenge.arrived(s, now + 2_000, at(@place_inside, @deradune))
    assert Challenge.active?(s, @grimvoid)
  end

  defp at(position, zones), do: %{position: position, zones: zones}

  defp unlocked?(zone, player, id) do
    case activity(zone, {:player_challenges, player}) do
      %{challenges: %{records: records}} -> match?(%{unlocked: true}, records[id])
      _ -> false
    end
  end

  defp active(zone, player) do
    case activity(zone, {:player_challenges, player}) do
      %{challenges: %{active: a}} -> a |> Map.keys() |> Enum.sort()
      _ -> :none
    end
  end
end
