defmodule BezgelorWorld.E2E.KelVorethGroupSessionTest do
  @moduledoc """
  The Ruins of Kel Voreth with five headless clients (level 25: Warrior, Medic, Esper, Stalker,
  Spellslinger): they log in, group up, enter the group's instance of world 1336 and clear it, once
  by `!instance enter` and once through the group finder (matching map 11, type 1 dungeon, one tank,
  one healer, three damage dealers):

    * the three packs of the Blood Pit fall (objective 445; the cages stand in the pit from the start), Grond
      arrives, is pulled (phase 1) and dies through his frenzy (objective 444, the Act 2 gate);
    * the optional Darkwitch Gurka, Slavemaster Drokk (the door behind the group, the forcefield after
      him) and Forgemaster Trogun (invulnerable through the Exanite Weapon cast) fall;
    * Trogun's death completes public event 161: every client gets ServerPublicEventEnd and
      ServerExperienceGained, the event holds a medal for each of the five, no lockout is saved, and
      a run from the finder ends with MatchFinished and the Leave button.

  The bosses are brought down with the GM damage command on the selected unit, the packs with creature
  damage; the abilities are fought only by the zone tests (`script/kel_voreth_test.exs`). The level
  gate: a level 24 character queueing for map 11 gets the finder's Level result.
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [damage: 3, move: 2, until: 2, until: 3, wait_alive: 2, wait_alive: 3]

  @moduletag timeout: 900_000

  @world 1336
  @map 11
  @event 161
  @grond 32_534
  @gurka 33_049
  @drokk 32_536
  @trogun 32_531
  @gladiator 51_068
  @necromancer 50_991
  @cage 54_294
  @gurka_at {718.45, -858.71, 719.6}
  @drokk_at {596.36, -882.84, 976.53}
  @trogun_at {-24.77, -736.46, 990.32}

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_kv_group_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_kv_group_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_kv_group_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: GroupRun.players("Kel", 25)}
  end

  defp state_of(zone, guid, name) do
    id = Enum.find(Instance.scripts(zone, :list), &(&1.owner == guid and &1.name =~ name)).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  # Walk the group to a point (ClientEntityCommand), the leader first.
  defp walk(clients, {x, y, z}), do: Enum.map(clients, &move(&1, {x + 6.0, y, z}))

  defp creatures_near(zone, id, at),
    do:
      zone
      |> Instance.creatures_in_range(at, 400.0, true)
      |> Enum.filter(&(&1.entity.creature_id == id))

  # The whole run, from the instance start to Trogun's death.
  defp clear(zone, [leader | members]) do
    killer = BezgelorCore.EntityId.player(hd(Process.get(:kv_ids)))

    assert GroupRun.until(
             fn -> GroupRun.objective_status(zone, @event, 1695) == :active end,
             "the briefing open"
           )

    # -- the Blood Pit: three packs, then Grond.
    packs = wait_alive(zone, [@gladiator, @necromancer], 3)
    for c <- packs, do: Instance.damage_creature(zone, c.entity.guid, killer, 1_000_000_000)
    until(fn -> GroupRun.objective_status(zone, @event, 445) == :succeeded end, "objective 445")

    [grond] = wait_alive(zone, [@grond])
    grond_guid = grond.entity.guid
    # (he waited behind his gate; now he walks into the arena and is a boss there)
    until(fn -> get_in(Instance.get_creature(zone, grond_guid), [:script_flags, :passive]) == false end, "Grond in the arena", 300)
    grond = Instance.get_creature(zone, grond_guid)
    clients = walk([leader | members], grond.entity.position)
    [leader | members] = clients
    leader = damage(leader, grond_guid, 5)
    until(fn -> state_of(zone, grond_guid, "Grond").phase == 1 end, "Grond's phase 1")

    cages = length(BezgelorWorld.Scripts.RuinsOfKelVoreth.cage_points())

    until(
      fn -> length(creatures_near(zone, @cage, grond.entity.position)) == cages end,
      "the Bone Cages"
    )

    leader = damage(leader, grond_guid, 60)
    until(fn -> state_of(zone, grond_guid, "Grond").phase == 2 end, "Grond's frenzy")
    leader = damage(leader, grond_guid, 100)
    until(fn -> GroupRun.objective_status(zone, @event, 444) == :succeeded end, "objective 444")

    # (the cages stand in the Blood Pit for the whole run)
    until(
      fn -> length(creatures_near(zone, @cage, grond.entity.position)) == cages end,
      "the cages still stand"
    )

    # -- Gurka (optional), Drokk.
    [leader | members] = walk([leader | members], @gurka_at)
    [gu] = wait_alive(zone, [@gurka])
    leader = damage(leader, gu.entity.guid, 100)
    until(fn -> alive(zone, @gurka) == [] end, "Gurka down")

    [leader | members] = walk([leader | members], @drokk_at)
    [dr] = wait_alive(zone, [@drokk])
    leader = damage(leader, dr.entity.guid, 100)
    until(fn -> alive(zone, @drokk) == [] end, "Drokk down")

    # -- the optional objectives the instance's creatures count toward (kills of the trash kits; the
    # Eldan Phase Monitors and the like are clicked): every creature the event credits is put down.
    credit = BezgelorWorld.PublicEvent.Definitions.get(@event).credit
    kill_ids = credit |> Map.values() |> Enum.flat_map(&Map.get(&1, :kill, [])) |> Enum.uniq()

    for c <- GroupRun.alive(zone, kill_ids),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 1_000_000_000)

    # ... and the objectives of units that are used (the War Supplies, the forges, the data storage) are advanced
    # to their counts, as the GM command `/c event advance` does. (Using the
    # units needs the players at each of them; the zone tests count that the instance spawns enough.)
    counts = BezgelorData.PublicEvents.template(@event).objectives |> Map.new(&{&1.id, &1.count})

    for {id, %{activate: [_ | _]}} <- credit,
        do: :ok = Instance.activity(zone, {:advance, @event, id, max(counts[id], 1)})

    # -- Trogun: invulnerable while the opening runs (Exanite Weapon, 17.6 s), then he can be killed.
    [leader | members] = walk([leader | members], @trogun_at)
    [tr] = wait_alive(zone, [@trogun])
    trogun_guid = tr.entity.guid
    leader = damage(leader, trogun_guid, 5)
    until(fn -> state_of(zone, trogun_guid, "Trogun").phase >= 1 end, "Trogun woken")

    Enum.find_value(1..300, fn _ ->
      state_of(zone, trogun_guid, "Trogun").phase >= 2 || (Process.sleep(100) && nil)
    end) || flunk("Trogun's opening did not end")

    {levels, gold} = GroupRun.levels_and_gold(zone, Process.get(:kv_players))
    final = %{guid: trogun_guid, level: tr.entity.level, levels: levels, gold: gold}
    leader = damage(leader, trogun_guid, 100)

    # (the opening's Rock Show throws whoever stands in its circle 20 m away from the forge, twice for a group at
    # @trogun_at: the group walks back to the body, as players do to loot it; an item is taken within 30 m of it)
    at =
      case Instance.get_creature(zone, trogun_guid) do
        %{entity: %{position: position}} -> position
        _ -> @trogun_at
      end

    [leader | members] = walk([leader | members], at)

    {[leader | members], final}
  end

  defp alive(zone, id), do: GroupRun.alive(zone, id)

  # The medal by points: bosses, every optional objective the sweep reached, the 40-minute timer bonus (3202) and the
  # challenges still held at the end. Silver at least (6750); the tier is the points against the thresholds.
  # (Before the map script advanced the bonus ahead of Trogun's objective, which ends the event by itself, the bonus
  # was lost: bronze.)
  defp assert_medal(zone) do
    assert GroupRun.objective_status(zone, @event, 3202) == :succeeded, "the timer bonus"
    assert GroupRun.objective_status(zone, @event, 449) == :succeeded

    # (on normal: 447 and 448 are veteran's objectives, though their creatures stand; a community tester's report of retail)
    for id <- [450, 451, 453, 456, 461],
        do: assert(GroupRun.objective_status(zone, @event, id) == :succeeded, "optional objective #{id}")

    for id <- [447, 448], do: assert(GroupRun.objective_status(zone, @event, id) == :inactive, "veteran objective #{id}")

    event = GroupRun.public_event(zone, @event)
    points = event.medal_points
    [_bronze, silver, gold] = event.thresholds
    expected =
      cond do
        points >= gold -> 3
        points >= silver -> 2
        true -> 1
      end

    # (gold can always be had: a community tester, retail; on normal the thresholds leave out 447 and 448)
    assert event.thresholds == [3500, 6000, 7600]
    assert expected >= 2, "silver at least: #{points} points"

    assert Enum.all?(Map.values(event.medals), &(&1 == expected)),
           "medal #{expected} for all five: #{inspect(GroupRun.public_event(zone, @event).medals)}"
  end

  defp run(ctx, enter) do
    Process.put(:kv_ids, Enum.map(ctx.players, & &1.character.id))
    Process.put(:kv_players, ctx.players)
    {leader, members} = GroupRun.logged_in_group(ctx.port, ctx.players)
    clients = enter.([leader | members])
    zone = GroupRun.instance_zone(@world, ctx.players, @event)
    {clients, final} = clear(zone, clients)
    {zone, clients, final}
  end

  test "five clients group up, enter the Ruins of Kel Voreth by command and clear it", ctx do
    # A fixed loot seed (test builds only) and the live quest store: Trogun's drops, the rolls and the event's gear are the
    # same in every run, and the event's credits are written where the loot's are.
    GroupRun.loot_seed!(20_261_111)
    GroupRun.db_store!()
    {zone, clients, final} = run(ctx, &GroupRun.enter_by_command(&1, @world))
    assert_medal(zone)
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players)

    # The rewards: the event's credits and gear for the medal, then Trogun's own loot, rolled for and taken.
    medals = GroupRun.public_event(zone, @event).medals

    {clients, paid} =
      GroupRun.assert_event_reward(clients, ctx.players, @event, medals, final.levels, final.gold)

    {clients, _loot} =
      GroupRun.take_boss_loot(clients, ctx.players, final.guid, @trogun, final.level, paid)

    {:ok, s} =
      Instance.scripts(
        zone,
        {:state, Enum.find(Instance.scripts(zone, :list), &(&1.name == "RuinsOfKelVoreth")).id}
      )

    assert s.complete and s.deaths == 0

    clients = GroupRun.leave_by_command(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "a group of five of mixed classes queues for the Ruins of Kel Voreth as a party, is matched into it and clears it",
       ctx do
    {zone, clients, _final} =
      run(ctx, fn clients ->
        GroupRun.enter_by_finder(clients, ctx.players, 1, @map, @world)
      end)

    assert_medal(zone)
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players, finder: true)
    clients = GroupRun.leave_by_finder(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "a level 24 character is refused the finder's Ruins of Kel Voreth (the dungeon is for 25 and up)",
       ctx do
    low = GroupRun.player("Lowkel", 9, 1, 24)
    client = GroupRun.enter(ctx.port, low)
    {client, result} = GroupRun.queue_result(client, 1, @map)
    assert result == BezgelorWorld.Matching.Result.code(:level)

    assert BezgelorWorld.Matching.Core.queued_types(
             BezgelorWorld.Matching.Manager.state(),
             low.character.id
           ) == []

    TestClient.close(client)
  end
end
