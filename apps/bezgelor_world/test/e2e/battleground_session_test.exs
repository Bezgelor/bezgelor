defmodule BezgelorWorld.E2E.BattlegroundSessionTest do
  @moduledoc """
  Walatiki Temple end to end with two headless clients (every packet they
  receive is checked by the real client's parser). A GM starts a 1v1 with
  `!matching force 27 <name>`: the two players are put on opposite teams
  (Red, Blue), told MatchJoined, loaded into one fresh instance of the map and
  told their team and the match state (PvpStateInitial / PvpStateUpdated:
  preparation, then in progress). The Red player then takes the Blue totem's
  mask and places it at its own totem five times (the activations are the
  client's `ClientActivateUnitCast`; the player is placed by the server, as the
  headless client does not run). The fifth mask ends the public event (the
  scoreboard: PublicEventEnd) and then the finder announces the result
  (MatchPvpFinished: Red, completed; MatchFinished), the winner is paid Prestige,
  both players leave with the Leave button and the match closes.

  A second test fights: nobody can be hurt in the preparation; in the match a
  default attack hurts the other team's player; a kill sends the death notice
  to the match, counts in the stats and the dead player comes back with the
  respawn wave at the Blue start.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Matching.Manager
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @position {4150.8, -724.1, -5382.8}
  @walatiki 797
  @map 27
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]
  @red_totem 10459
  @blue_totem 10416
  @red_totem_pos {574.868835, -524.495239, -40.617622}
  @blue_totem_pos {575.663879, -523.089294, 294.342285}

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_battleground_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_battleground_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_battleground_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    Application.put_env(:bezgelor_world, :pvp_prep_ms, 600)
    Application.put_env(:bezgelor_world, :pvp_wave_ms, 700)

    on_exit(fn ->
      for k <- [:gm_commands_for_all, :pvp_prep_ms, :pvp_wave_ms], do: Application.delete_env(:bezgelor_world, k)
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
        level: 10,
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

  # The client's ClientActivateUnitCast: a cast id and the unit.
  defp activate(client, unit_guid),
    do: TestClient.send_packet(client, :client_activate_unit_cast, <<1::little-32, unit_guid::little-32>>)

  defp totem(key, creature_id, position) do
    [c | _] = Instance.creatures_in_range(key, position, 30.0) |> Enum.filter(&(&1.entity.creature_id == creature_id))
    c.entity.guid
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

  defp carrying(key, guid) do
    case Instance.scripts(key, :list) |> Enum.find(&(&1.module == BezgelorWorld.Scripts.WalatikiTemple)) do
      %{id: id} ->
        {:ok, state} = Instance.scripts(key, {:state, id})
        Map.get(state.mask.carrying, guid)

      _ ->
        nil
    end
  end

  defp score(key) do
    %{id: id} = Instance.scripts(key, :list) |> Enum.find(&(&1.module == BezgelorWorld.Scripts.WalatikiTemple))
    {:ok, state} = Instance.scripts(key, {:state, id})
    state.mask.score
  end

  # Alpha (Red) and Beta (Blue) are in a GM match of Walatiki Temple: joined, loaded, entered, teams told.
  # `state` is the PvP state to wait for ("preparation" (1) or "in progress" (2)).
  defp start_match(ctx, wait_for) do
    [pa, pb] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)
    cid_a = pa.character.id
    cid_b = pb.character.id

    # A GM starts the match (the finder's own Match.force path): Alpha is Red, Beta Blue.
    a = chat(a, "!matching force #{@map} #{pb.character.name}")
    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 30_000)
    assert Bitwise.band(joined, 0x3FFF) == @map
    {b, _} = TestClient.expect(b, :server_matching_match_joined, 30_000)

    {a, @walatiki} = change_world(a)
    {b, @walatiki} = change_world(b)
    a = loaded(a)
    b = loaded(b)

    {a, _} = TestClient.expect(a, :server_matching_match_entered, 30_000)
    {b, _} = TestClient.expect(b, :server_matching_match_entered, 30_000)

    # Teams: PvpStateInitial's first 2 bits.
    {a, <<ta, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_initial, 30_000)
    {b, <<tb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_state_initial, 30_000)
    assert Bitwise.band(ta, 3) == 0, "Alpha is Red"
    assert Bitwise.band(tb, 3) == 1, "Beta is Blue"

    # The preparation, then the match (PvpStateUpdated: 3 bits).
    {a, <<s1, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)
    assert Bitwise.band(s1, 7) == 1
    {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)

    {a, b} =
      if wait_for == :in_progress do
        {a, <<s2, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)
        assert Bitwise.band(s2, 7) == 2
        {b, _} = TestClient.expect(b, :server_matching_match_pvp_state_updated, 30_000)
        {a, b}
      else
        {a, b}
      end

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @walatiki))
    {a, b, instance, pa, pb, cid_a, cid_b}
  end

  test "a GM 1v1: queue-free match, teams, preparation, five captures, the result and the reward", ctx do
    {a, b, instance, _pa, _pb, cid_a, cid_b} = start_match(ctx, :in_progress)

    # The server's view: one instance owned by the match, two members on their teams.
    key = instance.key
    assert {:match, _} = instance.owner
    assert Enum.sort(Map.keys(instance.occupants)) == Enum.sort([cid_a, cid_b])
    assert %{state: :in_progress, teams: %{^cid_a => 0, ^cid_b => 1}} = Instance.pvp_info(key)
    assert %{matches: [%{pvp: %{state: :in_progress}}]} = Manager.snapshot()

    guid_a = BezgelorCore.EntityId.player(cid_a)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    {:ok, ea} = Instance.get_entity(key, guid_a)
    {:ok, eb} = Instance.get_entity(key, guid_b)
    # (each team at its own start of the map's data: Red in the south, Blue in the north)
    map = BezgelorData.Instances.for_world(@walatiki)
    assert ea.position == BezgelorData.Instances.team_start(map, 0).position, "Red's start: #{inspect(ea.position)}"
    assert eb.position == BezgelorData.Instances.team_start(map, 1).position, "Blue's start: #{inspect(eb.position)}"
    assert elem(ea.position, 2) < elem(eb.position, 2)

    # Public event 217 took both; the neutral mask is out.
    {a, _} = TestClient.expect(a, :server_public_event_start, 30_000)
    {b, _} = TestClient.expect(b, :server_public_event_start, 30_000)
    assert %{217 => %{members: 2}} = Instance.scripts(key, :public_events)

    # Alpha (Red) takes Blue's mask and places it at the Red totem, five times. The headless client does
    # not walk: the server puts the player at each totem; the activation is the client's.
    a =
      Enum.reduce(1..5, a, fn n, a ->
        Instance.player_moved(key, guid_a, @blue_totem_pos, {0.0, 0.0, 0.0})
        a = activate(a, totem(key, @blue_totem, @blue_totem_pos))
        assert eventually(fn -> carrying(key, guid_a) end), "mask #{n} not taken"
        Instance.player_moved(key, guid_a, @red_totem_pos, {0.0, 0.0, 0.0})
        a = activate(a, totem(key, @red_totem, @red_totem_pos))
        assert eventually(fn -> score(key)[0] == n end), "mask #{n} not placed"
        a
      end)

    assert score(key) == %{0 => 5, 1 => 0}

    # The scoreboard comes first, then the result (the client draws the banner only on an open scoreboard).
    {a, _} = TestClient.expect(a, :server_matching_match_finished, 30_000)
    ops = Enum.map(a.inbox, &elem(&1, 0))
    assert Enum.find_index(ops, &(&1 == :server_public_event_end)) < Enum.find_index(ops, &(&1 == :server_matching_match_pvp_finished))

    {a, <<w, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_finished, 30_000)
    # winner 2 bits (Red 0), reason 3 bits (completed 0)
    assert Bitwise.band(w, 3) == 0
    assert Bitwise.band(Bitwise.bsr(w, 2), 7) == 0
    {b, <<wb, _::binary>>} = TestClient.expect(b, :server_matching_match_pvp_finished, 30_000)
    assert Bitwise.band(wb, 3) == 0

    # The winner is paid Prestige (100 for a win + 10 per mask placed) and told.
    {a, _} = TestClient.expect(a, :server_combat_reward, 30_000)
    prestige = fn cid -> get_in(BezgelorWorld.Quest.MemoryStore.dump(cid), [:currency, 5]) end
    assert eventually(fn -> prestige.(cid_a) end) == 150
    # The loser's share: 40, no masks.
    assert eventually(fn -> prestige.(cid_b) end) == 40

    # The stats: Alpha placed five masks, Beta none.
    assert Instance.pvp_info(key).stats[cid_a].objectives == 5

    # Both leave with the Leave button: MatchLeft, back to Northern Wilds; the match closes with the last.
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

  test "a fight: nobody is hurt in the preparation; in the match a default attack hurts, a kill is noticed and the dead return with the wave", ctx do
    # A long preparation so the first hit lands inside it.
    Application.put_env(:bezgelor_world, :pvp_prep_ms, 8_000)
    {a, b, instance, _pa, _pb, cid_a, cid_b} = start_match(ctx, :preparation)
    key = instance.key
    guid_a = BezgelorCore.EntityId.player(cid_a)
    guid_b = BezgelorCore.EntityId.player(cid_b)

    # Alpha stands next to Beta (the server places them) and punches: in the preparation nothing happens.
    {x, y, z} = @blue_totem_pos
    Instance.player_moved(key, guid_a, {x + 1.0, y, z + 1.0}, {0.0, 0.0, 0.0})
    Instance.player_moved(key, guid_b, {x, y, z}, {0.0, 0.0, 0.0})

    # Both punches should land unless preparation protects the victim. Remove only the
    # victim's avoid rating and base deflect chance so neither punch can miss at random.
    :ok =
      Instance.update_entity(key, guid_b, fn entity ->
        properties = Map.merge(Map.get(entity, :properties) || %{}, %{33 => 0.0, 101 => 0.0})
        Map.put(entity, :properties, properties)
      end)

    {:ok, before} = Instance.get_entity(key, guid_b)

    a = TestClient.send_packet(a, :client_entity_select, <<guid_b::little-32>>)
    a = TestClient.send_packet(a, :client_cast_default_attack, <<1>>)
    Process.sleep(700)
    assert {:ok, %{health: health}} = Instance.get_entity(key, guid_b)
    assert health == before.health, "no damage in the preparation"

    # The match begins: the same punch hurts.
    {a, <<s2, _::binary>>} = TestClient.expect(a, :server_matching_match_pvp_state_updated, 30_000)
    assert Bitwise.band(s2, 7) == 2
    a = TestClient.send_packet(a, :client_cast_default_attack, <<1>>)
    assert eventually(fn -> match?({:ok, %{health: h}} when h < before.health, Instance.get_entity(key, guid_b)) end, 15_000)
    assert Instance.pvp_info(key).stats[cid_a].damage > 0

    # A killing blow: the match is told (kill notice), the stats move, Beta is dead.
    # (Beta regenerates fast and the punch has a cooldown: keep Beta at 3 HP and swing until it lands)
    a =
      Enum.reduce_while(1..80, a, fn i, a ->
        if Instance.pvp_info(key).stats[cid_b].deaths == 1 do
          {:halt, a}
        else
          Instance.update_entity(key, guid_b, fn e -> if e.health > 0, do: %{e | health: 3}, else: e end)
          Process.sleep(100)
          {:cont, if(rem(i, 6) == 0, do: TestClient.send_packet(a, :client_cast_default_attack, <<1>>), else: a)}
        end
      end)

    {a, _} = TestClient.expect(a, :server_matching_pvp_kill_notification, 15_000)
    {b, _} = TestClient.expect(b, :server_matching_pvp_kill_notification, 15_000)
    stats = Instance.pvp_info(key).stats
    assert stats[cid_a].kills == 1
    assert stats[cid_b].deaths == 1

    # The wave (700 ms) brings Beta back, healed, and moves it to the Blue start: the client is sent to
    # the map again (a teleport within an instance reloads it) and enters.
    {b, 797} = change_world(b)
    _ = loaded(b)
    guid_b = BezgelorCore.EntityId.player(cid_b)
    assert eventually(fn -> match?({:ok, %{health: h}} when h > 3, Instance.get_entity(key, guid_b)) end, 15_000)
    {:ok, back} = Instance.get_entity(key, guid_b)
    assert elem(back.position, 2) > 250, "back at the Blue start: #{inspect(back.position)}"

    TestClient.close(a)
  end
end
