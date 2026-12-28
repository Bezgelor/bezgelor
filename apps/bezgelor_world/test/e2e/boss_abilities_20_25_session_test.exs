defmodule BezgelorWorld.E2E.BossAbilities2025SessionTest do
  @moduledoc """
  The bosses of the Ruins of Kel Voreth (world 1336), War of the Wilds (world 1393) and Evil from the Ether
  (world 3404) fight a group of five clients over the wire (Warrior, Medic, Esper, Stalker, Spellslinger): the
  group stands at each boss, one client pulls it, and every client's packets are read while the boss runs its
  rotation at the data's own timings. Each client must see the boss start its abilities (ServerSpellStart),
  their damage land on the group (ServerCombatLog), the units the mechanics bring (ServerEntityCreate) and the
  phases change what it casts.

  The clients do not fight back: the group's health is raised, the boss's health is taken with the GM damage
  command to reach its next phase, and the steps of the events between the bosses are advanced as the
  `*_group_session_test.exs` runs advance them. The abilities' cadences are guesses (the instance data labels
  them); what is checked is that the server casts what the data says, when it says, over the wire. See
  `docs/design/boss-abilities-wire.md`.
  """
  # (not DataCase: a boss run outlasts the sandbox's default ownership timeout of two minutes)
  use ExUnit.Case, async: false

  alias BezgelorWorld.{BossWire, GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [chat: 2, damage: 3, until: 2, until: 3, wait_alive: 2, wait_alive: 3]

  @moduletag :database
  @moduletag timeout: 900_000

  @kv 1336
  @kv_event 161
  @grond 32_534
  @flea 33_837
  @gurka 33_049
  @drokk 32_536
  @trogun 32_531
  @hazard 56_572
  @gurka_at {718.45, -858.71, 719.6}
  @drokk_at {596.36, -882.84, 976.53}
  @trogun_at {-24.77, -736.46, 990.32}
  # 35 m from him on the same line: outside his reach (`Zone.CreatureCombat.aggro_candidates/4`: his notice range, 15 m
  # at the least, plus the player's hit radius and 2 m, about 18 m) and inside the 40 m leash and the 200 m view range
  # (`config :bezgelor_world, :player_view`).
  @trogun_staging {-41.38, -736.46, 974.18}

  @wotw 1393
  @wotw_event 158

  @ether 3404
  @ether_event 781

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_boss_20_25_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_boss_20_25_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_boss_20_25_listener)}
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
      Application.delete_env(:bezgelor_world, :wotw_team)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  defp group_in(ctx, prefix, level, world, event) do
    players = GroupRun.players(prefix, level)
    {leader, members} = GroupRun.logged_in_group(ctx.port, players)
    clients = GroupRun.enter_by_command([leader | members], world)
    zone = GroupRun.instance_zone(world, players, event)
    {players, BossWire.guids(players), clients, zone}
  end

  defp phase(zone, guid, name), do: BossWire.state_of(zone, guid, name).phase

  defp kill(zone, killer, ids),
    do:
      for(
        c <- GroupRun.alive(zone, ids),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 1_000_000_000)
      )

  # -- the Ruins of Kel Voreth ---------------------------------------------------------------------------------------------------

  test "the Ruins of Kel Voreth: Grond, Gurka, Drokk and Trogun cast their kits at a group of five clients",
       ctx do
    {_players, group, clients, zone} = group_in(ctx, "Kelw", 25, @kv, @kv_event)
    killer = hd(group)

    assert until(
             fn -> GroupRun.objective_status(zone, @kv_event, 1695) == :active end,
             "the briefing open"
           )

    wait_alive(zone, [51_068, 50_991], 3)
    kill(zone, killer, [51_068, 50_991])

    until(
      fn -> GroupRun.objective_status(zone, @kv_event, 445) == :succeeded end,
      "objective 445"
    )

    # -- Grond, phase 1: Buck (9 s), Thrash (12 s), Headbutt (21 s), then the rotation of a recorded normal run:
    # Bellow (64 s) and Scratch Itch 4 s after it (68 s: three Corpse Fleas come when its 10.1 s cast is done and go
    # for a player).
    [grond] = wait_alive(zone, [@grond])
    g = grond.entity.guid
    # (he walks in from behind his gate, passive, for 10 s once 445 is done: the group meets him where he settles;
    # pulled on the way, he walked on and left the group behind)
    until(fn -> get_in(Instance.get_creature(zone, g), [Access.key(:script_flags, %{}), :passive]) != true end, "Grond in the arena", 200)
    grond = Instance.get_creature(zone, g)
    kit = [40_118, 37_315, 40_117, 37_585, 58_769]

    {clients, seen} =
      BossWire.pull_and_watch(clients, g, grond.entity.position, 90_000, distance: 5.0, for: kit)

    BossWire.assert_cast(seen, g, kit, "Grond phase 1")
    # (the watch ends when Scratch Itch begins: the fleas come when its 10.1 s cast is done)
    {clients, more} =
      BossWire.watch(clients, 15_000, fn per -> Enum.all?(per, &(@flea in BossWire.created(&1))) end)

    seen = Enum.zip_with(seen, more, &(&1 ++ &2))
    BossWire.assert_created(seen, [@flea], "Scratch Itch's fleas")
    BossWire.assert_hurt(seen, g, group, "Grond phase 1", BossWire.autos(@grond))

    # Below 40%: the frenzy cry and Mutilate (4 s).
    [leader | members] = clients
    leader = damage(leader, g, 60)
    until(fn -> phase(zone, g, "Grond") == 2 end, "Grond's frenzy")
    {clients, seen} = BossWire.watch_for([leader | members], g, [37_223], 15_000)
    BossWire.assert_cast(seen, g, [37_223], "Mutilate")
    assert 37_223 in BossWire.assert_hurt(seen, g, group, "Mutilate")
    [leader | members] = clients
    leader = damage(leader, g, 100)

    until(
      fn -> GroupRun.objective_status(zone, @kv_event, 444) == :succeeded end,
      "objective 444"
    )

    clients = [leader | members]

    # -- Darkwitch Gurka: Deadly Defilement (14 s: a circle under every player, cast by a unit on each), Afflicted
    # Soil (30 s), Blinding Dark (60 s).
    clients = Enum.map(clients, &GroupRun.move(&1, @gurka_at))
    [gu] = wait_alive(zone, [@gurka])
    gu_guid = gu.entity.guid

    done? = fn per ->
      Enum.all?(
        per,
        &([44_315, 44_303] -- BossWire.cast_ids(&1, gu_guid) == [] and
            44_304 in BossWire.cast_ids(&1))
      )
    end

    clients = BossWire.gather(clients, gu.entity.position, 5.0)
    [leader | members] = clients
    leader = damage(leader, gu_guid, 1)
    # (normal's retail timings: Deadly Defilement 14 s, Afflicted Soil 30 s, Blinding Dark only at 60 s)
    {clients, seen} = BossWire.watch([leader | members], 75_000, done?)
    {clients, more} = BossWire.watch(clients, 3_000)
    seen = Enum.zip_with(seen, more, &(&1 ++ &2))
    BossWire.assert_cast(seen, gu_guid, [44_315, 44_303], "Gurka")
    BossWire.assert_cast(seen, :any, [44_304], "Deadly Defilement")
    BossWire.assert_created(seen, [@hazard], "Deadly Defilement's units")
    [leader | members] = clients
    leader = damage(leader, gu_guid, 100)
    until(fn -> GroupRun.alive(zone, @gurka) == [] end, "Gurka down")
    clients = [leader | members]

    # -- Slavemaster Drokk, phase 1: Homing Barrage (5 s, a unit on a random player). At 80% he walks to his gate
    # and is gone (invulnerable); Bombshells (35538) fly out of it to a grid over his floor, and when the last has
    # blown up (some 22 s on; retail 24 s) he is back (phase 3) with Enslave (12 s: the tethers, 35418) and
    # Suppression Wave (13 s). At 50% he is gone again and the Destructo Constructs (35424) come out one by one,
    # one every 5 s, each calling a player (63237); he is back after 50 s (phase 5).
    clients = Enum.map(clients, &GroupRun.move(&1, @drokk_at))
    [dr] = wait_alive(zone, [@drokk])
    d = dr.entity.guid
    clients = BossWire.gather(clients, dr.entity.position, 5.0)
    [leader | members] = clients
    leader = damage(leader, d, 1)

    {clients, seen} =
      BossWire.watch([leader | members], 15_000, fn per ->
        Enum.all?(per, &(39_342 in BossWire.cast_ids(&1)))
      end)

    BossWire.assert_cast(seen, :any, [39_342], "Homing Barrage")

    [leader | members] = clients
    leader = damage(leader, d, 21)
    until(fn -> phase(zone, d, "Drokk") == "2" end, "Drokk's Bombshells")
    {clients, seen} = BossWire.watch([leader | members], 8_000)
    BossWire.assert_created(seen, [35_538], "the Bombshells")
    # (the farthest Bombshell's flight and cast)
    until(fn -> phase(zone, d, "Drokk") == "3" end, "Drokk back", 900)
    {clients, seen} = BossWire.watch_for(clients, d, [39_201, 59_041], 30_000)
    BossWire.assert_cast(seen, d, [39_201, 59_041], "Drokk phase 3")
    BossWire.assert_created(seen, [35_418], "Enslave's tethers")

    [leader | members] = clients
    leader = damage(leader, d, 31)
    until(fn -> phase(zone, d, "Drokk") == "4" end, "the constructs' stage")
    {clients, seen} = BossWire.watch_for([leader | members], :any, [63_237], 22_000)
    BossWire.assert_cast(seen, :any, [63_237], "a construct calls a player")
    BossWire.assert_created(seen, [35_424], "the constructs")

    # He stays out of reach until the interlude ends by itself (50 s), then he can be killed.
    {clients, _} = BossWire.watch(clients, 60_000, fn _ -> phase(zone, d, "Drokk") == "5" end)
    assert phase(zone, d, "Drokk") == "5", "Drokk back after Reorient"
    [leader | members] = clients
    leader = damage(leader, d, 100)
    until(fn -> GroupRun.alive(zone, @drokk) == [] end, "Drokk down", 300)
    clients = [leader | members]

    # -- Forgemaster Trogun: the opening (Exanite Weapon 38802, invulnerable 17.6 s), then Volcanic Strike (12 s) and
    # Forgemaster's Call (22 s: spheres, 53854), so the Call begins some 40 s after the pull. At 50% he walks back to
    # the forge (about 5 s) and casts it again (17.6 s). (His Fissures, their Infernos and the serpent heads' Molten
    # Breath are the map script's units, not his casts.)
    # He engages as the first of the group comes within his reach, and a creature's casts go only to the clients that
    # already see him. So the group stands out of his reach first, every client in his view, and then walks in.
    clients = Enum.map(clients, &GroupRun.move(&1, @trogun_staging))
    [tr] = wait_alive(zone, [@trogun])
    t = tr.entity.guid
    {fx, _fy, fz} = tr.entity.position

    until(
      fn ->
        Enum.all?(group, fn g ->
          case Instance.get_entity(zone, g) do
            {:ok, %{position: {x, _, z}}} -> :math.sqrt((x - fx) ** 2 + (z - fz) ** 2) < 45.0
            _ -> false
          end
        end) and length(BezgelorWorld.CreatureViewers.viewers(t)) >= length(group)
      end,
      "the group in Trogun's view, out of his reach"
    )

    clients = Enum.map(clients, &GroupRun.move(&1, @trogun_at))

    {clients, seen} =
      BossWire.pull_and_watch(clients, t, tr.entity.position, 75_000,
        distance: 6.0,
        for: [38_802, 51_970, 52_512]
      )

    BossWire.assert_cast(seen, t, [38_802, 51_970, 52_512], "Trogun")
    # (the watch ends as the Call begins: a little longer for its spheres)
    {clients, more} =
      BossWire.watch(clients, 10_000, fn per -> Enum.all?(per, &(53_854 in BossWire.created(&1))) end)

    seen = Enum.zip_with(seen, more, &(&1 ++ &2))
    BossWire.assert_created(seen, [53_854], "Forgemaster's Call's spheres")
    BossWire.assert_hurt(seen, t, group, "Trogun", BossWire.autos(@trogun))

    [leader | members] = clients
    leader = damage(leader, t, 51)
    until(fn -> phase(zone, t, "Trogun") == 3 end, "Trogun's second forge")
    {clients, seen} = BossWire.watch_for([leader | members], t, [38_802], 20_000)
    BossWire.assert_cast(seen, t, [38_802], "Trogun phase 3")
    until(fn -> phase(zone, t, "Trogun") == 4 end, "Trogun's last phase", 400)

    [leader | members] = clients
    leader = damage(leader, t, 100)

    until(
      fn -> match?(%{status: :success}, GroupRun.public_event(zone, @kv_event)) end,
      "event 161",
      300
    )

    Enum.each([leader | members], &TestClient.close/1)
  end

  # -- War of the Wilds ----------------------------------------------------------------------------------------------------------

  @shrine_kits %{
    # Lord Hoarfrost: Rock Throw (6 s, a unit on a player), Unearthing Smash (11 s), Devastation (16 s).
    25_967 => {[66_137, 66_135], [69_192]},
    # The Frozen Corrupter: Ravage (6 s), Strain Overgrowth (12 s, a unit on a player), Call of Darkness (18 s).
    25_970 => {[66_180, 45_390], [62_882]},
    # Glaciax: Ground Slam (6 s), Heavy Rain (11 s, a unit on a player), Maelstrom (16 s).
    25_968 => {[66_096, 66_133], [66_167]}
  }

  test "War of the Wilds: the three shrine bosses cast their kits at a group of five clients",
       ctx do
    Application.put_env(:bezgelor_world, :wotw_team, [
      "warrior",
      "medic",
      "esper_cc",
      "slinger_dps",
      "stalker_ganker"
    ])

    {_players, group, [leader | members], zone} = group_in(ctx, "Wildw", 25, @wotw, @wotw_event)
    until(fn -> wotw_state(zone).phase == :intro end, "the intro")
    leader = chat(leader, "!script signal skip_intro")
    until(fn -> wotw_state(zone).phase == :war end, "the war", 200)
    clients = [leader | members]

    clients =
      Enum.reduce(wotw_state(zone).st.shrines, clients, fn {key, %{boss: guid}}, clients ->
        boss = Instance.get_creature(zone, guid)
        id = boss.entity.creature_id
        {direct, hazard} = Map.fetch!(@shrine_kits, id)

        done? = fn per ->
          Enum.all?(
            per,
            &(direct -- BossWire.cast_ids(&1, guid) == [] and
                hazard -- BossWire.cast_ids(&1) == [])
          )
        end

        clients = BossWire.gather(clients, boss.entity.position, 6.0)
        [leader | members] = clients
        leader = damage(leader, guid, 1)
        {clients, seen} = BossWire.watch([leader | members], 35_000, done?)
        {clients, more} = BossWire.watch(clients, 3_000)
        seen = Enum.zip_with(seen, more, &(&1 ++ &2))
        BossWire.assert_cast(seen, guid, direct, "shrine boss #{key}")
        BossWire.assert_cast(seen, :any, hazard, "shrine boss #{key}'s unit")
        BossWire.assert_created(seen, [@hazard], "shrine boss #{key}'s unit")
        BossWire.assert_hurt(seen, guid, group, "shrine boss #{key}", BossWire.autos(id))

        # The Frozen Corrupter's Call of Darkness brings Wilds Shadowlings when it starts.
        if id == 25_970,
          do: BossWire.assert_created(seen, [46_709], "Call of Darkness's Shadowlings")

        [leader | members] = clients
        leader = damage(leader, guid, 100)

        until(
          fn -> wotw_state(zone).st.shrines[key].state == :open end,
          "shrine #{key} open",
          200
        )

        [leader | members]
      end)

    Enum.each(clients, &TestClient.close/1)
  end

  defp wotw_state(zone) do
    id = Enum.find(Instance.scripts(zone, :list), &(&1.name == "WarOfTheWilds")).id
    {:ok, state} = Instance.scripts(zone, {:state, id})
    state
  end

  # What the zone says about Kondovich once the watch is over: his state, the first player's health and distance, and the
  # lines of the watch's debug log that tell a refused cast and a hit on a player.
  defp kondovich_report(zone, boss, group, log) do
    lines = String.split(log, "\n")
    first = hd(group)

    boss_state =
      case Instance.get_creature(zone, boss) do
        %{entity: entity, ai: ai} = c ->
          "boss #{inspect(ai.state)} target #{inspect(ai.target_guid)} health #{entity.health}/#{entity.max_health} " <>
            "at #{inspect(entity.position)} flags #{inspect(Map.get(c, :script_flags))} threat #{inspect(Map.get(ai, :threat_table))}"

        other ->
          "boss #{inspect(other)}"
      end

    player_state =
      case Instance.get_entity(zone, first) do
        {:ok, e} -> "first player health #{e.health}/#{e.max_health} at #{inspect(e.position)}"
        other -> "first player #{inspect(other)}"
      end

    distance =
      with %{entity: %{position: {bx, _, bz}}} <- Instance.get_creature(zone, boss),
           {:ok, %{position: {px, _, pz}}} <- Instance.get_entity(zone, first) do
        Float.round(:math.sqrt((bx - px) ** 2 + (bz - pz) ** 2), 1)
      else
        _ -> nil
      end

    refused = lines |> Enum.filter(&(&1 =~ "refused")) |> Enum.take(8) |> Enum.map(&String.slice(&1, 0, 240))
    hits = Enum.count(lines, &(&1 =~ "creature #{boss} hit player"))

    "Kondovich's report: #{boss_state}; #{player_state}; distance #{inspect(distance)} m; " <>
      "hits on players in the debug log #{hits}; refused casts #{inspect(refused)}"
  end

  # -- Evil from the Ether -------------------------------------------------------------------------------------------------------

  test "Evil from the Ether: Kondovich and Katja Zarkhov cast their kits at a group of five clients",
       ctx do
    {players, group, clients, zone} = group_in(ctx, "Etherw", 22, @ether, @ether_event)
    killer = hd(group)
    pacify(zone, killer)

    # The walk of `evil_from_the_ether_group_session_test.exs` as far as the medbay, where Security Chief
    # Kondovich stands.
    advance(zone, 4895)
    ether_status(zone, 4908, :active)
    wait_count(zone, 71_003, 1)
    clients = gather_at(clients, 50_278)
    ether_status(zone, 4908, :succeeded)

    # Phase 2 takes the group from the airlock into the Shade's Medical Bay through ChangeWorld into the same
    # instance (6301abe0c, issue 1575); each client finishes the change, as in the group walk.
    clients =
      for c <- clients do
        {c, @ether} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    # (another unit id after each change of world)
    group = BossWire.guids(players)
    killer = hd(group)

    until(
      fn -> GroupRun.public_event(zone, @ether_event).members == 5 end,
      "the five in the event in the Medical Bay"
    )

    # The re-entry is a new player unit: its health is raised again, as `GroupRun.instance_zone/3` does at the start, so
    # the group stands through Kondovich's swings.
    for g <- group,
        do: :ok = Instance.update_entity(zone, g, &%{&1 | health: 50_000_000, max_health: 50_000_000})
    wait_count(zone, 71_283, 1)
    advance(zone, 4937)
    wait_count(zone, 71_322, 3)
    advance(zone, 4956, 3)
    ether_status(zone, 4957, :active)
    wait_count(zone, 71_323, 1)
    advance(zone, 4957)
    wait_count(zone, 71_371, 1)
    advance(zone, 4938)

    # -- Kondovich: Security Sweep (9 s: a whirlwind). (His cry when pulled is not asserted: the yell action runs,
    # but no ServerChat reached the clients in these runs; see docs/design/boss-abilities-wire.md.)
    [kon] = wait_alive(zone, [71_287])
    k = kon.entity.guid

    # The watch is logged at debug level, so that a red says why nobody was hurt (seen once in a full run: sweeps cast, no hit).
    previous_level = Logger.level()
    Logger.configure(level: :debug)

    {{clients, seen}, watch_log} =
      ExUnit.CaptureLog.with_log([level: :debug], fn ->
        BossWire.pull_and_watch(clients, k, kon.entity.position, 20_000,
          distance: 4.0,
          for: [87_229]
        )
      end)

    Logger.configure(level: previous_level)

    BossWire.assert_cast(seen, k, [87_229], "Security Sweep")

    try do
      BossWire.assert_hurt(seen, k, group, "Kondovich", BossWire.autos(71_287))
    rescue
      error in ExUnit.AssertionError ->
        reraise %{error | message: error.message <> "\n" <> kondovich_report(zone, k, group, watch_log)}, __STACKTRACE__
    end

    advance(zone, 4939)
    kill(zone, killer, [71_287])

    # The rest of the ship to Katja: the corridor of lasers, the power plant, the crew quarters, the teleport up.
    wait_count(zone, 71_311, 22)
    clients = gather_at(clients, 50_631)
    ether_status(zone, 4940, :succeeded)
    wait_count(zone, 71_374, 1)
    advance(zone, 4941, 2)
    ether_status(zone, 4974, :active)
    clients = gather_at(clients, 50_622)
    ether_status(zone, 4974, :succeeded)
    wait_count(zone, 71_621, 1)
    advance(zone, 4975)
    # (retail's order: restore the teleporter, find it, the organisms that come out of it)
    wait_count(zone, 71_631, 1)
    advance(zone, 4978)
    ether_status(zone, 4976, :active)
    clients = gather_at(clients, 50_623)
    ether_status(zone, 4976, :succeeded)
    wait_count(zone, 71_628, 2)
    advance(zone, 4977, 2)
    clients = gather_at(clients, 50_632)
    ether_status(zone, 4979, :succeeded)

    clients =
      for c <- clients do
        {c, @ether} = GroupRun.change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        GroupRun.loaded(c)
      end

    group = BossWire.guids(players)
    killer = hd(group)

    until(
      fn -> GroupRun.public_event(zone, @ether_event).members == 5 end,
      "the five on the upper deck"
    )

    pacify(zone, killer)
    clients = gather_at(clients, 50_348)
    ether_status(zone, 4920, :succeeded)
    wait_count(zone, 71_132, 1)
    advance(zone, 4921)
    ether_status(zone, 4922, :active)
    clients = gather_at(clients, 50_349)
    ether_status(zone, 4922, :succeeded)
    wait_count(zone, 71_221, 3)
    advance(zone, 4923, 3)
    wait_count(zone, 71_228, 1)
    advance(zone, 4924)

    # -- Katja Zarkhov, phase 1: Etheric Burst (8 s: a portal, 71132, opens on a player and bursts). At half
    # health she turns ravenous (690850, the transformation 81706), Ravenous Burst (6 s) joins.
    [katja] = wait_alive(zone, [71_037])
    kt = katja.entity.guid

    {clients, seen} =
      clients
      |> BossWire.gather(katja.entity.position, 5.0)
      |> then(fn [l | m] -> [damage(l, kt, 1) | m] end)
      |> BossWire.watch(20_000, fn per -> Enum.all?(per, &(81_986 in BossWire.cast_ids(&1))) end)

    BossWire.assert_cast(seen, :any, [81_986], "Etheric Burst")
    BossWire.assert_created(seen, [71_132], "Etheric Burst's portal")

    [leader | members] = clients
    leader = damage(leader, kt, 51)
    until(fn -> phase(zone, kt, "Katja") == 2 end, "Katja ravenous")
    {clients, seen} = BossWire.watch_for([leader | members], kt, [81_706, 82_855], 15_000)
    BossWire.assert_cast(seen, kt, [81_706, 82_855], "Katja phase 2")

    # Ravenous Burst has no damage of its own (Spell4 82855: a knockback and crowd control): the group is knocked
    # down (ServerEntityCCStateSet on a member).
    for {packets, i} <- Enum.with_index(seen, 1) do
      cc = for {:server_entity_cc_state_set, <<unit::little-32, _::binary>>} <- packets, do: unit

      assert Enum.any?(cc, &(&1 in group)),
             "client #{i}: nobody of the group was knocked down (#{inspect(cc)})"
    end

    kill(zone, killer, [71_037])
    ether_status(zone, 4925, :succeeded)
    Enum.each(clients, &TestClient.close/1)
  end

  @hostile [71_025, 71_040, 71_042, 71_066, 71_068, 71_074, 71_466, 71_467, 71_468, 71_469]
  defp pacify(zone, killer), do: kill(zone, killer, @hostile)

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp gather_at(clients, place), do: Enum.map(clients, &GroupRun.move(&1, wl(place)))

  defp advance(zone, id, n \\ 1),
    do: assert(:ok = Instance.activity(zone, {:advance, @ether_event, id, n}))

  defp ether_status(zone, id, wanted),
    do:
      until(
        fn -> GroupRun.objective_status(zone, @ether_event, id) == wanted end,
        "objective #{id} #{wanted}: #{inspect(GroupRun.objective_status(zone, @ether_event, id))}"
      )

  defp wait_count(zone, id, n),
    do:
      until(
        fn -> length(GroupRun.alive(zone, id)) == n end,
        "#{n} of creature #{id}, have #{length(GroupRun.alive(zone, id))}"
      )
end
