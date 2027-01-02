defmodule BezgelorWorld.Matching.RotationBonusZoneTest do
  @moduledoc """
  The "Bonus Rewards" line the group finder's own end of a run pays (`BezgelorWorld.Rewards.Rotations.claim_content_behind/5`),
  in a real zone and with the claims in the database (GitHub #4333): a random normal dungeon's 1000 Violet Essence, once a
  day for each character. It was never paid.
  """
  use BezgelorDb.DataCase
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorDb.{AccountCurrencies, RewardRotationClaims, WriteBehind}
  alias BezgelorWorld.Matching.{Data, Manager, Match}
  alias BezgelorWorld.Rewards.Rotations
  alias BezgelorWorld.Scripts.StormtalonsLair

  # Stormtalon's Lair in the group finder, normal; its public event.
  @normal 10
  @event 145
  @violet 18
  @random_normal 46
  # MatchType of the veteran dungeons.
  @veteran_dungeon 10

  setup do
    on_exit(fn -> forget_matches() end)
  end

  defp forget_matches do
    :sys.replace_state(Manager, fn %{core: core} = state ->
      ids = for {id, %{test: true}} <- core.matches, do: id
      by_char = Map.reject(core.char_match, fn {_, id} -> id in ids end)
      %{state | core: %{core | matches: Map.drop(core.matches, ids), char_match: by_char}}
    end)
  end

  defp character(level \\ 50) do
    {account, character} = account_with_character(%{level: level})
    %{cid: character.id, account: account.id, level: level}
  end

  # The zone is the instance of a running match of `map_id` that `players` queued for.
  defp match(zone, map_id, players, opts \\ []) do
    forget_matches()
    random? = Keyword.get(opts, :random?, true)

    members =
      for p <- players,
          do: %{cid: p.cid, name: "P", level: p.level, class: 1, faction: 167, roles: 7}

    entry = %{members: members, random?: random?, prime_level: 0, leader: hd(players).cid}

    :sys.replace_state(Manager, fn %{core: core} = state ->
      match = Match.new(core, %{map_id: map_id}, [entry], 0)
      inside = Map.new(match.members, fn {cid, m} -> {cid, %{m | in_instance: true}} end)

      match =
        Map.merge(match, %{status: :in_progress, instance: zone, members: inside, test: true})

      core = Match.put(core, match)

      %{
        state
        | core: %{
            core
            | char_match: Enum.reduce(players, core.char_match, &Map.put(&2, &1.cid, match.id))
          }
      }
    end)
  end

  defp go_in(zone, p) do
    enter(zone, connection(),
      id: p.cid,
      health: 100_000_000,
      character: %{level: p.level, account_id: p.account}
    )
  end

  # A zone on the database connection of the test's own characters: `ScriptCase.start_zone/1` takes one of its own for
  # the test, and what the zone writes would then not be seen here.
  defp zone(opts \\ []) do
    zone = start_zone(opts)
    Ecto.Adapters.SQL.Sandbox.checkin(BezgelorDb.Repo)
    zone
  end

  # One run of the dungeon by `players`, from the queue to its end.
  defp run(players, opts \\ []) do
    zone = zone()
    Enum.each(players, &go_in(zone, &1))
    match(zone, Keyword.get(opts, :map, @normal), players, opts)
    Keyword.get(opts, :before_the_end, fn _zone -> :ok end).(zone)
    Manager.match_finished(zone, :success)
    settle(zone, players)
    assert Match.of_instance(Manager.state(), zone).status == :finished
    zone
  end

  defp settle({world, instance}, players) do
    :ok = Manager.sync()
    [{pid, _}] = Registry.lookup(BezgelorWorld.ZoneRegistry, {world, instance})
    :sys.get_state(pid)
    for p <- players, do: :ok = WriteBehind.flush(p.cid)
  end

  defp violet(p), do: AccountCurrencies.balance(p.account, @violet)

  defp claimed(p),
    do: for(c <- RewardRotationClaims.current(p.cid, DateTime.utc_now()), do: c.content_id)

  test "a random normal dungeon pays 1000 Violet Essence, and a second one the same day nothing" do
    p = character()
    run([p])
    assert violet(p) == 1_000
    assert claimed(p) == [@random_normal]

    # The player is told: the balance, and the line of the window as done.
    assert_receive {:sent, :server_account_currency_grant, _, _}, 2_000
    assert_receive {:sent, :server_reward_rotation_locked_add, _, _}, 2_000

    run([p])
    assert violet(p) == 1_000
  end

  test "the day is over at 10:00 UTC, and the next one pays again" do
    p = character()
    evening = ~U[2026-12-03 23:30:00Z]
    morning = ~U[2026-12-04 09:59:59Z]
    assert {:ok, [_ | _]} = Rotations.claim_content(p.cid, p.account, @random_normal, 50, evening)
    assert Rotations.claim_content(p.cid, p.account, @random_normal, 50, morning) == :none

    assert {:ok, [_ | _]} =
             Rotations.claim_content(
               p.cid,
               p.account,
               @random_normal,
               50,
               DateTime.add(morning, 1)
             )

    assert violet(p) == 2_000
  end

  test "each of a full group gets it once" do
    players = for _ <- 1..5, do: character()
    run(players)
    assert Enum.map(players, &violet/1) == List.duplicate(1_000, 5)
  end

  test "who left the group finder's match before the end gets nothing, nor who is not in the dungeon" do
    [stays, left, away] = players = for _ <- 1..3, do: character()

    run(players,
      before_the_end: fn zone ->
        :sys.replace_state(Manager, fn state ->
          {core, _effects} = Match.leave(state.core, left.cid, 0)
          %{state | core: core}
        end)

        Instance.leave(zone, player_guid(away.cid))
      end
    )

    assert Enum.map([stays, left, away], &violet/1) == [1_000, 0, 0]
  end

  test "only a random normal run at level 50 pays it" do
    chosen = character()
    run([chosen], random?: false)
    assert violet(chosen) == 0

    young = character(49)
    run([young])
    assert violet(young) == 0
    assert claimed(young) == []

    # The client's table has no line for a random veteran dungeon.
    veteran = character()
    assert [%{id: map, veteran?: true} | _] = Data.maps_for_match_type(@veteran_dungeon)
    run([veteran], map: map)
    assert violet(veteran) == 0
  end

  describe "in Stormtalon's Lair" do
    setup do
      zone =
        zone(
          scripts: [{:map, :all, StormtalonsLair, nil}],
          instance: %{kind: :dungeon, owner: nil, difficulty: 0, defeated: []}
        )

      assert eventually(fn -> public_events(zone)[@event] end, 3_000)
      p = character()
      go_in(zone, p)

      # The event pays who takes part in it: a player who walked in joins it at the zone's next look.
      assert eventually(fn -> public_events(zone)[@event].members == 1 end, 3_000)
      %{zone: zone, p: p}
    end

    test "the end of its event pays the day's line beside the dungeon's own", %{zone: zone, p: p} do
      match(zone, @normal, [p])
      assert :ok = activity(zone, {:stop, @event, :success})

      assert eventually(
               fn -> Match.of_instance(Manager.state(), zone).status == :finished end,
               5_000
             )

      settle(zone, [p])
      assert @random_normal in claimed(p)
      assert script_errors(zone) == []
    end

    test "a dungeon entered on foot pays only its own", %{zone: zone, p: p} do
      assert :ok = activity(zone, {:stop, @event, :success})
      assert eventually(fn -> settle(zone, [p]) && claimed(p) != [] end, 5_000)
      refute @random_normal in claimed(p)
    end
  end
end
