defmodule BezgelorWorld.E2E.SlaughterdomeSessionTest do
  @moduledoc """
  The Slaughterdome end to end with two headless clients (every packet they
  receive is checked by the real client's parser): a full 1v1 run of the arena.

  A GM starts a 1v1 with `!matching force 46 <name>` (the open 2v2 map, level
  30-49): the players take the two sides (Red, Blue), are told MatchJoined, loaded
  into one fresh instance of world 1535 and told their team, the match state and
  each team's respawns (ServerMatchingMatchPvpPoolUpdated, here 2 each). The
  forcefield doors stand at their places and open with the fight; public events
  205 and 209 start.

  Red then kills Blue three times with the default attack. The first death is
  followed by the automatic respawn (the client is sent to the map again and
  both teams are told Blue has one respawn less); the second death is followed
  by the player's own Wake Here (the client's ClientResurrectAccept); the third
  finds Blue with no respawns left: Red has won by elimination. The scoreboard
  opens (PublicEventEnd), then the finder announces the result (MatchPvpFinished:
  Red, completed; MatchFinished) and pays Prestige (60 for the win and 3 for each
  kill; 20 for the loss), both players leave with the Leave button and the match
  closes.

  A second test takes the player's own way in: both queue for the open 2v2 arena
  with the client's queue message (match type 6), the finder makes a short 1v1
  after the fill timeout, both accept, are taken in; Beta leaves the match under
  way with the Leave button: Alpha wins by forfeit, with no reward since the fight had
  only begun, and Beta can queue again at once (an open arena has no deserters).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.DayOne.Wire
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Matching.Manager
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 900_000

  @position {4150.8, -724.1, -5382.8}
  @slaughterdome 1535
  @map 46
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  @red_door {-1.0238295, -903.2668, -49.4867}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_slaughterdome_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_slaughterdome_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_slaughterdome_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :pvp_prep_ms, 600)
    Application.put_env(:bezgelor_world, :pvp_respawn_ms, 700)
    Application.put_env(:bezgelor_world, :pvp_arena_pool, 2)
    Application.put_env(:bezgelor_world, :pvp_fill_timeout_ms, 300)

    on_exit(fn ->
      for k <- [:gm_commands_for_all, :pvp_prep_ms, :pvp_respawn_ms, :pvp_arena_pool, :pvp_fill_timeout_ms],
          do: Application.delete_env(:bezgelor_world, k)

      :sys.replace_state(Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    {:ok, players: for({n, i} <- Enum.with_index(["Alpha", "Beta"]), do: player(n, i))}
  end

  defp player(prefix, i) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    suffix =
      System.unique_integer([:positive]) |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {x, y, z} = @position

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: 40,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x + i * 4.0,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  defp enter(port, p) do
    client =
      port
      |> TestClient.connect()
      |> TestClient.skip_oracle(@unchecked)
      |> TestClient.hello_realm(p.account.id, p.session_key, p.email)
      |> TestClient.send_packet(:client_character_list, <<>>)
      |> TestClient.expect(:server_character_list)
      |> elem(0)

    select = PacketWriter.new() |> PacketWriter.write_uint64(p.character.id) |> PacketWriter.to_binary()
    client = TestClient.send_packet(client, :client_character_select, select)
    {client, _} = TestClient.expect(client, :server_player_create, 30_000)
    client = loaded(client)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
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

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp eventually(fun, timeout \\ 10_000) do
    deadline = System.monotonic_time(:millisecond) + timeout

    Stream.repeatedly(fn ->
      case fun.() do
        v when v in [nil, false] ->
          Process.sleep(50)
          nil

        v ->
          v
      end
    end)
    |> Enum.find(fn v -> v != nil or System.monotonic_time(:millisecond) > deadline end)
  end

  # ClientMatchingQueue for one map of the open arena match type (6).
  defp queue_payload(map_id) do
    PacketWriter.new()
    |> PacketWriter.write_bits(6, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  defp bit(value), do: PacketWriter.new() |> PacketWriter.write_bits(value, 1) |> PacketWriter.to_binary()

  # The pool figures (two u32) of every pool message in a client's inbox so far.
  defp pools(client), do: for({:server_matching_match_pvp_pool_updated, <<a::little-32, b::little-32>>} <- client.inbox, do: {a, b})

  # Alpha stands next to Beta and punches until Beta is dead (Beta is kept at 3 HP; the punch has a cooldown).
  defp kill_beta(a, key, guid_a, guid_b, cid_b) do
    deaths = Instance.pvp_info(key).stats[cid_b].deaths
    {:ok, %{position: {x, y, z}}} = Instance.get_entity(key, guid_b)
    Instance.player_moved(key, guid_a, {x + 1.0, y, z + 1.0}, {0.0, 0.0, 0.0})
    a = TestClient.send_packet(a, :client_entity_select, <<guid_b::little-32>>)

    Enum.reduce_while(1..200, a, fn i, a ->
      if Instance.pvp_info(key).stats[cid_b].deaths > deaths do
        {:halt, a}
      else
        Instance.update_entity(key, guid_b, fn e -> if e.health > 0, do: %{e | health: 3}, else: e end)
        Process.sleep(100)
        {:cont, if(rem(i, 6) == 1, do: TestClient.send_packet(a, :client_cast_default_attack, <<1>>), else: a)}
      end
    end)
  end

  test "a full 1v1 run: the doors, the pool, two respawns (timer and Wake Here), elimination, the result, Prestige and the exit", ctx do
    [pa, pb] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)
    cid_a = pa.character.id
    cid_b = pb.character.id

    # -- the group finder: a forced match in the Slaughterdome's open 2v2 map
    a = chat(a, "!matching force #{@map} #{pb.character.name}")
    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 30_000)
    assert Bitwise.band(joined, 0x3FFF) == @map
    {b, _} = TestClient.expect(b, :server_matching_match_joined, 30_000)

    {a, @slaughterdome} = change_world(a)
    {b, @slaughterdome} = change_world(b)
    a = loaded(a)
    b = loaded(b)

    {a, _} = TestClient.expect(a, :server_matching_match_entered, 30_000)
    {b, _} = TestClient.expect(b, :server_matching_match_entered, 30_000)
    {a, <<ta, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_initial, 30_000)
    {b, <<tb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_state_initial, 30_000)
    assert Bitwise.band(ta, 3) == 0, "Alpha is Red"
    assert Bitwise.band(tb, 3) == 1, "Beta is Blue"

    # the HUD's numbers: two respawns each, sent to both
    {a, _} = TestClient.expect(a, :server_matching_match_pvp_pool_updated, 30_000)
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_pool_updated, 30_000)
    assert {2, 2} in pools(a) and {2, 2} in pools(b)

    {a, <<s1, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)
    assert Bitwise.band(s1, 7) == 1, "preparation"
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)
    {a, <<s2, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)
    assert Bitwise.band(s2, 7) == 2, "in progress"
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @slaughterdome))
    key = instance.key
    assert {:match, _} = instance.owner
    assert %{state: :in_progress, rules: :pool, pool: %{0 => 2, 1 => 2}, teams: %{^cid_a => 0, ^cid_b => 1}} = Instance.pvp_info(key)

    # -- the places: Red at the south end, Blue at the north; the forcefield doors stand and are open
    guid_a = BezgelorCore.EntityId.player(cid_a)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    {:ok, ea} = Instance.get_entity(key, guid_a)
    {:ok, eb} = Instance.get_entity(key, guid_b)
    assert elem(ea.position, 2) < -40.0, "Red starts at the south end: #{inspect(ea.position)}"
    assert elem(eb.position, 2) > 40.0, "Blue starts at the north end: #{inspect(eb.position)}"

    doors =
      key
      |> Instance.creatures_in_range(@red_door, 120.0, true)
      |> Enum.filter(&(&1.entity.creature_id == 35_296))

    assert length(doors) == 2, "both forcefield doors: #{inspect(Enum.map(doors, & &1.entity.creature_id))}"

    # -- the public events: 205 (the arena) and 209 (its 2v2 sub event) took both players
    {a, _} = TestClient.expect(a, :server_public_event_start, 30_000)
    {b, _} = TestClient.expect(b, :server_public_event_start, 30_000)
    events = Instance.scripts(key, :public_events)
    assert %{205 => %{members: 2}, 209 => %{members: 2}} = events

    # -- death 1: the automatic respawn
    a = kill_beta(a, key, guid_a, guid_b, cid_b)
    {a, _} = TestClient.expect(a, :server_matching_pvp_kill_notification, 15_000)
    {b, _} = TestClient.expect(b, :server_matching_pvp_kill_notification, 15_000)
    assert Instance.pvp_info(key).stats[cid_a].kills == 1

    # (the respawn wait is 700 ms) Blue is sent to the map again and comes back, taking one respawn
    {b, @slaughterdome} = change_world(b)
    b = loaded(b)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    assert eventually(fn -> match?({:ok, %{health: h}} when h > 3, Instance.get_entity(key, guid_b)) end, 15_000)
    {:ok, back} = Instance.get_entity(key, guid_b)
    assert elem(back.position, 2) > 40.0, "back at the Blue start: #{inspect(back.position)}"
    assert Instance.pvp_info(key).pool == %{0 => 2, 1 => 1}
    {a, _} = TestClient.collect(a, 500)
    {b, _} = TestClient.collect(b, 300)
    assert {2, 1} in pools(a) and {2, 1} in pools(b)

    # -- death 2: Beta presses Wake Here at once (the long timer is not waited for)
    Application.put_env(:bezgelor_world, :pvp_respawn_ms, 60_000)
    :sys.replace_state(Instance.via_tuple(elem(key, 0), elem(key, 1)), fn s -> put_in(s.pvp.respawn_ms, 60_000) end)
    a = kill_beta(a, key, guid_a, guid_b, cid_b)
    assert eventually(fn -> Instance.pvp_info(key).dead == [cid_b] end, 5_000)
    b = TestClient.send_packet(b, :client_resurrect_accept, Wire.resurrect_accept(guid_b, 1))
    {b, @slaughterdome} = change_world(b)
    b = loaded(b)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    assert eventually(fn -> match?({:ok, %{health: h}} when h > 3, Instance.get_entity(key, guid_b)) end, 15_000)
    assert Instance.pvp_info(key).pool == %{0 => 2, 1 => 0}
    {a, _} = TestClient.collect(a, 500)
    assert {2, 0} in pools(a)

    # -- death 3: no respawns left; the last of Blue is down, Red has won
    a = kill_beta(a, key, guid_a, guid_b, cid_b)
    assert eventually(fn -> Instance.pvp_info(key).ending == {0, :completed} end, 10_000), "#{inspect(Instance.pvp_info(key))}"
    {a, _} = TestClient.expect(a, :server_matching_match_finished, 30_000)
    ops = Enum.map(a.inbox, &elem(&1, 0))

    # The scoreboard comes first, then the result.
    assert Enum.find_index(ops, &(&1 == :server_public_event_end)) <
             Enum.find_index(ops, &(&1 == :server_matching_match_pvp_finished))

    {a, <<w, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(w, 3) == 0, "Red won"
    assert Bitwise.band(Bitwise.bsr(w, 2), 7) == 0, "completed"
    {b, <<wb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(wb, 3) == 0

    # Prestige: 60 for the win and 3 for each kill; 20 for the loss.
    kills = Instance.pvp_info(key).stats[cid_a].kills
    assert kills == 3
    prestige = fn cid -> get_in(BezgelorWorld.Quest.MemoryStore.dump(cid), [:currency, 5]) end
    assert eventually(fn -> prestige.(cid_a) end) == 60 + 3 * kills
    assert eventually(fn -> prestige.(cid_b) end) == 20

    # The forcefield doors are open for the walk-out and both public events ended.
    assert eventually(fn -> Instance.scripts(key, :public_events)[205].status == :success end)

    # -- the exit: the Leave button, back to where they came from
    a = TestClient.send_packet(a, :client_matching_match_leave, <<>>)
    {a, _} = TestClient.expect(a, :server_matching_match_left, 30_000)
    {a, 426} = change_world(a)
    b = TestClient.send_packet(b, :client_matching_match_leave, <<>>)
    {b, _} = TestClient.expect(b, :server_matching_match_left, 30_000)
    {b, 426} = change_world(b)
    _ = Manager.sync()
    assert Manager.snapshot().matches == []

    Enum.each([a, b], &TestClient.close/1)
  end

  test "the player's own way: queue for the open 2v2, a short 1v1 after the fill timeout, accept, enter; Beta leaves, Alpha wins by forfeit and Beta can queue again", ctx do
    [pa, pb] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)
    cid_a = pa.character.id
    cid_b = pb.character.id

    a = TestClient.send_packet(a, :client_matching_queue, queue_payload(@map))
    {a, _} = TestClient.expect(a, :server_matching_queue_join)
    b = TestClient.send_packet(b, :client_matching_queue, queue_payload(@map))
    {b, _} = TestClient.expect(b, :server_matching_queue_join)

    # The finder offers the match: one ally (the other player is an enemy), the popup counts them.
    {a, _} = TestClient.expect(a, :server_matching_match_ready, 20_000)
    {b, _} = TestClient.expect(b, :server_matching_match_ready, 20_000)
    assert [%{how: :short}] = Manager.snapshot().proposals
    assert [%{sides: %{^cid_a => 0, ^cid_b => 1}}] = Map.values(Manager.state().proposals)

    a = TestClient.send_packet(a, :client_matching_match_ready_response, bit(1))
    b = TestClient.send_packet(b, :client_matching_match_ready_response, bit(1))

    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 20_000)
    assert Bitwise.band(joined, 0x3FFF) == @map
    {b, _} = TestClient.expect(b, :server_matching_match_joined, 20_000)
    {a, @slaughterdome} = change_world(a)
    {b, @slaughterdome} = change_world(b)
    a = loaded(a)
    b = loaded(b)
    {a, _} = TestClient.expect(a, :server_matching_match_entered, 30_000)
    {b, _} = TestClient.expect(b, :server_matching_match_entered, 30_000)
    {a, <<ta, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_initial, 30_000)
    {b, <<tb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_state_initial, 30_000)
    assert {Bitwise.band(ta, 3), Bitwise.band(tb, 3)} == {0, 1}
    {a, _} = TestClient.expect(a, :server_matching_match_pvp_pool_updated, 30_000)

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @slaughterdome))
    assert eventually(fn -> Instance.pvp_info(instance.key).state == :in_progress end, 15_000)

    # Beta presses Leave while the match is under way: out of the match, with no penalty.
    b = TestClient.send_packet(b, :client_matching_match_leave, <<>>)
    {b, _} = TestClient.expect(b, :server_matching_match_left, 30_000)
    {b, 426} = change_world(b)
    assert Manager.state().penalties[cid_b] == nil
    refute Enum.any?(b.inbox, &match?({:server_matching_penalty_updated, _}, &1))

    # Alpha's side is the only one left: it wins by forfeit.
    {a, <<w, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(w, 3) == 0, "Red won"
    assert Bitwise.band(Bitwise.bsr(w, 2), 7) == 1, "by forfeit"

    # Beta can queue for the arena again at once.
    b = TestClient.send_packet(b, :client_matching_queue, queue_payload(@map))
    {b, _} = TestClient.expect(b, :server_matching_queue_join, 15_000)
    assert [%{match_type: 6}] = Manager.state().entries |> Map.values() |> Enum.filter(&Enum.any?(&1.members, fn m -> m.cid == cid_b end))

    a = TestClient.send_packet(a, :client_matching_match_leave, <<>>)
    {a, _} = TestClient.expect(a, :server_matching_match_left, 30_000)
    {a, 426} = change_world(a)
    _ = Manager.sync()
    assert Manager.snapshot().matches == []

    # The fight had only begun: the forfeit gives no reward.
    assert get_in(BezgelorWorld.Quest.MemoryStore.dump(cid_a), [:currency, 5]) in [nil, 0]
    Enum.each([a, b], &TestClient.close/1)
  end
end
