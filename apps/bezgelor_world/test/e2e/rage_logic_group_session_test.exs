defmodule BezgelorWorld.E2E.RageLogicGroupSessionTest do
  @moduledoc """
  Rage Logic (shiphand expedition, world 1627, finder map 75, type 8) with five headless clients
  (level 27: Warrior, Medic, Esper, Stalker, Spellslinger): they group up, queue as a party, pass the
  role check and the ready check, are taken into the group's instance and play both of its public events:

    * event 213, the bridge of the Positron: the vehicle choice (objective 781) ends the event, the server
      starts event 214 and sends each client down to the asteroid (ChangeWorld into the same instance);
    * event 214, the assault on DU-23: the Ragebots (credit by kill), the three thrusters, the walk to the
      factory door, the Overseerbots (optional), the six machines, the defenders, the Rage Drillers (optional),
      the signal relay, the walk to the teleporter, which takes the group to the corridor before Axiom's
      control room (a second ChangeWorld), the walk into it and Axiom (killed);
    * the event ends in success with the optional objectives done: every client gets
      ServerPublicEventEnd, ServerExperienceGained and MatchFinished; five gold medals; no lockout.

  The clicks and counts (machines, thrusters, defenders) are advanced through the GM interface, as in the
  zone test (`shiphand/rage_logic_test.exs`); Axiom and the Ragebots are killed by creature damage, not
  fought. The level gate: a level 26 character queueing for map 75 gets the finder's Level result (the game
  type admits 27 and up). The run by command is the same walk (`!instance enter 1627`).
  """
  use BezgelorDb.DataCase

  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [move: 2, until: 2]

  @moduletag timeout: 900_000

  @world 1627
  @map 75
  @lobby 213
  @event 214
  @axiom 32_326

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_rage_logic_group_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_rage_logic_group_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_rage_logic_group_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: GroupRun.players("Rage", 27)}
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp status(zone, event, id, wanted),
    do:
      until(
        fn -> GroupRun.objective_status(zone, event, id) == wanted end,
        "objective #{id} of #{event} #{wanted}: #{inspect(GroupRun.objective_status(zone, event, id))}"
      )

  defp advance(zone, event, id, n \\ 1),
    do: assert(:ok = Instance.activity(zone, {:advance, event, id, n}))

  defp count(zone, id), do: length(GroupRun.alive(zone, id))

  defp wait_count(zone, id, n),
    do: until(fn -> count(zone, id) == n end, "#{n} of creature #{id}, have #{count(zone, id)}")

  defp kill_all(zone, killer, ids),
    do: for(c <- GroupRun.alive(zone, ids), do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000))

  defp gather(clients, place), do: Enum.map(clients, &move(&1, wl(place)))

  # Every client is sent through ChangeWorld into the same instance by the script and loads again; the five are
  # members of the event once more before anything is advanced (a member still loading would miss the end).
  defp teleported(clients, zone) do
    clients =
      for c <- clients do
        {c, @world} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    until(fn -> GroupRun.public_event(zone, @event).members == 5 end, "the five in event #{@event}")

    # The move into the same instance gives each its normal health back (the zone loads it again); raised once more, as
    # `GroupRun.instance_zone/3` did, so the Ragebots' swings cannot kill a member who must then stand in the factory
    # door's trigger volume (objective 786 counts the members inside; a dead one left it unfinished now and then).
    for p <- Process.get(:rage_players),
        do: :ok = Instance.update_entity(zone, BezgelorCore.EntityId.player(p.character.id), &%{&1 | health: 50_000_000, max_health: 50_000_000})

    clients
  end

  # A change of world gives the player's unit its other id.
  defp same_player(guid), do: guid |> BezgelorCore.EntityId.character_id() |> BezgelorCore.EntityId.player()

  defp play(zone, clients, killer) do
    # The Positron: event 213, one objective, the vehicle choice.
    status(zone, @lobby, 781, :active)
    assert GroupRun.public_event(zone, @event) == nil
    advance(zone, @lobby, 781)
    status(zone, @event, 783, :active)
    clients = teleported(clients, zone)
    killer = same_player(killer)

    # The asteroid: the Ragebots, the thrusters and the scanners from the start.
    for id <- [783, 784, 1493, 4704], do: assert(GroupRun.objective_status(zone, @event, id) == :active)
    wait_count(zone, 43_827, 6)
    wait_count(zone, 32_365, 3)
    swarmer = hd(GroupRun.wait_alive(zone, 32_302))
    Instance.damage_creature(zone, swarmer.entity.guid, killer, 100_000_000)
    until(fn -> GroupRun.public_event(zone, @event).objective_states |> Enum.any?(&(&1.id == 783 and &1.count >= 1)) end, "a kill is credit")

    kill_all(zone, killer, [43_827])
    status(zone, @event, 1493, :succeeded)

    # The Overseerbots come when the Ragebots are done.
    advance(zone, @event, 783, 50)
    status(zone, @event, 783, :succeeded)
    status(zone, @event, 1499, :active)
    wait_count(zone, 44_232, 3)
    kill_all(zone, killer, [44_232])
    status(zone, @event, 1499, :succeeded)

    # The three thrusters, then the walk to the factory's door (phase 2 comes in when 786 opens).
    status(zone, @event, 784, :active)
    advance(zone, @event, 784, 3)
    status(zone, @event, 786, :active)
    wait_count(zone, 32_420, 1)
    wait_count(zone, 44_528, 2)
    clients = gather(clients, 36_417)
    status(zone, @event, 786, :succeeded)

    # The factory: six machines, twenty defenders; the Drillers hacked.
    for id <- [787, 789, 1496], do: status(zone, @event, id, :active)
    advance(zone, @event, 787, 6)
    advance(zone, @event, 789, 20)
    advance(zone, @event, 1496, 3)
    for id <- [787, 789, 1496], do: status(zone, @event, id, :succeeded)

    # The signal relay, the teleporter: the group is taken to Axiom's control room (phase 3).
    advance(zone, @event, 1529)
    status(zone, @event, 790, :active)
    clients = gather(clients, 24_994)
    status(zone, @event, 790, :succeeded)
    clients = teleported(clients, zone)
    killer = same_player(killer)
    wait_count(zone, 32_326, 1)
    clients = gather(clients, 51_033)
    status(zone, @event, 5107, :succeeded)
    # Axiom's entrance is skipped (and the arrival, for a client still in it); then he may fight.
    clients = for c <- clients, do: c |> TestClient.send_packet(:client_cinematic_state, <<3, 0>>) |> TestClient.send_packet(:client_cinematic_state, <<3, 0>>)

    # Axiom: the five walk up to it (a kill's loot is for the party members within reach of the corpse), and the leader
    # selects it and brings it down with the GM damage command.
    status(zone, @event, 791, :active)
    [axiom] = GroupRun.wait_alive(zone, [@axiom])
    until(fn -> match?(%{passive: false}, Instance.get_creature(zone, axiom.entity.guid).script_flags) end, "Axiom's entrance seen by all")
    {levels, gold} = GroupRun.levels_and_gold(zone, Process.get(:rage_players))
    final = %{guid: axiom.entity.guid, level: axiom.entity.level, levels: levels, gold: gold}
    {ax, ay, az} = axiom.entity.position
    [leader | members] = Enum.map(clients, &move(&1, {ax + 4.0, ay, az}))
    leader = GroupRun.damage(leader, axiom.entity.guid, 100)
    {[leader | members], final}
  end

  defp run(ctx, enter) do
    Process.put(:rage_players, ctx.players)
    {leader, members} = GroupRun.logged_in_group(ctx.port, ctx.players)
    clients = enter.([leader | members])
    zone = GroupRun.instance_zone(@world, ctx.players, @lobby)
    killer = BezgelorCore.EntityId.player(hd(ctx.players).character.id)
    {clients, final} = play(zone, clients, killer)
    {zone, clients, final}
  end

  defp assert_gold(zone) do
    assert %{status: :success} = GroupRun.public_event(zone, @event)
    assert Enum.all?(Map.values(GroupRun.public_event(zone, @event).medals), &(&1 == 3)), "gold for all five"
  end

  test "a group of five of mixed classes queues for Rage Logic as a party, is matched into it and plays it to Axiom",
       ctx do
    {zone, clients, _final} = run(ctx, &GroupRun.enter_by_finder(&1, ctx.players, 8, @map, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players, finder: true)
    assert_gold(zone)

    clients = GroupRun.leave_by_finder(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "five clients group up, enter Rage Logic by command and play it to Axiom", ctx do
    # A fixed loot seed (test builds only) and the live quest store: Axiom's drops, the rolls and the event's gear are the
    # same in every run, and the event's credits are written where the loot's are.
    GroupRun.loot_seed!(20_261_112)
    GroupRun.db_store!()
    {zone, clients, final} = run(ctx, &GroupRun.enter_by_command(&1, @world))
    clients = GroupRun.assert_paid(zone, @event, clients, ctx.players)
    assert_gold(zone)

    # The rewards: the event's credits and gear for the gold medal, then Axiom's own loot, rolled for and taken.
    medals = GroupRun.public_event(zone, @event).medals
    {clients, paid} = GroupRun.assert_event_reward(clients, ctx.players, @event, medals, final.levels, final.gold)
    {clients, _loot} = GroupRun.take_boss_loot(clients, ctx.players, final.guid, @axiom, final.level, paid)

    clients = GroupRun.leave_by_command(clients)
    Enum.each(clients, &TestClient.close/1)
  end

  test "a level 26 character is refused the finder's Rage Logic (the expedition is for 27 and up)", ctx do
    low = GroupRun.player("Lowrage", 9, 1, 26)
    client = GroupRun.enter(ctx.port, low)
    {client, result} = GroupRun.queue_result(client, 8, @map)
    assert result == BezgelorWorld.Matching.Result.code(:level)

    assert BezgelorWorld.Matching.Core.queued_types(BezgelorWorld.Matching.Manager.state(), low.character.id) == []

    TestClient.close(client)
  end
end
