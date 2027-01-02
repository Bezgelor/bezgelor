defmodule BezgelorWorld.E2E.StormtalonKillSessionTest do
  @moduledoc """
  GitHub #2408: at Stormtalon's kill two of five clients went back to the login screen about
  ten seconds later, with no error on the server. Production's run (event 145): five players
  matched by the group finder, cleared in 1522 s with the 40-minute timer bonus, a silver medal
  (tier 2), the rotation bonus of content 12 (3 500 essence on AccountCurrency 16), the match
  closing in 300 s.

  This runs that sequence with five headless clients over the wire: a party of five (Warrior,
  Medic, Esper, Engineer, Spellslinger) queues for Stormtalon's Lair, one of them enters only
  after Blade-Wind has died (a late joiner), two challenges are lost (so the group's medal
  points are 7 300, silver, as in production), and one stays outside the arena at
  the kill. From the kill on, every message each client gets for twelve seconds goes through the
  client oracle (`BezgelorProtocol.ClientOracle`, unsampled), and each connection must still be
  open at the end.

  The rotation bonus the zone pays at the kill is the rotation of the moment the test runs. The
  production payment (3 500 on AccountCurrency 16, content 12) is claimed for each player with
  the clock set to a period whose content-12 offer is exactly that (`Rotations.claim/4` takes
  `now`), its messages encoded and read by the oracle, and a second claim pays nothing.
  """
  use BezgelorDb.DataCase

  import Bitwise

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{ClientOracle, PacketReader, PacketWriter, TcpListener}
  alias BezgelorProtocol.Packets.World.{ServerAccountCurrencyGrant, ServerRewardRotationLockedAdd}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Rewards.Rotations
  alias BezgelorWorld.Scripts.StormtalonsLair
  alias BezgelorWorld.Zone.Instance

  @moduletag :client_oracle
  @moduletag timeout: 900_000

  @position {4150.8, -724.1, -5382.8}
  @world 382
  @dungeon_map 10
  @event 145
  # Warrior (tank), Medic (healer), Esper, Engineer, Spellslinger (damage). The fourth, the
  # Engineer, is the late joiner; the fifth stays outside the arena at the kill.
  @classes [1, 4, 3, 2, 7]
  @late 4
  @outside 5
  @arena {54.27, -11.57, 257.23}
  # From the kill on, how long every message is collected and checked.
  @after_kill_ms 12_000
  # Stormtalon's Lightning Strike damage proxy (Lightning Reflexes, objective 2382).
  @lightning_strike 39_596
  # Aethros's Twister damage proxy (Tornado Chasing, objective 844).
  @twister_hit 39_648
  @essence_currency 16
  @rotation_content 12

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_stormtalon_kill_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_stormtalon_kill_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_stormtalon_kill_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)

      :sys.replace_state(BezgelorWorld.Matching.Manager, fn s ->
        %{s | core: BezgelorWorld.Matching.Core.new()}
      end)

      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({class, n} <- Enum.with_index(@classes, 1), do: player("Kill", n, class))}
  end

  defp player(prefix, n, class) do
    {x, y, z} = @position
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(
          Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}),
          1
        )

    suffix =
      System.unique_integer([:positive])
      |> Integer.to_string()
      |> String.to_charlist()
      |> Enum.map(&(&1 + 49))
      |> to_string()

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

  # The way in is sampled (the first 3 distinct packets of each message, then one in 25); the
  # kill is not (`unsampled/1`).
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

    select =
      PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()

    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 60_000)
    loaded(client)
  end

  defp loaded(client), do: client |> loaded_keeping() |> TestClient.clear()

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
    {client, band(low + high * 256, 0x7FFF)}
  end

  defp invite(leader, member, member_name) do
    invite =
      PacketWriter.new()
      |> PacketWriter.write_wide_string(member_name)
      |> PacketWriter.write_wide_string("")
      |> PacketWriter.to_binary()

    leader = TestClient.send_packet(leader, :client_group_invite, invite)

    {member, <<group::little-64, _::bits>>} =
      TestClient.expect(member, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    member = TestClient.send_packet(member, :client_group_invite_response, response)
    {member, _} = TestClient.expect(member, :server_group_join)
    {leader, _} = TestClient.expect(leader, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {leader, member}
  end

  defp select(client, guid),
    do: TestClient.send_packet(client, :client_entity_select, <<guid::little-32>>)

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

  defp alive(zone, ids) do
    ids = List.wrap(ids)

    zone
    |> Instance.creatures_in_range({0.0, 0.0, 150.0}, 2_000.0, false)
    |> Enum.filter(&(&1.entity.creature_id in ids and &1.ai.state != :dead))
  end

  defp wait_alive(zone, ids, n \\ 1) do
    Enum.find_value(1..60, fn _ ->
      list = alive(zone, ids)
      if length(list) >= n, do: list, else: Process.sleep(100) && nil
    end) || flunk("no live #{inspect(ids)}")
  end

  defp script_of(zone, guid, module) do
    Instance.scripts(zone, :list) |> Enum.find(&(&1.owner == guid and &1.module == module))
  end

  defp state_of(zone, guid, module) do
    {:ok, state} = Instance.scripts(zone, {:state, script_of(zone, guid, module).id})
    state
  end

  defp trigger(zone, guid, module, hook, args),
    do: Instance.scripts(zone, {:trigger, script_of(zone, guid, module).id, hook, args})

  defp map_script(zone),
    do: Enum.find(Instance.scripts(zone, :list), &(&1.module == StormtalonsLair))

  defp until(fun, what) do
    Enum.find_value(1..100, fn _ -> fun.() || (Process.sleep(100) && nil) end) ||
      flunk("timed out waiting for #{what}")
  end

  defp damage(client, guid, pct), do: client |> select(guid) |> chat("!script damage #{pct}")

  defp event_objective(zone, id) do
    case Instance.scripts(zone, :public_events)[@event] do
      %{objective_states: states} -> Enum.find_value(states, &(&1.id == id && &1.status))
      _ -> nil
    end
  end

  defp zone_of(character_ids) do
    _ = Instances.Manager.call(:list)

    keys =
      for id <- character_ids,
          do: Enum.find_value(Instances.list(), &(Map.has_key?(&1.occupants, id) && &1.key))

    assert [{@world, instance_id}] = Enum.uniq(keys)
    {@world, instance_id}
  end

  # The fights are driven by GM damage; health is raised so nobody falls to the bosses' swings.
  defp sturdy(zone, character_id) do
    :ok =
      Instance.update_entity(
        zone,
        BezgelorCore.EntityId.player(character_id),
        &%{&1 | health: 50_000_000, max_health: 50_000_000}
      )
  end

  defp unsampled(client) do
    %{client | sample: nil, oracle_skip: [], oracle?: false}
    |> TestClient.timestamps()
    |> TestClient.clear()
  end

  defp rejected({opcode, payload}) when is_atom(opcode) do
    case ClientOracle.accepts?(opcode, payload) do
      :ok -> nil
      why -> why
    end
  end

  defp rejected({opcode, _payload}), do: {:error, "unknown opcode #{inspect(opcode)}"}

  test "five clients matched into Stormtalon's Lair: every message from the kill to twelve seconds after it is read whole, and nobody is dropped",
       ctx do
    assert ClientOracle.available?(), "the client oracle is not available"

    players = ctx.players
    [p1 | others] = players
    leader = enter(ctx.port, p1)
    members = for p <- others, do: enter(ctx.port, p)

    {leader, members} =
      Enum.zip(members, others)
      |> Enum.reduce({leader, []}, fn {m, p}, {leader, acc} ->
        {leader, m} = invite(leader, m, p.character.name)
        {leader, acc ++ [m]}
      end)

    # The group finder: queue as a party, role check, ready check, MatchJoined, ChangeWorld.
    leader =
      TestClient.send_packet(leader, :client_matching_queue_party, queue_payload(@dungeon_map))

    {leader, _} = TestClient.expect(leader, :server_matching_role_check_started)

    members =
      for m <- members, do: elem(TestClient.expect(m, :server_matching_role_check_started), 0)

    all =
      for {c, p} <- Enum.zip([leader | members], players) do
        TestClient.send_packet(
          c,
          :client_matching_role_check_response,
          role_response(role_of(p.character.class))
        )
      end

    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_queue_join, 15_000), 0)
    all = for c <- all, do: elem(TestClient.expect(c, :server_matching_match_ready, 15_000), 0)

    all =
      for c <- all, do: TestClient.send_packet(c, :client_matching_match_ready_response, <<1>>)

    all =
      for c <- all do
        {c, @world} = change_world(c)
        {c, _} = TestClient.expect(c, :server_instance_settings)
        c
      end

    # Four load at once; the late joiner stays on its loading screen until Blade-Wind is dead.
    indexed = Enum.with_index(all, 1)

    all =
      for {c, n} <- indexed do
        if n == @late do
          c
        else
          c = loaded_keeping(c)
          {c, _} = TestClient.expect(c, :server_matching_match_entered, 15_000)
          c
        end
      end

    early = for {p, n} <- Enum.with_index(players, 1), n != @late, do: p.character.id
    zone = zone_of(early)
    for id <- early, do: sturdy(zone, id)

    assert until(
             fn ->
               match?(%{@event => %{status: :active}}, Instance.scripts(zone, :public_events))
             end,
             "event 145"
           )

    # -- Blade-Wind: the barrier, a strike on each Channeler, then them, then him.
    [bw] = wait_alive(zone, [17_160])
    {bx, by, bz} = bw.entity.position
    bw = bw.entity.guid

    all =
      for {c, n} <- Enum.with_index(all, 1),
          do: if(n == @late, do: c, else: move(c, {bx + 12.0, by, bz}))

    [leader | rest] = all
    blade_wind = StormtalonsLair.BladeWind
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

    # The late joiner comes in now: the event already has four members and a boss down.
    late_p = Enum.at(players, @late - 1)
    late = Enum.at(rest, @late - 2)
    late = loaded_keeping(late)
    {late, _} = TestClient.expect(late, :server_matching_match_entered, 15_000)
    assert zone_of([late_p.character.id]) == zone
    sturdy(zone, late_p.character.id)

    assert until(
             fn -> match?(%{members: 5}, Instance.scripts(zone, :public_events)[@event]) end,
             "the late joiner in the event"
           )

    rest = List.replace_at(rest, @late - 2, late)

    # -- the miniboss, then Aethros (two Air Shifts with their Gusts and Tempests).
    [mini] = wait_alive(zone, [24_474, 33_361])
    leader = damage(leader, mini.entity.guid, 100)
    [ae] = wait_alive(zone, [17_166])
    ae = ae.entity.guid
    aethros = StormtalonsLair.Aethros

    leader =
      Enum.reduce([26, 50], leader, fn pct, leader ->
        leader = damage(leader, ae, pct)
        until(fn -> state_of(zone, ae, aethros).stage == :gusts end, "Air Shift")

        leader =
          Enum.reduce(wait_alive(zone, [17_316], 3), leader, fn g, l ->
            damage(l, g.entity.guid, 100)
          end)

        until(fn -> state_of(zone, ae, aethros).stage == :tempest end, "Tempest")
        {leader, _} = TestClient.expect(leader, :server_movement_control, 10_000)
        trigger(zone, ae, aethros, :on_interrupted, [[39_682]])
        until(fn -> state_of(zone, ae, aethros).stage == :fight end, "Tempest broken")
        leader
      end)

    leader = damage(leader, ae, 100)
    until(fn -> event_objective(zone, 313) == :succeeded end, "objective 313")

    # -- Stormtalon: the leader walks in and he is summoned.
    {x, y, z} = @arena
    leader = move(leader, {x + 5.0, y, z})
    [st] = wait_alive(zone, [17_163])
    st = st.entity.guid
    stormtalon = StormtalonsLair.Stormtalon

    leader =
      Enum.reduce([14, 26], leader, fn pct, leader ->
        leader = damage(leader, st, pct)
        trigger(zone, st, stormtalon, :on_signal, ["static_wave", nil])
        until(fn -> state_of(zone, st, stormtalon).wave end, "Static Wave")
        Process.sleep(3_000)
        trigger(zone, st, stormtalon, :on_interrupted, [[39_681]])
        until(fn -> not state_of(zone, st, stormtalon).wave end, "Static Wave broken")
        leader
      end)

    # Two challenges are lost: a Lightning Strike lands on a player (Lightning Reflexes, 2382)
    # and a tornado catches one (Tornado Chasing, 844), 400 points each. With the bosses, the
    # miniboss, the timer bonus, Kill Enemies and the other challenges the group has 7 300
    # points: silver (6 000 to 7 599), as production's run had.
    target = [BezgelorCore.EntityId.player(p1.character.id)]

    for spell <- [@lightning_strike, @twister_hit],
        do:
          Instance.scripts(
            zone,
            {:trigger, map_script(zone).id, :on_creature_spell, [st, spell, target]}
          )

    until(fn -> event_objective(zone, 2382) == :failed end, "Lightning Reflexes lost")
    until(fn -> event_objective(zone, 844) == :failed end, "Tornado Chasing lost")

    # The trash a real run kills on the way: Kill Enemies (5343, 2 000 points) done, one kill at a
    # time, as the map script credits each.
    Enum.find(1..500, fn _ ->
      :ok = Instance.activity(zone, {:advance, @event, 5343, 1})
      event_objective(zone, 5343) == :succeeded
    end) || flunk("Kill Enemies never completed")

    leader = damage(leader, st, 11)
    until(fn -> state_of(zone, st, stormtalon).eye end, "Eye of the Storm")

    # Everyone but the fifth walks to the boss; the fifth stays outside the arena.
    rest =
      for {c, n} <- Enum.with_index(rest, 2),
          do: if(n == @outside, do: c, else: move(c, {x + 5.0, y, z}))

    # -- the kill: from here every message is checked, for every client, but only after the twelve
    # seconds: the oracle answers one at a time, and a client waiting for it leaves the rest of its
    # messages unread when the time is up, the event's end among them. What each client has not
    # read yet (the fight so far) is read first, so the kill's messages are the ones after it.
    all =
      [leader | rest]
      |> Enum.map(fn c -> Task.async(fn -> c |> TestClient.collect(3_000) |> elem(0) end) end)
      |> Task.await_many(300_000)
      |> Enum.map(&unsampled/1)

    [leader | rest] = all
    leader = damage(leader, st, 100)
    killed_at = System.monotonic_time(:millisecond)

    # Every client is read at the same time for twelve seconds after the kill.
    all =
      [leader | rest]
      |> Enum.map(fn c ->
        Task.async(fn ->
          left = @after_kill_ms - (System.monotonic_time(:millisecond) - killed_at)
          {c, _} = TestClient.collect(c, max(left, 0))
          c
        end)
      end)
      |> Task.await_many(@after_kill_ms + 120_000)

    sequences =
      for {c, p} <- Enum.zip(all, players), into: %{} do
        {c, arrivals} = TestClient.take_arrivals(c)
        {p.character.id, %{inbox: c.inbox, arrivals: arrivals}}
      end

    # The event ended in success, silver for all five.
    %{status: :success, medals: medals} = Instance.scripts(zone, :public_events)[@event]
    assert map_size(medals) == 5, "a medal for each of the five: #{inspect(medals)}"
    assert Enum.all?(Map.values(medals), &(&1 == 2)), "each one's medal: #{inspect(medals)}"

    for p <- players do
      %{inbox: inbox} = sequences[p.character.id]
      name = p.character.name
      opcodes = Enum.map(inbox, &elem(&1, 0))

      # The kill's messages: the event's end at tier 2, MatchFinished.
      assert [end_payload] = for({:server_public_event_end, b} <- inbox, do: b),
             "#{name}: one event end: #{inspect(opcodes)}"

      assert %{event_id: @event, reason: 1, reward_tier: 2, unread_bits: unread} =
               decode_end(end_payload)

      assert unread in 0..7

      assert :server_matching_match_finished in opcodes,
             "#{name}: no MatchFinished: #{inspect(opcodes)}"
    end

    # The match closes 300 s after it finished (the finder's close timer).
    assert [%{closes_in_ms: closes_in}] =
             for(
               m <- BezgelorWorld.Matching.Manager.call(:snapshot).matches,
               m.status == :finished,
               do: m
             )

    assert BezgelorWorld.Matching.Rules.close_after_finish_ms() == 300_000
    assert closes_in in (300_000 - @after_kill_ms - 120_000)..300_000
    assert Instance.scripts(zone, :errors) == []

    # Nobody was dropped: each socket still reads (a closed one fails the collect) and each
    # player's connection process is alive, twelve seconds after the kill.
    for {c, p} <- Enum.zip(all, players) do
      {_c, _} = TestClient.collect(c, 300)

      assert %{connection_pid: pid} =
               BezgelorWorld.WorldManager.get_session_by_character(p.character.id)

      assert Process.alive?(pid), "#{p.character.name}'s connection closed"
    end

    # Every one of the kill's messages is read whole by the client's own parser. Asked here, after
    # everything that looks at a clock; identical bytes are asked once.
    verdicts =
      for packet <- all |> Enum.flat_map(& &1.inbox) |> Enum.uniq(), into: %{} do
        {packet, rejected(packet)}
      end

    for {c, p} <- Enum.zip(all, players) do
      failures =
        for {op, bin} = packet <- Enum.uniq(c.inbox),
            why = verdicts[packet],
            do: {op, byte_size(bin), why}

      assert failures == [], "#{p.character.name}: the client rejects #{inspect(failures)}"
    end

    # The zone already paid this period's bonus at the kill (or had none to pay): a second
    # claim now pays nothing.
    for p <- players, do: assert(Rotations.claim(p.character.id, p.account.id, @event) == :none)

    # The production payment and its second claim, with the clock on a period that pays it.
    now = production_rotation_period()

    for p <- players do
      assert {:ok, packets} = Rotations.claim(p.character.id, p.account.id, @event, now)

      assert [%ServerAccountCurrencyGrant{type: @essence_currency} = grant] =
               for(%ServerAccountCurrencyGrant{} = g <- packets, do: g)

      assert grant.signature_bonus + grant.essence_bonus > 0

      assert Enum.any?(packets, &match?(%ServerRewardRotationLockedAdd{}, &1))

      for %module{} = packet <- packets do
        payload = ClientOracle.encode(module, packet)

        assert :ok = ClientOracle.accepts?(module.opcode(), payload),
               "#{module.opcode()} (#{byte_size(payload)} bytes) is not read whole"
      end

      assert Rotations.claim(p.character.id, p.account.id, @event, now) == :none
    end

    # The clients close; their sessions end while the test still owns the database.
    Enum.each(all, &TestClient.close/1)

    for p <- players do
      assert until(
               fn ->
                 BezgelorWorld.WorldManager.get_session_by_character(p.character.id) == nil
               end,
               "#{p.character.name}'s session to end"
             )
    end
  end

  # The first two-hour period from 2026-12-16 whose content-12 offer pays essence on
  # AccountCurrency 16 and has no item row (which would pay a second grant).
  defp production_rotation_period do
    start = DateTime.to_unix(~U[2026-12-16 00:00:00Z])

    Enum.find_value(0..400, fn i ->
      now = DateTime.from_unix!(start + i * 7_200)

      rows =
        for {type, list} <- Rotations.all(),
            list != [],
            row <- Rotations.offer(type, list, now),
            row.content_id == @rotation_content,
            do: row

      essence =
        Enum.find_value(rows, fn
          %{reward_type: 2, reward_id: id} ->
            case BezgelorData.Store.get_reward_rotation_essence(id) do
              {:ok, %{accountCurrencyTypeId: currency}} -> currency
              _ -> nil
            end

          _ ->
            nil
        end)

      if essence == @essence_currency and not Enum.any?(rows, &(&1.reward_type == 1)), do: now
    end) || flunk("no period pays content 12's essence on AccountCurrency 16")
  end

  # ServerPublicEventEnd as the client reads it (Msg_00d6_ServerPublicEventEnd_unpack).
  defp decode_end(payload) do
    r = PacketReader.new(payload)
    {event_id, r} = bits(r, 14)
    {reason, r} = bits(r, 32)
    {_elapsed, r} = bits(r, 32)
    r = skip_stats(r)
    r = skip_list(r, fn r -> r |> bits(14) |> elem(1) |> skip_stats() end)

    r =
      skip_list(r, fn r ->
        {_, r} = bits(r, 14 + 32)
        {_, r} = bits(r, 14)
        {_, r} = bits(r, 64)
        {_, r} = bits(r, 64)
        skip_stats(r)
      end)

    r = skip_list(r, fn r -> r |> bits(15) |> elem(1) |> bits(32) |> elem(1) end)
    {tier, r} = bits(r, 32)
    {_type, r} = bits(r, 32)
    {_, r} = bits(r, 32)
    {_, r} = bits(r, 32)
    {_, r} = bits(r, 32)

    %{
      event_id: event_id,
      reason: reason,
      reward_tier: tier,
      unread_bits: (byte_size(payload) - r.byte_pos) * 8 - r.bit_pos
    }
  end

  defp bits(r, n) when n > 32 do
    {_, r} = bits(r, 32)
    bits(r, n - 32)
  end

  defp bits(r, n) do
    {:ok, v, r} = PacketReader.read_bits(r, n)
    {v, r}
  end

  defp skip_stats(r) do
    {_mask, r} = bits(r, 32)
    {count, r} = bits(r, 5)
    Enum.reduce(1..count//1, r, fn _, r -> elem(bits(r, 32), 1) end)
  end

  defp skip_list(r, fun) do
    {count, r} = bits(r, 32)
    Enum.reduce(1..count//1, r, fn _, r -> fun.(r) end)
  end

  defp role_of(1), do: 1
  defp role_of(4), do: 2
  defp role_of(_), do: 4

  defp queue_payload(map_id) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(7, 32)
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
end
