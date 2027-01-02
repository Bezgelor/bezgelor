defmodule BezgelorWorld.Zone.ChallengeStarterUnitTest do
  @moduledoc """
  GitHub #2051 (report 2598), "Supply Run" (challenge 47, XAS Forward Camp in Galeras): the challenge started when
  the player came near, and its Supply Crate (Creature2 18389) could not be used any more.

  The client offers the crate only while the challenge neither runs nor is on cooldown (Prerequisite 18530: types 69
  and 125, NotEqual), so the crate is what starts it, not the way to it (`Challenge.starters/1`,
  docs/design/designed-values.md, "Challenges").
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.{ServerChallengeResult, ServerChallengeUpdate}
  alias BezgelorWorld.Challenge

  # Galeras is in world 51 (Alizar): its zone loads thousands of spawns.
  @moduletag timeout: 240_000

  @supply_run 47
  @crate 18_389
  @crate_at {5619.9, -1013.35, -2449.97}
  # XAS Forward Camp, in Gale Canyon (937), the challenge's area.
  @camp 943
  @zones [943, 937, 126]

  # The two factions' "Doing Things The Hard Way" (Central Whitevale): the world has the Exile Pathfinder
  # (67573) who starts 981, not the Dominion one (67572) of 979.
  @exile_climb 981
  @dominion_climb 979

  # Exploding Icetails (Whitevale), at its indicator (WorldLocation2 31372): its launchers are the Exiles'.
  @icetails 182
  @icetails_at {5457.37, -959.26, -455.17}
  @icetails_zones [1650, 1345, 137]

  test "the units that start a challenge are those the client offers before it runs" do
    assert Challenge.starters(@supply_run) == [@crate]
    # Exploding Icetails: the Razortail Rocket Launcher.
    assert Challenge.starters(182) == [21_162]
    assert Challenge.starters(@exile_climb) == [67_573]
    # The race Resonance Runner: its Sonic Resonance Device.
    assert Challenge.starters(1079) == [56_511]

    assert Challenge.starters(@dominion_climb) == []

    # Offered while the challenge is still locked: the torch of Falkrin War Banners, the Collegium Creature
    # Catcher of Experiment Escapees.
    assert Challenge.starters(309) == [25_649]
    assert Challenge.starters(703) == [40_682]
    # Shipside Delivery: its rows do not say what counts.
    assert Challenge.starters(958) == []
  end

  test "walking up to the crate does not start Supply Run, using it does" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @supply_run, 0)

    s = walk_in(s, @crate_at, @zones, now)
    refute Challenge.active?(s, @supply_run)

    {s, out} = Challenge.event(s, {:activate, @crate, []}, now, ctx(@crate_at, @zones))
    assert %{count: 0} = s.active[@supply_run]

    assert Enum.any?(
             out,
             &match?({:send, %{result: :activate, challenge_id: @supply_run}}, &1)
           )

    # Used again, it does not start over.
    assert {^s, _} =
             Challenge.event(s, {:activate, @crate, []}, now + 1_000, ctx(@crate_at, @zones))
  end

  test "outside its area or on cooldown the crate starts nothing" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @supply_run, 0)
    use = {:activate, @crate, []}

    assert {%{active: active}, _} = Challenge.event(s, use, now, ctx(@crate_at, [3030]))
    assert active == %{}

    cooled = put_in(s.records[@supply_run].cooldown_until, now + 60_000)
    assert {%{active: active}, _} = Challenge.event(cooled, use, now, ctx(@crate_at, @zones))
    assert active == %{}
  end

  test "a use that starts nothing tells the client why" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @supply_run, 0)

    # Outside the area: AreaRestriction, the client's own text for it.
    {s, out} = Challenge.event(s, {:activate, @crate, []}, now, ctx(@crate_at, [3030]))
    assert s.active == %{}
    assert results(out) == [{@supply_run, :area_restriction, 0}]

    # In place of another challenge of its type: TypeAlreadyActive with the running one, which goes on.
    {s, _} = Challenge.unlock(%Challenge{}, @exile_climb, 0)
    {s, _} = Challenge.unlock(s, @dominion_climb, 0)
    {s, _} = Challenge.activate(s, @dominion_climb, now, %{force: true})
    climb = ctx({3674.84, -995.57, 213.18}, [1242, 143, 137])
    {s, out} = Challenge.event(s, {:activate, 67_573, []}, now + 1_000, climb)
    assert Map.keys(s.active) == [@dominion_climb]
    assert results(out) == [{@exile_climb, :type_already_active, @dominion_climb}]

    # While its own challenge runs, the use of a starter says nothing.
    {s, _} = Challenge.unlock(%Challenge{}, @supply_run, 0)
    {s, _} = Challenge.event(s, {:activate, @crate, []}, now, ctx(@crate_at, @zones))
    {_, out} = Challenge.event(s, {:activate, @crate, []}, now + 1_000, ctx(@crate_at, @zones))
    assert results(out) == []
  end

  test "a challenge whose unit the world lacks still starts at its start place" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @dominion_climb, 0)
    {s, _} = Challenge.unlock(s, @exile_climb, 0)

    # (WorldLocation2 48372 and 48373, the start places of the two.)
    s = walk_in(s, {3787.2, -993.72, 218.32}, [1242, 143, 137], now)
    assert Map.keys(s.active) == []
    s = walk_in(s, {3674.84, -995.57, 213.18}, [1242, 143, 137], now + 5_000)
    assert Map.keys(s.active) == [@dominion_climb]
  end

  test "a unit offered to one faction leaves the other its start place" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @icetails, 0)

    assert Challenge.starters(@icetails, 167) == [21_162]
    assert Challenge.starters(@icetails, 166) == []
    assert Challenge.starters(@supply_run, 166) == [@crate]

    refute s |> walk_in(@icetails_at, @icetails_zones, now, 167) |> Challenge.active?(@icetails)
    assert s |> walk_in(@icetails_at, @icetails_zones, now, 166) |> Challenge.active?(@icetails)

    ctx = Map.put(ctx(@icetails_at, @icetails_zones), :faction, 167)
    {used, _} = Challenge.event(s, {:activate, 21_162, []}, now, ctx)
    assert Challenge.active?(used, @icetails)
  end

  test "the client is told, once, when a cooldown runs out" do
    now = System.system_time(:millisecond)
    {s, _} = Challenge.unlock(%Challenge{}, @supply_run, 0)
    s = put_in(s.records[@supply_run].cooldown_until, now + 1_000)

    assert {^s, []} = Challenge.cooldowns_over(s, now)

    assert {s, [{:send, %ServerChallengeUpdate{challenges: [entry]}}]} =
             Challenge.cooldowns_over(s, now + 1_000)

    assert %{id: @supply_run, on_cooldown: false, activated: false, current_tier: 0} = entry
    assert {^s, []} = Challenge.cooldowns_over(s, now + 2_000)
  end

  test "in Galeras: the crate at the camp starts Supply Run, and can again after the cooldown" do
    zone = start_zone(world_id: 51, instance_id: 860_000 + System.unique_integer([:positive]))

    assert [%{entity: %{guid: crate, position: {x, y, z}}}] =
             creatures_of(zone, @crate, @crate_at)

    # Beside the crate from the start: standing there is no walk in, so only the use can start it.
    guid =
      enter(zone, connection(),
        position: {x + 2.0, y, z},
        character: [level: 22, faction_id: 167, world_zone_id: @camp]
      )

    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, guid).records[@supply_run]) end,
             3_000
           )

    Instance.activate_unit(zone, guid, crate, :cast)

    assert eventually(fn -> Challenge.active?(challenges(zone, guid), @supply_run) end, 6_000),
           "using the Supply Crate did not start Supply Run"

    # On cooldown until a moment from now: the zone's tick tells the client when it is over.
    collect_packets(300)

    :sys.replace_state(via(zone), fn state ->
      update_in(state.player_challenges[guid].challenges, fn s ->
        s = Challenge.drop_active(s)
        put_in(s.records[@supply_run].cooldown_until, System.system_time(:millisecond) + 500)
      end)
    end)

    assert_receive {:sent, :server_challenge_update, _, :ok}, 5_000
    assert challenges(zone, guid).records[@supply_run].cooldown_until == nil
  end

  # -- helpers --------------------------------------------------------------------------------

  defp results(out),
    do: for({:send, %ServerChallengeResult{} = r} <- out, do: {r.challenge_id, r.result, r.data})

  defp ctx(position, zones), do: %{position: position, zones: zones, world_id: 51}

  # Two checks: 100 m away, then there.
  defp walk_in(s, {x, y, z} = to, zones, now, faction \\ nil) do
    {s, _} = Challenge.arrived(s, now, Map.put(ctx({x, y, z + 100.0}, zones), :faction, faction))
    {s, _} = Challenge.arrived(s, now + 1_000, Map.put(ctx(to, zones), :faction, faction))
    s
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges
  defp via({world, instance}), do: Instance.via_tuple(world, instance)
end
