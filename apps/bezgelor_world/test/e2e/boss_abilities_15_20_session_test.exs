defmodule BezgelorWorld.E2E.BossAbilities1520SessionTest do
  @moduledoc """
  The bosses of Stormtalon's Lair (world 382) and Infestation (world 1232) fight a group of five clients
  over the wire (Warrior, Medic, Esper, Stalker, Spellslinger; level 20): the group stands at each boss,
  one client pulls it, and every client's packets are read while the boss runs its rotation at the data's
  own timings. Each client must see the boss start its abilities (ServerSpellStart), the abilities'
  damage land on the group (ServerCombatLog) and the units the mechanics bring (ServerEntityCreate).

  What the clients do not do: they do not fight back. The group's health is raised so that a fight that
  is only watched does not wipe it, the boss's health is taken with the GM damage command to reach its
  next phase, and a mechanic that needs an interrupt is left to complete (its consequence is asserted)
  or, where the existing clear does so, triggered on the zone's script. The interrupts themselves and
  the kill times are the encounter simulator's (Stormtalon's Lair only). See
  `docs/design/boss-abilities-wire.md`.
  """
  # (not DataCase: a boss run outlasts the sandbox's default ownership timeout of two minutes)
  use ExUnit.Case, async: false

  alias BezgelorWorld.{BossWire, GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  import GroupRun, only: [damage: 3, until: 2, until: 3, wait_alive: 2, wait_alive: 3]

  @moduletag :database
  @moduletag timeout: 900_000
  # Objective 1005 "Proceed onto the cargo ship" completes within 5 m of this point, the middle of its trigger volume (the event's `centers`).
  @proceed {0.03, -499.88, 26.0}
  @cargo_bay {-97.61, -502.73, 138.69}
  @medbay_door {-34.41, -522.47, 87.21}

  @lair 382
  @lair_event 145
  @blade_wind 17_160
  @channeler 17_173
  @aethros 17_166
  @gust 17_316
  @stormtalon 17_163
  @arena {54.27, -11.57, 257.23}

  @blue_sparrow 1232
  @infestation_event 95
  @lashing_fiend 53_820
  @scuttling_shredder 36_505
  @lashing_horror 36_506
  @parasite 26_833

  setup_all do
    {:ok, _} =
      BezgelorProtocol.TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_boss_15_20_listener
      )

    on_exit(fn -> BezgelorProtocol.TcpListener.stop(:e2e_boss_15_20_listener) end)
    {:ok, port: BezgelorProtocol.TcpListener.get_port(:e2e_boss_15_20_listener)}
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
      for i <- Instances.list(), do: Instances.force_reset(i.key)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  defp flags(zone, guid),
    do: (Instance.get_creature(zone, guid) || %{}) |> Map.get(:script_flags, %{})

  test "Stormtalon's Lair: Blade-Wind, the miniboss, Aethros and Stormtalon cast their kits at a group of five clients",
       ctx do
    players = GroupRun.players("Lairw", 20)
    {leader, members} = GroupRun.logged_in_group(ctx.port, players)
    clients = GroupRun.enter_by_command([leader | members], @lair)
    group = BossWire.guids(players)
    zone = GroupRun.instance_zone(@lair, players, @lair_event)

    # -- Blade-Wind, phase 1: Lightning Strike (first 6 s) and Thunder Cross (first 15 s), each landing on the group.
    [bw] = wait_alive(zone, [@blade_wind])
    bw_guid = bw.entity.guid

    {clients, seen} =
      BossWire.pull_and_watch(clients, bw_guid, bw.entity.position, 30_000,
        distance: 10.0,
        for: [38_751, 38_786]
      )

    BossWire.assert_cast(seen, bw_guid, [38_751, 38_786], "Blade-Wind phase 1")

    hurt =
      BossWire.assert_hurt(
        seen,
        bw_guid,
        group,
        "Blade-Wind phase 1",
        BossWire.autos(@blade_wind)
      )

    # Thunder Cross's own damage, and Lightning Strike's through its player proxy (39935).
    assert 38_786 in hurt and 39_935 in hurt, "Blade-Wind's hits: #{inspect(hurt)}"

    # -- Phase 2 at 60%: Static Discharge and Sonic Barrier on himself, invulnerable; the Channelers' barriers
    # break only where his Lightning Strike lands. The five stand on the Channelers, so each strike lands on one;
    # a Channeler whose barrier is down is killed.
    [leader | members] = clients
    leader = damage(leader, bw_guid, 41)

    until(
      fn -> BossWire.state_of(zone, bw_guid, "Blade").phase == 2 end,
      "Blade-Wind's barrier phase"
    )

    {clients, seen} = BossWire.watch_for([leader | members], bw_guid, [26_633, 36_601], 8_000)
    BossWire.assert_cast(seen, bw_guid, [26_633, 36_601], "Blade-Wind phase 2")
    assert flags(zone, bw_guid)[:invulnerable]

    clients = break_channelers(zone, clients, bw_guid)

    # -- Phase 3: Electrostatic Pulse (first 6 s) replaces Thunder Cross. Its telegraphs (TelegraphDamage 2026
    # to 2036 and 2354: a 15 m circle, wedges out to 40 m, a ring of 40 to 55 m) cover the room: two clients stand
    # 8 m from him and three 45 m away, and both are hit. It hurts nobody of his own side: the Static Wisps and
    # the Thundercall Sentinels share his faction (586), which has no relationship row towards itself (before
    # the fix in `Faction.disposition/2`, the Pulse hurt them).
    until(
      fn -> BossWire.state_of(zone, bw_guid, "Blade").phase == 3 end,
      "Blade-Wind's last phase"
    )

    [n1, n2 | far] = clients
    [n1, n2] = BossWire.gather([n1, n2], bw.entity.position, 8.0)
    far = BossWire.gather(far, bw.entity.position, 45.0)
    n1 = damage(n1, bw_guid, 1)
    {clients, seen} = BossWire.watch_for([n1, n2 | far], bw_guid, [39_074], 15_000)
    BossWire.assert_cast(seen, bw_guid, [39_074], "Blade-Wind phase 3")

    for packets <- seen do
      pulse = for {_c, t, 39_074, _a} <- BossWire.strikes(packets, bw_guid), do: t
      [near1, near2 | far_guids] = group

      assert Enum.any?(far_guids, &(&1 in pulse)),
             "Electrostatic Pulse hits the ring at 45 m: #{inspect(pulse)}"

      assert near1 in pulse or near2 in pulse,
             "Electrostatic Pulse hits the circle at 8 m: #{inspect(pulse)}"

      others = pulse |> Enum.reject(&(&1 in group)) |> Enum.uniq()
      assert others == [], "Electrostatic Pulse hurt units of his own side: #{inspect(others)}"
    end

    [leader | members] = clients
    leader = damage(leader, bw_guid, 100)
    clients = [leader | members]

    # -- The miniboss of the run (one of two, random): its kit at the data's timings. Gust Convergence is the
    # one hit of either that the combat log carries (the ticks of Static Paroxysm and of the Cyclone are sent as
    # their effect results, Electro Storm's lanes miss the group). It lands 3.3 s after its cast starts, so
    # the reading goes on 5 s after it.
    [mini] = wait_alive(zone, [24_474, 33_361])
    mini_guid = mini.entity.guid

    {clients, seen} =
      BossWire.pull_and_watch(clients, mini_guid, mini.entity.position, 25_000,
        for:
          if(mini.entity.creature_id == 24_474,
            do: [63_477, 39_979],
            else: [39_955, 39_966, 39_979]
          ),
        tail: 5_000
      )

    case mini.entity.creature_id do
      # Arcanist Breeze-Binder: Manifest Cyclone (6 s), Gust Convergence (12 s).
      24_474 -> BossWire.assert_cast(seen, mini_guid, [63_477, 39_979], "Breeze-Binder")
      # Overseer Drift-Catcher: Static Paroxysm (5 s), Electro Storm (10 s), Gust Convergence (16 s).
      33_361 -> BossWire.assert_cast(seen, mini_guid, [39_955, 39_966, 39_979], "Drift-Catcher")
    end

    BossWire.assert_hurt(
      seen,
      mini_guid,
      group,
      "the miniboss",
      BossWire.autos(mini.entity.creature_id)
    )

    [leader | members] = clients
    leader = damage(leader, mini_guid, 100)
    clients = [leader | members]

    # -- Aethros: Torrent (9 s; 36028, then the circles that hurt, 36042); at 75% Air Shift brings three Gusts;
    # when they are dead the group is pulled and he channels Tempest, which nobody interrupts: it completes and
    # the group is blown away (the wipe's damage, survived only because the test raised the group's health).
    # Thunderbolt is not cast before the first Gust phase (retail logs): it begins in phase 3, which an
    # interrupted Tempest opens, so this run does not see it (its schedule: stormtalons_lair_test.exs). The
    # whole 32 s are watched, two Torrents (9 s, then every 16 s): its circles are what hurt the group now.
    [ae] = wait_alive(zone, [@aethros])
    ae_guid = ae.entity.guid

    {clients, seen} =
      BossWire.pull_and_watch(clients, ae_guid, ae.entity.position, 32_000)

    BossWire.assert_cast(seen, ae_guid, [36_028], "Aethros")
    BossWire.assert_hurt(seen, ae_guid, group, "Aethros", BossWire.autos(@aethros))

    [leader | members] = clients
    leader = damage(leader, ae_guid, 26)
    until(fn -> BossWire.state_of(zone, ae_guid, "Aethros").stage == :gusts end, "Air Shift")
    {clients, seen} = BossWire.watch_for([leader | members], ae_guid, [26_621], 6_000)
    BossWire.assert_cast(seen, ae_guid, [26_621], "Air Shift")
    BossWire.assert_created(seen, [@gust], "the Gusts of Aethros")

    [leader | members] = clients

    leader =
      Enum.reduce(wait_alive(zone, [@gust], 3), leader, fn g, l ->
        damage(l, g.entity.guid, 100)
      end)

    until(fn -> BossWire.state_of(zone, ae_guid, "Aethros").stage == :tempest end, "Tempest")
    before = for g <- group, do: Instance.get_entity(zone, g) |> elem(1) |> Map.get(:health)
    {clients, seen} = BossWire.watch([leader | members], 33_000)
    BossWire.assert_cast(seen, ae_guid, [39_682], "Tempest")

    after_tempest =
      for g <- group, do: Instance.get_entity(zone, g) |> elem(1) |> Map.get(:health)

    # (the blow is 10,000,000 before each player's armor: far above a level 20 character's health)
    assert Enum.zip(before, after_tempest) |> Enum.all?(fn {b, a} -> b - a >= 1_000_000 end),
           "a completed Tempest blows the group away: #{inspect(Enum.zip(before, after_tempest))}"

    [leader | members] = clients
    leader = damage(leader, ae_guid, 100)

    until(
      fn -> GroupRun.objective_status(zone, @lair_event, 313) == :succeeded end,
      "objective 313"
    )

    clients = [leader | members]

    # -- Stormtalon, summoned by the walk into the arena: Lightning Strike on a player other than the tank (7 s)
    # and Static Charge (10 s); Thunder Call and Static Wave on a timer (14 s, then every 35 s, at any health),
    # which nobody interrupts: the explosion (40014) hits the group; at 50% the Eye of the Storm and Lightning
    # Rod (4 s). One window for the first casts and the wave: the timed Thunder Call comes about when the first
    # casts have been seen, so a second window would miss its start.
    {x, y, z} = @arena
    [leader | members] = clients
    leader = GroupRun.move(leader, {x + 5.0, y, z})
    [st] = wait_alive(zone, [@stormtalon])
    st_guid = st.entity.guid

    {clients, seen} =
      BossWire.pull_and_watch([leader | members], st_guid, st.entity.position, 40_000,
        for: [40_647, 39_613, 39_633, 39_681, 40_014]
      )

    BossWire.assert_cast(seen, st_guid, [40_647, 39_613], "Stormtalon")
    BossWire.assert_hurt(seen, st_guid, group, "Stormtalon", BossWire.autos(@stormtalon))
    BossWire.assert_cast(seen, st_guid, [39_633, 39_681, 40_014], "Static Wave")
    refute BossWire.state_of(zone, st_guid, "Stormtalon").wave

    # (from 99% to 45%: below the Eye's 50%)
    [leader | members] = clients
    leader = damage(leader, st_guid, 54)
    until(fn -> BossWire.state_of(zone, st_guid, "Stormtalon").eye end, "Eye of the Storm")
    {clients, seen} = BossWire.watch_for([leader | members], st_guid, [39_800, 39_793], 14_000)
    BossWire.assert_cast(seen, st_guid, [39_800, 39_793], "Eye of the Storm")

    [leader | members] = clients
    leader = damage(leader, st_guid, 100)

    until(
      fn -> match?(%{status: :success}, GroupRun.public_event(zone, @lair_event)) end,
      "event 145",
      300
    )

    Enum.each([leader | members], &TestClient.close/1)
  end

  test "Infestation: the Lashing Fiends and the Cyclopean Parasite cast their kits at a group of five clients",
       ctx do
    players = GroupRun.players("Infw", 20)
    {leader, members} = GroupRun.logged_in_group(ctx.port, players)
    clients = GroupRun.enter_by_command([leader | members], @blue_sparrow)
    group = BossWire.guids(players)
    zone = GroupRun.instance_zone(@blue_sparrow, players, @infestation_event)
    killer = hd(group)

    # The way to the medical bay, as `infestation_session_test.exs` takes it: the vents, the airlock (a walk),
    # the walk into the Cargo Bay that brings the breaches, the breaches and the shiphands advanced, the bay found
    # at its door (a walk), the supplies advanced.
    clients = Enum.map(clients, &GroupRun.move(&1, @proceed))
    infestation_status(zone, 1005, :succeeded)
    infestation_status(zone, 228, :active)
    advance(zone, 228, 3)
    infestation_status(zone, 228, :succeeded)
    infestation_status(zone, 1438, :active)
    clients = Enum.map(clients, &GroupRun.move(&1, @cargo_bay))
    infestation_status(zone, 1007, :active)
    advance(zone, 1007, 6)
    advance(zone, 1006)
    clients = Enum.map(clients, &GroupRun.move(&1, @medbay_door))
    infestation_status(zone, 1438, :succeeded)
    infestation_status(zone, 230, :active)
    advance(zone, 230)
    # (the attack on the medbay is the veteran mission's: activated here to meet its fiends on normal)
    :ok = Instance.activity(zone, {:activate, @infestation_event, 4698})
    clients = Enum.map(clients, &GroupRun.move(&1, wl(16_400)))

    # -- The Lashing Fiend (a Lashing Terror on normal), the last of the attack's three sets: the two before it go down
    # first. Slashing Frenzy (5 s), Tainted Frenzy (9.5 s), Fetid Gnash (14 s), each a telegraph at the one it fights.
    assert until(
             fn ->
               for c <- GroupRun.alive(zone, [@scuttling_shredder, @lashing_horror]),
                   do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)

               GroupRun.alive(zone, @lashing_fiend) != []
             end,
             "the attack's last set",
             300
           )

    [fiend] = wait_alive(zone, [@lashing_fiend])
    f_guid = fiend.entity.guid
    kit = [39_866, 72_400, 72_401]

    {clients, seen} =
      BossWire.pull_and_watch(clients, f_guid, fiend.entity.position, 25_000,
        distance: 3.0,
        for: kit
      )

    BossWire.assert_cast(seen, f_guid, kit, "the Lashing Fiend")
    BossWire.assert_hurt(seen, f_guid, group, "the Lashing Fiend", BossWire.autos(@lashing_fiend))

    for c <- GroupRun.alive(zone, @lashing_fiend),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)

    infestation_status(zone, 4698, :succeeded)

    # -- The Cyclopean Parasite: Corrosive Filth (5 s), Muck Rake (9.5 s), Splattering Slime (14 s) at the one it
    # fights, and Burrowing Assault (18.5 s), its own, at a player; Splattering Slime lands through a unit (56572).
    infestation_status(zone, 1500, :active)
    [parasite] = wait_alive(zone, [@parasite])
    p_guid = parasite.entity.guid
    kit = [57_878, 57_744, 57_008, 38_501]

    done? = fn per_client -> Enum.all?(per_client, &(kit -- BossWire.cast_ids(&1, p_guid) == [])) end

    clients = BossWire.gather(clients, parasite.entity.position, 4.0)
    [leader | members] = clients
    leader = damage(leader, p_guid, 1)
    {clients, seen} = BossWire.watch([leader | members], 35_000, done?)
    {clients, more} = BossWire.watch(clients, 4_000)
    seen = Enum.zip_with(seen, more, &(&1 ++ &2))
    BossWire.assert_cast(seen, p_guid, kit, "the Cyclopean Parasite")
    BossWire.assert_created(seen, [56_572], "Splattering Slime's landing")
    BossWire.assert_hurt(seen, p_guid, group, "the Cyclopean Parasite", BossWire.autos(@parasite))

    # (the six Lumbering Parasites of the way back, 229, are a main objective too: counted here, not fought)
    advance(zone, 229, 6)
    advance(zone, 4699, 6)

    for c <- GroupRun.alive(zone, @parasite),
        do: Instance.damage_creature(zone, c.entity.guid, killer, 100_000_000)

    until(
      fn -> match?(%{status: :success}, GroupRun.public_event(zone, @infestation_event)) end,
      "event 95",
      300
    )

    Enum.each(clients, &TestClient.close/1)
  end

  defp wl(id) do
    {:ok, w} = BezgelorData.get_world_location(id)
    {w.position0 / 1, w.position1 / 1, w.position2 / 1}
  end

  defp advance(zone, id, n \\ 1),
    do: assert(:ok = Instance.activity(zone, {:advance, @infestation_event, id, n}))

  defp infestation_status(zone, id, wanted),
    do:
      until(
        fn -> GroupRun.objective_status(zone, @infestation_event, id) == wanted end,
        "objective #{id} #{wanted}: #{inspect(GroupRun.objective_status(zone, @infestation_event, id))}"
      )

  # Each client stands on a live Channeler; a Lightning Strike that lands on one breaks its barrier (it is no
  # longer invulnerable) and the leader kills it. Until the four are dead (phase 3).
  defp break_channelers(zone, clients, bw_guid, rounds \\ 0) do
    live = GroupRun.alive(zone, [@channeler])

    cond do
      live == [] or BossWire.state_of(zone, bw_guid, "Blade").phase == 3 ->
        clients

      rounds > 120 ->
        flunk("the Channelers' barriers did not break (#{length(live)} left)")

      true ->
        posts = Enum.map(live, & &1.entity.position)

        clients =
          clients
          |> Enum.with_index()
          |> Enum.map(fn {c, i} -> GroupRun.move(c, Enum.at(posts, rem(i, length(posts)))) end)

        {clients, _} = BossWire.watch(clients, 500)
        [leader | members] = clients

        leader =
          Enum.reduce(live, leader, fn c, l ->
            if flags(zone, c.entity.guid)[:invulnerable] == false,
              do: damage(l, c.entity.guid, 100),
              else: l
          end)

        break_channelers(zone, [leader | members], bw_guid, rounds + 1)
    end
  end
end
