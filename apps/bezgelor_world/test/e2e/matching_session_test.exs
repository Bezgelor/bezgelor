defmodule BezgelorWorld.E2E.MatchingSessionTest do
  @moduledoc """
  The group finder end to end with four headless clients (every packet they
  receive, apart from the creature flood, is checked by the real client's
  parser): Alpha and Beta group up and queue for Evil from the Ether as a
  group (a role check first), Gamma and Delta queue alone. The finder makes
  one team of the four (the fill timeout is short here), all four accept, are
  put in one group, loaded into one fresh instance of the ship, told
  MatchJoined and MatchEntered, and join the expedition's public event. One
  phase is completed (Captain Weir talked to: the airlock's gather ring
  appears), the event is finished, the clients get MatchFinished, one leaves
  with the Leave button (MatchLeft, back to Northern Wilds) and the match is
  closed for the rest.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.{Instances, TestClient}
  alias BezgelorWorld.Matching.{Core, Manager}
  alias BezgelorWorld.Zone.Instance

  @moduletag timeout: 600_000

  @position {4150.8, -724.1, -5382.8}
  @efte_map 107
  @efte 3404
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_matching_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_matching_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_matching_listener)}
  end

  setup do
    Application.put_env(:bezgelor_world, :gm_commands_for_all, true)
    # No short team starts before a test says that everybody it queues is in the queue (`all_queued/0`).
    Application.put_env(:bezgelor_world, :matching_fill_timeout_ms, :never)

    on_exit(fn ->
      Application.delete_env(:bezgelor_world, :gm_commands_for_all)
      Application.delete_env(:bezgelor_world, :matching_fill_timeout_ms)
      :sys.replace_state(Manager, fn s -> %{s | core: BezgelorWorld.Matching.Core.new()} end)
      for i <- Instances.list(), do: Instances.force_reset(i.key)
    end)

    names = ["Alpha", "Beta", "Gamma", "Delta"]
    {:ok, players: for({n, i} <- Enum.with_index(names), do: player(n, i))}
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
        level: 23,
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
    # (the login's own ServerChangeWorld is not the one the tests wait for)
    %{client | inbox: Enum.reject(client.inbox, fn {op, _} -> op == :server_change_world end)}
  end

  # The client has loaded the world it was sent (ClientEnteredWorld). The inbox is kept:
  # the matching messages that came on the way are looked for later.
  defp loaded(client) do
    client = TestClient.send_packet(client, :client_entered_world, <<0::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 300)
    client
  end

  defp group_up(a, b, beta_name) do
    invite = PacketWriter.new() |> PacketWriter.write_wide_string(beta_name) |> PacketWriter.write_wide_string("") |> PacketWriter.to_binary()
    a = TestClient.send_packet(a, :client_group_invite, invite)
    {a, _} = TestClient.expect(a, :server_group_join)
    {b, <<group::little-64, _::bits>>} = TestClient.expect(b, :server_group_invite_received)

    response =
      PacketWriter.new()
      |> PacketWriter.write_uint64(group)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    b = TestClient.send_packet(b, :client_group_invite_response, response)
    {b, _} = TestClient.expect(b, :server_group_join)
    {a, _} = TestClient.expect(a, :server_group_member_add)
    BezgelorWorld.Group.Manager.sync()
    {a, b, group}
  end

  # ClientMatchingQueue / ClientMatchingQueueParty for one map.
  defp queue_payload(map_id, flags, roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(8, 5)
    |> PacketWriter.write_bits(1, 32)
    |> PacketWriter.write_bits(map_id, 32)
    |> PacketWriter.write_bits(0, 14)
    |> PacketWriter.write_bits(flags, 32)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(0, 32)
    |> PacketWriter.to_binary()
  end

  # Everybody queues: from here a short team starts. With a short timeout from the first request on, a player
  # whose client was slow to read could be matched alone before the next one had queued.
  defp all_queued, do: Application.put_env(:bezgelor_world, :matching_fill_timeout_ms, 300)

  defp role_response(roles) do
    PacketWriter.new()
    |> PacketWriter.write_bits(8, 5)
    |> PacketWriter.write_bits(roles, 32)
    |> PacketWriter.write_bits(1, 1)
    |> PacketWriter.to_binary()
  end

  defp bit(value), do: PacketWriter.new() |> PacketWriter.write_bits(value, 1) |> PacketWriter.to_binary()

  defp change_world(client) do
    {client, <<low, high, _::binary>>} = TestClient.expect(client, :server_change_world, 30_000)
    {client, Bitwise.band(low + high * 256, 0x7FFF)}
  end

  defp group_of(cid), do: BezgelorWorld.Group.Manager.group_id(cid)

  test "a group and two solo players are matched into one instance of Evil from the Ether, play a phase and leave", ctx do
    [pa, pb, pc, pd] = ctx.players
    a = enter(ctx.port, pa)
    b = enter(ctx.port, pb)
    c = enter(ctx.port, pc)
    d = enter(ctx.port, pd)
    ids = Enum.map(ctx.players, & &1.character.id)

    {a, b, group} = group_up(a, b, pb.character.name)

    # The group queues (Alpha): a role check for both.
    a = TestClient.send_packet(a, :client_matching_queue_party, queue_payload(@efte_map, 0, 5))
    {a, <<roles_required>>} = TestClient.expect(a, :server_matching_role_check_started)
    assert Bitwise.band(roles_required, 1) == 1
    {b, _} = TestClient.expect(b, :server_matching_role_check_started)
    a = TestClient.send_packet(a, :client_matching_role_check_response, role_response(5))
    b = TestClient.send_packet(b, :client_matching_role_check_response, role_response(5))
    {a, _} = TestClient.expect(a, :server_matching_queue_join)
    {b, _} = TestClient.expect(b, :server_matching_queue_join)

    # Gamma and Delta queue alone.
    c = TestClient.send_packet(c, :client_matching_queue, queue_payload(@efte_map, 0, 5))
    {c, _} = TestClient.expect(c, :server_matching_queue_join)
    d = TestClient.send_packet(d, :client_matching_queue, queue_payload(@efte_map, 0, 5))
    {d, _} = TestClient.expect(d, :server_matching_queue_join)
    all_queued()

    # The finder makes one team of the four once the short fill timeout has passed.
    {a, _} = TestClient.expect(a, :server_matching_match_ready, 15_000)
    {b, _} = TestClient.expect(b, :server_matching_match_ready, 15_000)
    {c, _} = TestClient.expect(c, :server_matching_match_ready, 15_000)
    {d, _} = TestClient.expect(d, :server_matching_match_ready, 15_000)

    snapshot = Manager.snapshot()
    assert [%{responses: responses}] = snapshot.proposals
    assert Enum.sort(Map.keys(responses)) == Enum.sort(ids)

    accept = bit(1)
    a = TestClient.send_packet(a, :client_matching_match_ready_response, accept)
    b = TestClient.send_packet(b, :client_matching_match_ready_response, accept)
    c = TestClient.send_packet(c, :client_matching_match_ready_response, accept)
    {a, _} = TestClient.expect(a, :server_matching_match_participant_count_update)
    d = TestClient.send_packet(d, :client_matching_match_ready_response, accept)

    # Joined, and taken to the ship.
    {a, <<joined::little-16>>} = TestClient.expect(a, :server_matching_match_joined, 15_000)
    assert Bitwise.band(joined, 0x3FFF) == @efte_map
    {a, @efte} = change_world(a)
    {b, @efte} = change_world(b)
    {c, @efte} = change_world(c)
    {d, @efte} = change_world(d)
    a = loaded(a)
    b = loaded(b)
    c = loaded(c)
    d = loaded(d)

    for client <- [a, b, c, d], do: assert({_, _} = TestClient.expect(client, :server_matching_match_entered, 15_000))

    # One group, one fresh instance with all four.
    _ = Instances.Manager.call(:list)
    groups = Enum.map(ids, &group_of/1) |> Enum.uniq()
    assert [match_group] = groups
    assert match_group != nil
    assert is_integer(group) and match_group >= 1

    [instance] = Enum.filter(Instances.list(), &(&1.world_id == @efte))
    assert Enum.sort(Map.keys(instance.occupants)) == Enum.sort(ids)
    assert instance.owner == {:group, match_group}
    key = instance.key

    assert %{matches: [%{status: :in_progress, instance: ^key, members: members}]} = Manager.snapshot()
    assert Enum.sort(Map.keys(members)) == Enum.sort(ids)
    assert Manager.snapshot().entries == []

    # Alpha presses Vote Disband. On the server's own clock (below zero) the vote starts for all four ...
    a = TestClient.send_packet(a, :client_matching_match_initiate_vote_to_surrender, <<>>)
    {a, _} = TestClient.expect(a, :server_matching_match_vote_surrender_begin, 15_000)
    {b, _} = TestClient.expect(b, :server_matching_match_vote_surrender_begin, 15_000)
    {c, _} = TestClient.expect(c, :server_matching_match_vote_surrender_begin, 15_000)
    {d, _} = TestClient.expect(d, :server_matching_match_vote_surrender_begin, 15_000)
    # ... two of the four refuse and it fails ...
    b = TestClient.send_packet(b, :client_matching_match_cast_vote_surrender, bit(0))
    c = TestClient.send_packet(c, :client_matching_match_cast_vote_surrender, bit(0))
    {a, _} = TestClient.expect(a, :server_matching_match_vote_surrender_failed, 15_000)
    # ... and Alpha's next press is refused with what is left of the five minutes.
    a = TestClient.send_packet(a, :client_matching_match_initiate_vote_to_surrender, <<>>)
    {a, refusal} = TestClient.expect(a, :server_matching_match_operation_result, 15_000)
    {:ok, code, reader} = PacketReader.read_bits(PacketReader.new(refusal), 6)
    {:ok, wait, _} = PacketReader.read_bits(reader, 32)
    assert BezgelorWorld.Matching.Result.name(code) == :personal_surrender_cooldown
    assert wait in 290_000..300_000

    # The expedition's event takes all four; the first objective is completed (Captain Weir talked to).
    {a, _} = TestClient.expect(a, :server_public_event_start, 15_000)
    {d, _} = TestClient.expect(d, :server_public_event_start, 15_000)
    assert :ok = Instance.activity(key, {:advance, 781, 4895, 1})
    {a, _} = TestClient.expect(a, :server_public_event_objective_status_update, 15_000)
    assert %{781 => %{status: :active, objective_states: states}} = Instance.scripts(key, :public_events)
    assert %{status: :succeeded} = Enum.find(states, &(&1.id == 4895))
    assert %{status: :active} = Enum.find(states, &(&1.id == 4908))
    assert Instance.info(key).creature_count > 5, "the airlock's gather ring is in"

    # The event ends: the finder tells everyone.
    assert :ok = Instance.activity(key, {:stop, 781, :success})
    {a, _} = TestClient.expect(a, :server_matching_match_finished, 15_000)
    {d, _} = TestClient.expect(d, :server_matching_match_finished, 15_000)

    # Delta leaves with the Leave button: MatchLeft, and back to Northern Wilds.
    d = TestClient.send_packet(d, :client_matching_match_leave, <<>>)
    {d, _} = TestClient.expect(d, :server_matching_match_left, 15_000)
    {d, 426} = change_world(d)
    d = loaded(d)
    _ = Manager.sync()
    assert %{matches: [%{members: members}]} = Manager.snapshot()
    assert Enum.sort(Map.keys(members)) == Enum.sort(Enum.take(ids, 3))

    # An operator closes the match: the others are sent out too and the instance goes.
    [%{id: match_id}] = Manager.snapshot().matches
    assert :ok = Manager.force_close(match_id)
    {a, _} = TestClient.expect(a, :server_matching_match_left, 15_000)
    {a, 426} = change_world(a)
    {b, 426} = change_world(b)
    {c, 426} = change_world(c)
    _ = Instances.Manager.call(:list)
    assert Manager.snapshot().matches == []
    assert Enum.all?(Instances.list(), &(&1.occupants == %{} or &1.world_id != @efte))

    Enum.each([a, b, c, d], &TestClient.close/1)
  end

  test "a restart is announced to a queued player: taken out of the queue, told to queue again", ctx do
    [_, _, pc, _] = ctx.players
    # (a lone player: no short team starts, for `all_queued/0` isn't called)
    c = enter(ctx.port, pc)

    c = TestClient.send_packet(c, :client_matching_queue, queue_payload(@efte_map, 0, 5))
    {c, _} = TestClient.expect(c, :server_matching_queue_join)
    assert Core.queued_types(Manager.state(), pc.character.id) == [8]

    # What the world application does when it is asked to stop (prep_stop/1).
    assert %{queued: 1, in_matches: 0} = Manager.announce_restart()

    # The client's own "removed by the server" result and the notice, each accepted by the client.
    {c, <<result::little-16>>} = TestClient.expect(c, :server_matching_queue_result_announce, 15_000)
    assert Bitwise.band(result, 0x3F) == BezgelorWorld.Matching.Result.code(:removed_by_server)
    {c, notice} = TestClient.expect(c, :server_realm_broadcast, 15_000)
    assert byte_size(notice) > 40

    _ = Manager.sync()
    assert Manager.snapshot().entries == []
    assert Core.queued_types(Manager.state(), pc.character.id) == []
    # Nothing is left to announce.
    assert %{queued: 0, in_matches: 0} = Manager.announce_restart()

    TestClient.close(c)
  end

  test "a declined proposal cancels for both; the player who accepted stays queued and can leave the queue", ctx do
    [_, _, pc, pd] = ctx.players
    c = enter(ctx.port, pc)
    d = enter(ctx.port, pd)

    c = TestClient.send_packet(c, :client_matching_queue, queue_payload(@efte_map, 0, 5))
    {c, _} = TestClient.expect(c, :server_matching_queue_join)
    d = TestClient.send_packet(d, :client_matching_queue, queue_payload(@efte_map, 0, 5))
    {d, _} = TestClient.expect(d, :server_matching_queue_join)
    all_queued()
    {c, _} = TestClient.expect(c, :server_matching_match_ready, 15_000)
    {d, _} = TestClient.expect(d, :server_matching_match_ready, 15_000)

    # Delta declines: the proposal is cancelled for both, Delta is out of the queue.
    d = TestClient.send_packet(d, :client_matching_match_ready_response, bit(0))
    {c, _} = TestClient.expect(c, :server_matching_match_ready_cancel, 15_000)
    {d, _} = TestClient.expect(d, :server_matching_match_ready_cancel, 15_000)
    {d, <<result::little-16>>} = TestClient.expect(d, :server_matching_queue_result_announce, 15_000)
    assert Bitwise.band(result, 0x3F) == BezgelorWorld.Matching.Result.code(:declined)
    assert Core.queued_types(Manager.state(), pd.character.id) == []

    # Gamma is still queued; she leaves the queue.
    assert Core.queued_types(Manager.state(), pc.character.id) == [8]
    c = TestClient.send_packet(c, :client_matching_queue_leave_all, <<>>)
    {c, <<left::little-16>>} = TestClient.expect(c, :server_matching_queue_result_announce, 15_000)
    assert Bitwise.band(left, 0x3F) == BezgelorWorld.Matching.Result.code(:left)
    _ = Manager.sync()
    assert Manager.snapshot().entries == []
    assert Manager.snapshot().proposals == []

    Enum.each([c, d], &TestClient.close/1)
  end
end
