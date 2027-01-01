defmodule BezgelorWorld.E2E.BossAbilities2530SessionTest do
  @moduledoc """
  The bosses of Rage Logic (world 1627) and the Siege of Tempest Refuge (world 1233) fight a group of five
  clients over the wire (Warrior, Medic, Esper, Stalker, Spellslinger; level 27 and 30): the group stands at
  each boss, one client pulls it, and every client's packets are read while the boss runs its rotation at the
  data's own timings. Each client must see the boss start its abilities (ServerSpellStart), their damage land
  on the group (ServerCombatLog) and the units the mechanics bring (ServerEntityCreate).

  The clients do not fight back: the group's health is raised, and the steps of the events before a boss are
  advanced as the `*_group_session_test.exs` runs advance them. The kits are guesses for these bosses (the
  instance data labels each ability); what is checked is that the server casts what the data says, when it
  says, over the wire. See `docs/design/boss-abilities-wire.md`.
  """
  # (not DataCase: a boss run outlasts the sandbox's default ownership timeout of two minutes)
  use ExUnit.Case, async: false

  alias BezgelorWorld.{BossWire, GroupRun, Instances, TestClient}
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [damage: 3, until: 2, until: 3, wait_alive: 2]

  @moduletag :database
  @moduletag timeout: 900_000

  @hazard 56_572

  @rage 1627
  @lobby 213
  @assault 214
  @axiom 32_326

  @siege 1233
  @siege_event 173

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_boss_25_30_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_boss_25_30_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_boss_25_30_listener)}
  end

  setup do
    owner =
      Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo,
        shared: true,
        ownership_timeout: 900_000
      )

    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.delete_env(:bezgelor_world, :siege_rounds)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  defp kill(zone, killer, ids),
    do:
      for(
        c <- GroupRun.alive(zone, ids),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)
      )

  defp advance(zone, event, id, n \\ 1),
    do: assert(:ok = Instance.activity(zone, {:advance, event, id, n}))

  defp status(zone, event, id, wanted, tries \\ 100),
    do:
      until(
        fn -> GroupRun.objective_status(zone, event, id) == wanted end,
        "objective #{id} of #{event} #{wanted}: #{inspect(GroupRun.objective_status(zone, event, id))}",
        tries
      )

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp count(zone, id), do: length(GroupRun.alive(zone, id))

  defp wait_count(zone, id, n),
    do: until(fn -> count(zone, id) == n end, "#{n} of creature #{id}, have #{count(zone, id)}")

  # Every client is sent through ChangeWorld into the same instance by the script and loads again.
  defp teleported(clients, zone) do
    clients =
      for c <- clients do
        {c, @rage} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    until(
      fn -> GroupRun.public_event(zone, @assault).members == 5 end,
      "the five in event #{@assault}"
    )

    clients
  end

  # A boss whose kit has abilities cast by the boss (`direct`) and by a unit it puts on a player (`hazard`): the group
  # stands at it, one client pulls it, every client is read until it has seen them all (or `max_ms`).
  defp fight(clients, guid, position, direct, hazard, max_ms) do
    done? = fn per ->
      Enum.all?(
        per,
        &(direct -- BossWire.cast_ids(&1, guid) == [] and hazard -- BossWire.cast_ids(&1) == [])
      )
    end

    [leader | members] = BossWire.gather(clients, position, 5.0)
    leader = damage(leader, guid, 1)
    {clients, seen} = BossWire.watch([leader | members], max_ms, done?)
    {clients, more} = BossWire.watch(clients, 4_000)
    {clients, Enum.zip_with(seen, more, &(&1 ++ &2))}
  end

  # -- Rage Logic ----------------------------------------------------------------------------------------------------------------

  test "Rage Logic: Axiom casts its kit at a group of five clients", ctx do
    players = GroupRun.players("Ragew", 27)
    {leader, members} = GroupRun.logged_in_group(ctx.port, players)
    clients = GroupRun.enter_by_command([leader | members], @rage)
    zone = GroupRun.instance_zone(@rage, players, @lobby)

    # The way to Axiom's control room, as `rage_logic_group_session_test.exs` takes it.
    status(zone, @lobby, 781, :active)
    advance(zone, @lobby, 781)
    status(zone, @assault, 783, :active)
    clients = teleported(clients, zone)
    killer = hd(BossWire.guids(players))
    advance(zone, @assault, 783, 50)
    status(zone, @assault, 783, :succeeded)
    status(zone, @assault, 784, :active)
    advance(zone, @assault, 784, 3)
    status(zone, @assault, 786, :active)
    clients = Enum.map(clients, &GroupRun.move(&1, wl(36_417)))
    status(zone, @assault, 786, :succeeded)
    for id <- [787, 789], do: status(zone, @assault, id, :active)
    advance(zone, @assault, 787, 6)
    advance(zone, @assault, 789, 20)
    for id <- [787, 789], do: status(zone, @assault, id, :succeeded)
    advance(zone, @assault, 1529)
    status(zone, @assault, 790, :active)
    clients = Enum.map(clients, &GroupRun.move(&1, wl(24_994)))
    status(zone, @assault, 790, :succeeded)
    clients = teleported(clients, zone)
    group = BossWire.guids(players)
    killer = hd(group)
    wait_count(zone, @axiom, 1)
    clients = Enum.map(clients, &GroupRun.move(&1, wl(51_033)))
    status(zone, @assault, 5107, :succeeded)
    # Axiom's entrance is skipped (and the arrival, for a client still in it); then he may fight.
    clients = for c <- clients, do: c |> TestClient.send_packet(:client_cinematic_state, <<3, 0>>) |> TestClient.send_packet(:client_cinematic_state, <<3, 0>>)

    # -- Axiom: Exterminate (5 s) and Missile Swarm (9.5 s), each cast by a unit (56572) put on a player, and
    # Liquefy (14 s) from Axiom himself.
    [axiom] = wait_alive(zone, [@axiom])
    until(fn -> match?(%{passive: false}, Instance.get_creature(zone, axiom.entity.guid).script_flags) end, "Axiom's entrance seen by all")
    a = axiom.entity.guid
    {clients, seen} = fight(clients, a, axiom.entity.position, [66_400], [38_727, 38_625], 30_000)
    BossWire.assert_cast(seen, a, [66_400], "Liquefy")
    BossWire.assert_cast(seen, :any, [38_727, 38_625], "Exterminate and Missile Swarm")
    BossWire.assert_created(seen, [@hazard], "the units of Exterminate and Missile Swarm")
    BossWire.assert_hurt(seen, a, group, "Axiom", BossWire.autos(@axiom))

    kill(zone, killer, [@axiom])

    until(
      fn -> match?(%{status: :success}, GroupRun.public_event(zone, @assault)) end,
      "event 214",
      300
    )

    Enum.each(clients, &TestClient.close/1)
  end

  # -- the Siege of Tempest Refuge -----------------------------------------------------------------------------------------------

  # The kits of the bosses of the divisions the run is fixed to (Exile defenders: the Dominion attacks).
  # Advanced Warbot (Cybernetics Corps, 57): Rock 'Em Sock 'Em (7 s); Exterminate (5 s) and Missile Swarm (11 s)
  # from units on players. Bomb Threat (52989, "Galeras Adventure Veteran") is the veteran mode's only.
  @warbot {22_244, [38_749], [38_573, 38_625]}

  test "the Siege of Tempest Refuge: the Advanced Warbot and the A-team cast their kits at a group of five clients",
       ctx do
    adv = BezgelorData.Instances.for_world(@siege)["adventure"]
    spec = adv["sides"]["dominion"]
    defenders = spec["defenders"]
    grunt = hd(adv["troops"]["grunts"][defenders])
    rally = adv["troops"]["rally"][defenders]
    ateam = adv["ateam"]["ids"]["dominion"]

    # Round one the Cybernetics Corps (57), round two the Jaeger Guard (65): the A-team.
    Application.put_env(:bezgelor_world, :siege_rounds, [57, 65, 58, 59, 60])

    players = GroupRun.players("Siegew", 30, 167)
    {leader, members} = GroupRun.logged_in_group(ctx.port, players)
    clients = GroupRun.enter_by_command([leader | members], @siege)
    group = BossWire.guids(players)
    killer = hd(group)
    zone = GroupRun.instance_zone(@siege, players, @siege_event)

    # Position Your Troops: each client activates a Grunt, then a flag.
    until(fn -> GroupRun.public_event(zone, 204) end, "Position Your Troops")

    until(
      fn -> count(zone, grunt) == 5 and count(zone, rally) == 3 end,
      "five Grunts and three flags"
    )

    flags = zone |> GroupRun.alive(rally) |> Enum.sort_by(& &1.entity.guid)
    grunts = zone |> GroupRun.alive(grunt) |> Enum.sort_by(& &1.entity.guid)

    clients =
      for {{c, g}, i} <- Enum.with_index(Enum.zip(clients, grunts)) do
        c |> activate(g.entity.guid) |> activate(Enum.at(flags, rem(i, 3)).entity.guid)
      end

    until(fn -> siege_state(zone).current == 57 end, "round one begins", 200)

    # -- Round one: the waves put down, then the Advanced Warbot.
    {boss_ids, clients} = to_boss(zone, killer, 57, clients)
    {id, direct, hazard} = @warbot
    assert id in boss_ids
    [warbot] = wait_alive(zone, [id])
    w = warbot.entity.guid
    {clients, seen} = fight(clients, w, warbot.entity.position, direct, hazard, 30_000)
    BossWire.assert_cast(seen, w, direct, "the Advanced Warbot")
    refute 52_989 in BossWire.cast_ids(hd(seen), w), "Bomb Threat is the veteran mode's"
    BossWire.assert_cast(seen, :any, hazard, "the Advanced Warbot's units")
    BossWire.assert_created(seen, [@hazard], "Exterminate and Missile Swarm's units")
    BossWire.assert_hurt(seen, w, group, "the Advanced Warbot", BossWire.autos(id))
    kill(zone, killer, boss_ids)
    until(fn -> siege_state(zone).rounds_done == 1 end, "round one done", 300)

    # The regroup: each client activates a Grunt.
    status(zone, 78, 173, :active, 200)
    until(fn -> count(zone, grunt) == 5 end, "five Grunts for the regroup", 200)

    clients =
      for {c, g} <- Enum.zip(clients, GroupRun.alive(zone, grunt)), do: activate(c, g.entity.guid)

    until(fn -> siege_state(zone).current == 65 end, "round two begins", 300)

    # -- Round two: the A-team, four lieutenants at once. Each casts its kit's first ability: the Medic's
    # Tossing out the Heals, the Brute's Pity Punt, the Frost's Ice Storm (a unit on a player), the Reaper's
    # One on the House (a unit on a player). When one falls the others rage (Enraged In Memoriam, 52873).
    {boss_ids, clients} = to_boss(zone, killer, 65, clients)
    assert Enum.sort(boss_ids) == Enum.sort(ateam), "the A-team: #{inspect(boss_ids)}"
    lieutenants = for id <- ateam, [c] = wait_alive(zone, [id]), do: c
    {x, y, z} = hd(lieutenants).entity.position
    [leader | members] = BossWire.gather(clients, {x, y, z}, 5.0)
    leader = Enum.reduce(lieutenants, leader, fn c, l -> damage(l, c.entity.guid, 1) end)
    by_id = Map.new(lieutenants, &{&1.entity.creature_id, &1.entity.guid})

    direct = [{22_172, 29_377}, {22_173, 29_361}]
    from_units = [44_449, 29_408]

    done? = fn per ->
      Enum.all?(per, fn packets ->
        Enum.all?(direct, fn {id, s} -> s in BossWire.cast_ids(packets, by_id[id]) end) and
          from_units -- BossWire.cast_ids(packets) == []
      end)
    end

    {clients, seen} = BossWire.watch([leader | members], 30_000, done?)
    for {id, s} <- direct, do: BossWire.assert_cast(seen, by_id[id], [s], "lieutenant #{id}")
    BossWire.assert_cast(seen, :any, from_units, "the Frost's and the Reaper's units")
    BossWire.assert_hurt(seen, Map.values(by_id), group, "the A-team")

    [first | rest] = lieutenants
    Instance.damage_creature(zone, first.entity.guid, killer, 100_000_000)

    assert until(
             fn ->
               Enum.all?(rest, fn c ->
                 auras =
                   (Instance.get_creature(zone, c.entity.guid) || %{}) |> Map.get(:auras, %{})

                 Enum.any?(auras, fn {_k, a} -> a[:spell4_id] == adv["ateam"]["in_memoriam"] end)
               end)
             end,
             "the others rage"
           )

    # Each client sees the rage go on each of the three (its ServerSpellStart, cast by the lieutenant on itself).
    {clients, seen} = BossWire.watch(clients, 2_000)

    for c <- rest,
        do:
          BossWire.assert_cast(
            seen,
            c.entity.guid,
            [adv["ateam"]["in_memoriam"]],
            "Enraged In Memoriam"
          )

    kill(zone, killer, ateam)
    until(fn -> siege_state(zone).rounds_done == 2 end, "round two done", 300)
    Enum.each(clients, &TestClient.close/1)
  end

  defp activate(client, guid) do
    client = TestClient.send_packet(client, :client_activate_unit, <<guid::little-32>>)
    Process.sleep(300)
    client
  end

  defp siege_state(zone) do
    id = Enum.find(Instance.scripts(zone, :list), &(&1.name == "SiegeOfTempestRefuge")).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  # A division played step by step up to its boss: the waves killed, the timed windows advanced. Returns the
  # boss's creature ids (the last step's credit) and the clients.
  defp to_boss(zone, killer, event, clients) do
    defn = Definitions.get(event)

    chain =
      hd(
        BezgelorData.Instances.for_world(@siege)["adventure"]["events"][to_string(event)][
          "variants"
        ]
      )["chain"]

    last = chain |> List.flatten() |> List.last()

    Enum.reduce_while(chain, {nil, clients}, fn step, acc ->
      until(
        fn ->
          Enum.all?(step, &(GroupRun.objective_status(zone, event, &1) in [:active, :succeeded]))
        end,
        "event #{event} step #{inspect(step)}",
        200
      )

      boss =
        Enum.find_value(step, fn o ->
          case {GroupRun.objective_status(zone, event, o), defn.credit[o]} do
            {:active, nil} ->
              advance(zone, event, o)
              nil

            {:active, %{kill: ids}} ->
              until(fn -> GroupRun.alive(zone, ids) != [] end, "creatures of #{o}", 200)
              if o == last, do: ids, else: kill(zone, killer, ids) && nil

            _ ->
              nil
          end
        end)

      if boss do
        {:halt, {boss, clients}}
      else
        until(
          fn -> Enum.all?(step, &(GroupRun.objective_status(zone, event, &1) == :succeeded)) end,
          "event #{event} step #{inspect(step)} done",
          300
        )

        {:cont, acc}
      end
    end)
  end
end
