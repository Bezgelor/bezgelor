defmodule BezgelorWorld.E2E.StormtalonsLairSessionTest do
  @moduledoc """
  Stormtalon's Lair end to end with five headless clients (Wave E, Level 3):
  they log in, group up, enter the group's instance of world 382 by command,
  and clear it: Blade-Wind (his barrier phase and the four Channelers), the
  miniboss of the run, Aethros (both Air Shifts, Gusts, Tempests), the walk
  into the arena that summons Stormtalon, his Static Waves and the Eye of the
  Storm. Public event 145 ends in success with a medal; the leader leaves by
  the exit portal (ClientEntityInteract on Creature2 40770).

  The bosses are brought down with the GM damage command on the selected
  unit (`!script damage`); the mechanics that need a strike or an interrupt
  (a Lightning Strike landing on a Channeler, a Kick breaking Tempest or
  Static Wave) are triggered on the zone's scripts. The real fights, with
  every ability on both sides, are the encounter simulator's
  (`test/encounter_sim/`). The clients' packets are checked by the client
  oracle, sampled (`TestClient.oracle_sample/3`: the first 3 distinct
  packets of each message, then one in 25).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{GroupRun, Instances, TestClient}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @position {4150.8, -724.1, -5382.8}
  @world 382
  @dungeon_map 10
  # Warrior (tank), Medic (healer), Esper, Stalker, Spellslinger (damage).
  @classes [1, 4, 3, 5, 7]
  @arena {54.27, -11.57, 257.23}

  # Event 145's objectives as the group reaches them (`reveal`): open on entry (the client's initial ones, and the Pell
  # kill objectives of `at_start`), the boss challenges (opened with their boss's objective) and the placed optionals.
  @on_entry [539, 3201, 5343, 842, 557, 843]
  @stormchaser 2380
  @aethros_challenges [844, 2381]
  @lightning_reflexes 2382
  @challenges [@stormchaser, @lightning_reflexes | @aethros_challenges]
  @placed [464, 559]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_stormtalon_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_stormtalon_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_stormtalon_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({class, n} <- Enum.with_index(@classes, 1), do: player("Storm", n, class))}
  end

  defp player(prefix, n, class) do
    {x, y, z} = @position
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix = System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: class,
        level: 20,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x + n * 2.0,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.oracle_sample(3, 25)
      |> TestClient.skip_oracle([:server_item_add])
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    loaded(client)
  end

  defp loaded(client), do: client |> loaded_keeping() |> TestClient.clear()

  # (the finder's messages that came on the way are looked for later: the inbox is kept)
  defp loaded_keeping(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 120_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp chat(client, text) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_wide_string(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(0)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_chat, payload)
    Process.sleep(150)
    client
  end

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 60_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp invite(leader, member, member_name) do
    invite = PacketWriter.new() |> PacketWriter.write_wide_string(member_name) |> PacketWriter.write_wide_string("") |> PacketWriter.to_binary()
    leader = TestClient.send_packet(leader, :client_group_invite, invite)
    {member, <<group::little-64, _::bits>>} = TestClient.expect(member, :server_group_invite_received)

    response = PacketWriter.new() |> PacketWriter.write_uint64(group) |> PacketWriter.write_bits(1, 1) |> PacketWriter.write_uint32(0) |> PacketWriter.to_binary()
    member = TestClient.send_packet(member, :client_group_invite_response, response)
    {member, _} = TestClient.expect(member, :server_group_join)
    {leader, _} = TestClient.expect(leader, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {leader, member}
  end

  defp select(client, guid), do: TestClient.send_packet(client, :client_entity_select, <<guid::little-32>>)

  defp move(client, {x, y, z}) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1000)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(2, 5)
      |> PacketWriter.write_vector3({x, y, z})
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_entity_command, payload)
    Process.sleep(100)
    client
  end

  defp interact(client, unit, type) do
    payload = PacketWriter.new() |> PacketWriter.write_uint32(unit) |> PacketWriter.write_bits(type, 7) |> PacketWriter.to_binary()
    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  # Server-side views (as the other e2e tests do): creatures, script state, triggers.
  defp alive(zone, ids) do
    ids = List.wrap(ids)

    zone
    |> Instance.creatures_in_range({0.0, 0.0, 150.0}, 2_000.0, false)
    |> Enum.filter(&(&1.entity.creature_id in ids and &1.ai.state != :dead))
  end

  defp wait_alive(zone, ids, n \\ 1) do
    Enum.find_value(1..60, fn _ ->
      list = alive(zone, ids)
      if length(list) >= n, do: list, else: (Process.sleep(100) && nil)
    end) || flunk("no live #{inspect(ids)}")
  end

  defp script_of(zone, guid, module) do
    Instance.scripts(zone, :list) |> Enum.find(&(&1.owner == guid and &1.module == module))
  end

  defp state_of(zone, guid, module) do
    {:ok, state} = Instance.scripts(zone, {:state, script_of(zone, guid, module).id})
    state
  end

  defp trigger(zone, guid, module, hook, args), do: Instance.scripts(zone, {:trigger, script_of(zone, guid, module).id, hook, args})

  defp until(fun, what) do
    Enum.find_value(1..100, fn _ -> fun.() || (Process.sleep(100) && nil) end) || flunk("timed out waiting for #{what}")
  end

  defp damage(client, guid, pct) do
    client |> select(guid) |> chat("!script damage #{pct}")
  end

  defp event_objective(zone, id) do
    case Instance.scripts(zone, :public_events)[145] do
      %{objective_states: states} -> Enum.find_value(states, &(&1.id == id && &1.status))
      _ -> nil
    end
  end

  defp assert_statuses(zone, ids, status, why) do
    wrong = for id <- ids, (s = event_objective(zone, id)) != status, do: {id, s}
    assert wrong == [], "#{why}: expected #{status}, got #{inspect(wrong)}"
  end

  # The five go in, however they got there: in the group's instance of world 382 with the event
  # running, health raised so the group survives the bosses' swings (the fights are driven by GM damage).
  defp instance_zone(ctx) do
    _ = Instances.Manager.call(:list)
    ids = Enum.map(ctx.players, & &1.character.id)
    keys = for id <- ids, do: Enum.find_value(Instances.list(), &(Map.has_key?(&1.occupants, id) && &1.key))
    assert [{@world, instance_id}] = Enum.uniq(keys)
    zone = {@world, instance_id}

    for id <- ids, do: :ok = Instance.update_entity(zone, BezgelorCore.EntityId.player(id), &%{&1 | health: 50_000_000, max_health: 50_000_000})

    assert until(fn -> match?(%{145 => %{status: :active}}, Instance.scripts(zone, :public_events)) end, "event 145")
    zone
  end

  # The whole run, from the instance start to the event's end: every member is told (with a medal)
  # and paid (ServerExperienceGained, ExpReason PublicEvent).
  defp clear(zone, players, leader, members) do
    map = BezgelorWorld.Scripts.StormtalonsLair

    # The tracker as the group gets there (event 145 reveals its objectives): on entry the Pell kill objectives and
    # the client's initial ones, but no boss challenge, no prisoner cages and no launch pads.
    {leader, _} = TestClient.collect(leader, 2_500)
    assert_statuses(zone, @on_entry, :active, "objectives open on entry")
    assert_statuses(zone, @challenges ++ @placed, :inactive, "objectives closed on entry")

    # -- Blade-Wind: 59%, the barrier; a strike on each Channeler, then them, then him.
    [bw] = wait_alive(zone, [17_160])
    {bx, by, bz} = bw.entity.position
    bw = bw.entity.guid
    # The group walks to him first: the instance start is 167 m from him, and a stationary boss
    # (cast range 100 m) drops a target beyond its reach and evades the moment the fight starts
    # (docs/research/2026-10-25-stormtalon-blade-wind-stall.md).
    [leader | members] = Enum.map([leader | members], &move(&1, {bx + 12.0, by, bz}))
    blade_wind = BezgelorWorld.Scripts.StormtalonsLair.BladeWind
    leader = damage(leader, bw, 41)
    until(fn -> state_of(zone, bw, blade_wind).phase == 2 end, "Blade-Wind's barrier phase")

    leader =
      Enum.reduce(alive(zone, [17_173]), leader, fn c, leader ->
        trigger(zone, bw, blade_wind, :on_timer, [:strike_land, c.entity.position])
        Process.sleep(200)
        damage(leader, c.entity.guid, 100)
      end)

    until(fn -> state_of(zone, bw, blade_wind).phase == 3 end, "Blade-Wind's last phase")
    leader = damage(leader, bw, 100)
    until(fn -> event_objective(zone, 312) == :succeeded end, "objective 312")
    # Blade-Wind's challenge opened with him (and held); Aethros's two open with his objective, Stormtalon's not yet.
    assert event_objective(zone, @stormchaser) in [:active, :succeeded], "Stormchaser did not open with Blade-Wind"
    until(fn -> Enum.all?(@aethros_challenges, &(event_objective(zone, &1) == :active)) end, "Aethros's challenges with his objective")
    assert event_objective(zone, @lightning_reflexes) == :inactive, "Lightning Reflexes opened before Stormtalon"

    # -- the miniboss of this run.
    [mini] = wait_alive(zone, [24_474, 33_361])
    leader = damage(leader, mini.entity.guid, 100)

    # -- Aethros: two Air Shifts with their Gusts and Tempests.
    [ae] = wait_alive(zone, [17_166])
    ae = ae.entity.guid
    aethros = BezgelorWorld.Scripts.StormtalonsLair.Aethros

    leader =
      Enum.reduce([26, 50], leader, fn pct, leader ->
        leader = damage(leader, ae, pct)
        until(fn -> state_of(zone, ae, aethros).stage == :gusts end, "Air Shift")
        leader = Enum.reduce(wait_alive(zone, [17_316], 3), leader, fn g, l -> damage(l, g.entity.guid, 100) end)
        until(fn -> state_of(zone, ae, aethros).stage == :tempest end, "Tempest")
        # Tempest pulls the group to him: the server carries the leader's unit (control taken, the
        # position, control given back) and ignores its movement until the client acknowledges the
        # control, as the game client does at once (`TestClient` answers when it reads the message).
        {leader, _} = TestClient.expect(leader, :server_movement_control, 10_000)
        trigger(zone, ae, aethros, :on_interrupted, [[39_682]])
        until(fn -> state_of(zone, ae, aethros).stage == :fight end, "Tempest broken")
        leader
      end)

    leader = damage(leader, ae, 100)
    until(fn -> event_objective(zone, 313) == :succeeded end, "objective 313")

    # -- the arena: the leader walks in (ClientEntityCommand), Stormtalon is summoned.
    {x, y, z} = @arena
    leader = move(leader, {x + 5.0, y, z})
    [st] = wait_alive(zone, [17_163])
    st = st.entity.guid
    until(fn -> event_objective(zone, @lightning_reflexes) == :active end, "Lightning Reflexes with Stormtalon")
    stormtalon = BezgelorWorld.Scripts.StormtalonsLair.Stormtalon

    leader =
      Enum.reduce([14, 26], leader, fn pct, leader ->
        leader = damage(leader, st, pct)
        # Static Wave comes on a timer (every ~35 s), not at a health: its turn here.
        trigger(zone, st, stormtalon, :on_signal, ["static_wave", nil])
        until(fn -> state_of(zone, st, stormtalon).wave end, "Static Wave")
        Process.sleep(3_000)
        trigger(zone, st, stormtalon, :on_interrupted, [[39_681]])
        until(fn -> not state_of(zone, st, stormtalon).wave end, "Static Wave broken")
        leader
      end)

    leader = damage(leader, st, 11)
    until(fn -> state_of(zone, st, stormtalon).eye end, "Eye of the Storm")

    # The others walk in too, so the five stand by the boss when he falls (his loot is the group's who are near).
    members = Enum.map(members, &move(&1, {x + 5.0, y, z}))
    {levels, gold} = GroupRun.levels_and_gold(zone, players)
    final = %{guid: st, level: GroupRun.level_of(zone, st), levels: levels, gold: gold}
    leader = damage(leader, st, 100)

    # The event ends in success for every member, with a medal.
    {leader, _end} = TestClient.expect(leader, :server_public_event_end, 30_000)
    assert until(fn -> match?(%{status: :success}, Instance.scripts(zone, :public_events)[145]) end, "event 145 succeeded")
    {:ok, map_state} = Instance.scripts(zone, {:state, Enum.find(Instance.scripts(zone, :list), &(&1.module == map)).id})
    assert map_state.complete
    assert map_state.deaths == 0

    members =
      for m <- members do
        {m, _} = TestClient.expect(m, :server_public_event_end, 30_000)
        m
      end

    # Paid: every member (the leader too) gets the event's experience, and a medal is on record.
    all = [leader | members]

    all =
      for c <- all do
        {c, _} = TestClient.expect(c, :server_experience_gained, 30_000)
        c
      end

    %{medals: medals} = Instance.scripts(zone, :public_events)[145]
    assert map_size(medals) == 5, "a medal for each of the five: #{inspect(medals)}"
    assert Enum.all?(Map.values(medals), &(&1 >= 1))

    # A dungeon has no lockout (instance data: period none): nothing is saved against the five.
    for p <- players, do: assert(BezgelorDb.Instances.lockouts(p.character.id) == [])

    [leader | members] = all
    {leader, members, final}
  end

  defp group_up(leader, members, others) do
    Enum.zip(members, others)
    |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
      {leader, m} = invite(leader, m, p.character.name)
      {leader, acc ++ [m]}
    end)
  end

  test "five headless clients group up, enter Stormtalon's Lair by command and clear it", ctx do
    # A fixed loot seed (test builds only) and the live quest store: Stormtalon's drops, the rolls and the event's gear
    # are the same in every run, and the event's credits are written where the loot's are.
    GroupRun.loot_seed!(20_261_110)
    GroupRun.db_store!()
    [p1 | others] = ctx.players
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)
    {leader, members} = group_up(leader, members, others)

    # Everyone in: the group's instance of world 382.
    clients =
      for c <- [leader | members] do
        c = chat(c, "!instance enter #{@world}")
        {c, @world} = change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        loaded(c)
      end

    [leader | members] = clients
    zone = instance_zone(ctx)
    {leader, members, final} = clear(zone, ctx.players, leader, members)

    # The rewards: the event's credits and gear for each medal, then Stormtalon's own loot, rolled for and taken.
    medals = Instance.scripts(zone, :public_events)[145].medals
    {clients, paid} = GroupRun.assert_event_reward([leader | members], ctx.players, 145, medals, final.levels, final.gold)
    {[leader | members], _loot} = GroupRun.take_boss_loot(clients, ctx.players, final.guid, 17_163, final.level, paid)

    # The leader leaves by the exit portal; the others by command.
    [portal] = wait_alive(zone, [40_770])
    {px, py, pz} = portal.entity.position
    leader = move(leader, {px - 2.0, py, pz})
    leader = interact(leader, portal.entity.guid, 0x24)
    {leader, 426} = change_world(leader)
    leader = loaded(leader)

    members =
      for m <- members do
        m = chat(m, "!instance leave")
        {m, 426} = change_world(m)
        loaded(m)
      end

    Enum.each([leader | members], &TestClient.close/1)
  end

  # The group finder's way in (normal Stormtalon's Lair is matching map 10, type 1 dungeon, five
  # with one tank, one healer and three damage dealers), as a party, then the same clear.
  test "a group of five of mixed classes queues for Stormtalon's Lair as a party, is matched into it and clears it", ctx do
    [p1 | others] = ctx.players
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)
    {leader, members} = group_up(leader, members, others)
    all = [leader | members]
    roles = for p <- ctx.players, do: role_of(p.character.class)
    assert Enum.sort(roles) == [1, 2, 4, 4, 4]

    leader = TestClient.send_packet(leader, :client_matching_queue_party, queue_payload(@dungeon_map, 0, 7))
    {leader, <<roles_required>>} = TestClient.expect(leader, :server_matching_role_check_started)
    assert Bitwise.band(roles_required, 1) == 1
    members = for m <- members, do: elem(TestClient.expect(m, :server_matching_role_check_started), 0)

    all =
      for {c, r} <- Enum.zip([leader | members], roles) do
        c = TestClient.send_packet(c, :client_matching_role_check_response, role_response(r))
        c
      end

    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_queue_join, 15_000), 0)
    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_match_ready, 15_000), 0)

    all = for c <- all, do: TestClient.send_packet(c, :client_matching_match_ready_response, bit(1))
    {first, <<joined::little-16>>} = TestClient.expect(hd(all), :server_matching_match_joined, 15_000)
    assert Bitwise.band(joined, 0x3FFF) == @dungeon_map
    all = [first | tl(all)]

    all =
      for c <- all do
        {c, @world} = change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        loaded_keeping(c)
      end

    all =
      for c <- all do
        {c, _} = TestClient.expect(c, :server_matching_match_entered, 15_000)
        c
      end

    zone = instance_zone(ctx)
    [leader | members] = all
    {leader, members, _final} = clear(zone, ctx.players, leader, members)

    # The finder tells everyone the run is over; the leader leaves with the Leave button.
    all = for c <- [leader | members], do: elem(TestClient.expect(c, :server_matching_match_finished, 15_000), 0)
    [leader | members] = all
    leader = TestClient.send_packet(leader, :client_matching_match_leave, <<>>)
    {leader, _} = TestClient.expect(leader, :server_matching_match_left, 15_000)
    {leader, 426} = change_world(leader)
    leader = loaded(leader)
    Enum.each([leader | members], &TestClient.close/1)
  end

  # Tank: the Warrior; healer: the Medic; damage: the Esper, Stalker and Spellslinger.
  defp role_of(1), do: 1
  defp role_of(4), do: 2
  defp role_of(_), do: 4

  defp queue_payload(map_id, flags, roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(flags, 32)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  defp role_response(roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 5)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  defp bit(value), do: PacketWriter.new() |> PacketWriter.write_bits(value, 1) |> PacketWriter.to_binary()
end
