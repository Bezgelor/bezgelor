defmodule BezgelorWorld.E2E.GuildSessionTest do
  @moduledoc """
  Guilds end to end with two headless clients (two accounts) in Northern
  Wilds: one registers a guild, invites the other, who accepts; a promotion,
  guild and officer chat, a bank tab, a deposit of an item and of credits seen
  by the leader, a kick and a disband. Every packet either client receives is
  checked by the real client's parser, so the layouts of all the guild
  messages are exercised on the way.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.SocialCase, only: [start_db: 0]

  alias BezgelorDb.{Accounts, Characters, Guilds, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorProtocol.Packets.World.{ServerEntityCreate, ServerEntityVisualUpdate}
  alias BezgelorWorld.Guild.{Manager, Result}
  alias BezgelorWorld.{CombatCase, MailFixtures}
  alias BezgelorWorld.TestClient
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @moduletag :database
  @moduletag timeout: 400_000

  @world_id 426
  @registrar 31_736
  @banker 52_533
  @position {4150.8, -724.1, -5382.8}
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_guild_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_guild_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_guild_listener)}
  end

  setup do
    start_db()
    Manager.reload()

    on_exit(fn ->
      Manager.reload()
      # (The registrar and the banker a test spawned go with the zone.)
      InstanceSupervisor.stop_instance(@world_id, 1)
    end)

    {:ok, alpha: player("Alpha"), beta: player("Beta", {4155.0, -724.1, -5382.8})}
  end

  defp player(prefix, {x, y, z} \\ @position) do
    email = "e2e#{System.unique_integer([:positive])}@test.com"
    {:ok, account} = Accounts.create_account(email, "password123")
    session_key = :crypto.strong_rand_bytes(16)
    {:ok, account} = Accounts.update_session_key(account, Base.encode16(session_key))

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "E2E", address: "127.0.0.1", port: 24000, type: :pve}), 1)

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
        class: 1,
        level: 20,
        faction_id: 167,
        world_id: @world_id,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    {:ok, _} = BezgelorDb.Mail.adjust_credits(character.id, 500_000)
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
    client = TestClient.send_packet(client, :client_entered_world, <<647::little-16>>)
    {client, _} = TestClient.expect(client, :server_player_entered_world, 60_000)
    {client, _} = TestClient.collect(client, 800)
    client
  end

  defp opcodes(client), do: Enum.map(client.inbox, &elem(&1, 0))

  defp guild_inits(client), do: for({:server_guild_init, payload} <- client.inbox, do: payload)

  ## Client messages (the layouts of the client's own senders)

  defp wstr(w, s), do: PacketWriter.write_wide_string(w, s)
  defp identity(w, id), do: w |> PacketWriter.write_bits(1, 14) |> PacketWriter.write_uint64(id)

  defp part(w, ids), do: Enum.reduce(ids, w, &PacketWriter.write_bits(&2, &1, 14))

  defp register(client, name, registrar) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint32(registrar)
      |> PacketWriter.write_bits(1, 4)
      |> wstr(name)
      |> wstr("Guild Master")
      |> wstr("Council")
      |> wstr("Member")
      |> part([4, 0, 0, 0])
      |> part([5, 0, 0, 0])
      |> part([6, 0, 0, 0])
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_guild_register, payload)
  end

  # A creature standing between the two players: Thayd's Guild Registrar (31736) or Guild Banker (52533).
  defp npc(creature_id),
    do: CombatCase.spawn_creature(@world_id, {4152.0, -724.1, -5382.8}, creature_id: creature_id, faction: 219)

  # InteractionType GuildBank (0x48): the client opened the guild bank's window at this unit.
  defp open_bank(client, banker) do
    payload =
      PacketWriter.new() |> PacketWriter.write_uint32(banker) |> PacketWriter.write_bits(0x48, 7) |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_entity_interact, payload)
  end

  defp operation(client, gid, op, text \\ "", rank \\ 0, data \\ 0, opcode \\ :client_guild_operation) do
    payload =
      PacketWriter.new()
      |> identity(gid)
      |> PacketWriter.write_uint32(rank)
      |> PacketWriter.write_uint64(data)
      |> wstr(text)
      |> PacketWriter.write_bits(op, 6)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, opcode, payload)
  end

  defp chat(client, channel, chat_id, text, message_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(channel, 14)
      |> PacketWriter.write_uint64(chat_id)
      |> wstr(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(message_id)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat, payload)
  end

  defp location(w, loc, index), do: w |> PacketWriter.write_bits(loc, 9) |> PacketWriter.write_uint32(index)

  # ClientGuildBankTransaction2: a deposit (destination = the tab, source = the bags)
  defp deposit(client, gid, item_guid, tab, slot, count) do
    payload =
      PacketWriter.new()
      |> identity(gid)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_uint64(item_guid)
      |> PacketWriter.write_bits(0, 18)
      |> location(100 + tab, slot)
      |> location(1, 0)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.write_uint32(count)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_guild_bank_transaction2, payload)
  end

  # MoveBankItemToInventory: destination the first free bag slot
  defp withdraw(client, gid, bank_guid, tab, slot) do
    payload =
      PacketWriter.new()
      |> identity(gid)
      |> PacketWriter.write_uint64(bank_guid)
      |> PacketWriter.write_uint64(0)
      |> PacketWriter.write_bits(0, 18)
      |> location(1, 0)
      |> location(100 + tab, slot)
      |> PacketWriter.write_bits(1, 1)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_guild_bank_transaction2, payload)
  end

  defp money(client, gid, amount) do
    <<unsigned::64>> = <<amount::signed-64>>

    payload = PacketWriter.new() |> identity(gid) |> PacketWriter.write_uint64(unsigned) |> PacketWriter.to_binary()
    TestClient.send_packet(client, :client_guild_bank_money_transaction, payload)
  end

  defp open_tab(client, gid, tab) do
    payload = PacketWriter.new() |> identity(gid) |> PacketWriter.write_bits(100 + tab, 9) |> PacketWriter.to_binary()
    TestClient.send_packet(client, :client_guild_bank_tab_open, payload)
  end

  defp modify_standard(client, gid, background, foreground, scan_lines) do
    payload =
      PacketWriter.new()
      |> identity(gid)
      |> part([background, 0, 0, 0])
      |> part([foreground, 0, 0, 0])
      |> part([scan_lines, 0, 0, 0])
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_guild_standard_modify, payload)
  end

  # ClientGuildHolomarkUpdate: left, right and back hidden, near
  defp holomark_choice(client, bits) do
    payload =
      Enum.reduce(bits, PacketWriter.new(), &PacketWriter.write_bits(&2, &1, 1))
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_guild_holomark_update, payload)
  end

  ## Server messages

  # The next ServerEntityVisualUpdate of `guid` whose item visuals in the seven GuildStandard* slots are `expected`.
  defp expect_holomark(client, guid, expected) do
    {client, payload} = TestClient.expect(client, :server_entity_visual_update, 10_000)
    {:ok, update, _} = ServerEntityVisualUpdate.read(PacketReader.new(payload))

    if update.unit_id == guid and holomark(update.item_visuals) == expected,
      do: client,
      else: expect_holomark(client, guid, expected)
  end

  defp holomark(visuals),
    do:
      for(
        {slot, display, _, _} <- visuals,
        slot in [52, 54, 55, 56, 61, 62, 63],
        do: {slot, display},
        into: %{}
      )

  # ServerGuildResult: identity, reference id u32, name, result 8
  defp parse_result(payload) do
    r = PacketReader.new(payload)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, gid, r} = PacketReader.read_uint64(r)
    {:ok, reference, r} = PacketReader.read_uint32(r)
    {:ok, name, r} = PacketReader.read_wide_string(r)
    {:ok, code, _r} = PacketReader.read_bits(r, 8)
    %{guild: gid, reference: reference, name: name, result: Result.atom(code)}
  end

  defp expect_result(client, atom) do
    {client, payload} = TestClient.expect(client, :server_guild_result, 10_000)
    if parse_result(payload).result == atom, do: client, else: expect_result(client, atom)
  end

  defp parse_chat(payload) do
    r = PacketReader.new(payload)
    {:ok, channel, r} = PacketReader.read_bits(r, 14)
    {:ok, chat_id, r} = PacketReader.read_uint64(r)
    {:ok, _gm, r} = PacketReader.read_bit(r)
    {:ok, _self, r} = PacketReader.read_bit(r)
    {:ok, _auto, r} = PacketReader.read_bit(r)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, from_id, r} = PacketReader.read_uint64(r)
    {:ok, from, r} = PacketReader.read_wide_string(r)
    {:ok, _realm_name, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    %{channel: channel, chat_id: chat_id, from_id: from_id, from: from, text: text}
  end

  defp expect_chat(client, text) do
    {client, payload} = TestClient.expect(client, :server_chat, 10_000)
    chat = parse_chat(payload)
    if chat.text == text, do: {client, chat}, else: expect_chat(client, text)
  end

  test "create a guild, invite, accept, promote, chat, deposit to the bank, kick, disband", ctx do
    alpha = ctx.alpha.character
    beta = ctx.beta.character
    fee_before = BezgelorDb.Inventory.money(alpha.id)[1]

    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)

    # Nobody has a guild: one empty guild init each at login (no guilds, nameplate index 0), which
    # ends the client's "loading" guild list (Guild.Core.login/3).
    empty_init = <<0::little-32, 0::little-32>>
    assert guild_inits(a) == [empty_init]
    assert guild_inits(b) == [empty_init]
    a = TestClient.clear(a)
    b = TestClient.clear(b)

    # -- No registrar named: refused, nothing charged
    a = register(a, "Tank Commanders", 0)
    {a, refused} = TestClient.expect(a, :server_guild_result, 10_000)
    assert parse_result(refused).result == :vendor_out_of_range
    assert BezgelorDb.Inventory.money(alpha.id)[1] == fee_before

    # -- Alpha registers a guild (10 gold) at the registrar
    a = register(a, "Tank Commanders", npc(@registrar))
    {a, _} = TestClient.expect(a, :server_guild_join, 10_000)
    a = expect_result(a, :you_created)
    assert :server_guild_roster in opcodes(a) or match?({_, _}, TestClient.expect(a, :server_guild_roster, 5_000))
    assert BezgelorDb.Inventory.money(alpha.id)[1] == fee_before - 100_000

    gid = Manager.guild_ids(alpha.id) |> hd()
    assert %{name: "Tank Commanders", leader_id: leader} = Manager.guild(gid)
    assert leader == alpha.id

    # -- Alpha invites Beta; Beta sees the invitation and accepts
    a = operation(a, gid, 8, beta.name)
    a = expect_result(a, :invite_sent)
    {b, _invite} = TestClient.expect(b, :server_guild_invite, 10_000)

    accept = PacketWriter.new() |> PacketWriter.write_bits(1, 1) |> PacketWriter.to_binary()
    b = TestClient.send_packet(b, :client_guild_invite_response, accept)
    {b, _} = TestClient.expect(b, :server_guild_join, 10_000)
    b = expect_result(b, :you_joined)
    a = expect_result(a, :invite_accepted)
    {a, _} = TestClient.expect(a, :server_guild_member_change, 10_000)
    assert Manager.guild(gid).members |> Enum.sort() == Enum.sort([alpha.id, beta.id])

    # -- Guild chat reaches the other; a plain member has no officer chat
    b = chat(b, 15, gid, "reporting for duty", 11)
    {b, _} = TestClient.expect(b, :server_chat_accept, 10_000)
    {a, line} = expect_chat(a, "reporting for duty")
    assert %{channel: 15, chat_id: ^gid, from: from} = line
    assert from == beta.name

    b = chat(b, 16, gid, "officers only", 12)
    {b, refused} = TestClient.expect(b, :server_chat_result, 10_000)
    assert refused != <<>>

    # -- Alpha promotes Beta to the council; officer chat opens
    a = operation(a, gid, 6, beta.name)
    {b, _} = TestClient.expect(b, :server_guild_member_change, 10_000)
    b = expect_result(b, :promoted_member)
    assert Manager.state().guilds[gid].members[beta.id].rank == 1

    a = TestClient.clear(a)
    b = chat(b, 16, gid, "now an officer", 13)
    {b, _} = TestClient.expect(b, :server_chat_accept, 10_000)
    {a, officer} = expect_chat(a, "now an officer")
    assert officer.channel == 16

    # -- The message of the day and the roster
    a = operation(a, gid, 27, "Raid at eight")
    {b, _} = TestClient.expect(b, :server_guild_motd_update, 10_000)
    b = operation(b, gid, 11)
    {b, _} = TestClient.expect(b, :server_guild_roster, 10_000)

    # -- The bank: a perk gives tab 1; Beta (council) deposits an item and credits
    {:ok, _} = Guilds.apply_ops([{:perk, gid, 36, %{unlocked_at: DateTime.utc_now()}}])
    Manager.reload()
    # Item2 175: no bind bit (the bank refuses soulbound items).
    item = MailFixtures.give(ctx.beta, 175, 1)

    # -- No bank window open: refused; then both open it at the banker
    a = open_tab(a, gid, 0)
    a = expect_result(a, :banker_out_of_range)
    banker = npc(@banker)
    a = open_bank(a, banker)
    b = open_bank(b, banker)

    a = open_tab(a, gid, 0)
    {a, tab} = TestClient.expect(a, :server_guild_bank_tab_inventory, 10_000)
    assert tab != <<>>
    b = open_tab(b, gid, 0)
    {b, _} = TestClient.expect(b, :server_guild_bank_tab_inventory, 10_000)

    b = deposit(b, gid, item.id, 0, 3, 0)
    {b, _} = TestClient.expect(b, :server_item_delete, 10_000)
    {a, _} = TestClient.expect(a, :server_guild_bank_inventory_add, 10_000)
    assert [%{slot: 3, item_id: 175}] = Guilds.bank_items(gid, 0)

    b = money(b, gid, -30_000)
    {b, _} = TestClient.expect(b, :server_combat_reward, 10_000)
    {a, _} = TestClient.expect(a, :server_guild_influence_and_money, 10_000)
    assert Guilds.get(gid).data.money == 30_000

    # -- Alpha takes the item and the credits back (the bank must be empty to disband)
    [row] = Guilds.bank_items(gid, 0)
    a = withdraw(a, gid, BezgelorDb.Schema.GuildBankItem.guid(row), 0, 3)
    {a, _} = TestClient.expect(a, :server_item_add, 10_000)
    {a, _} = TestClient.expect(a, :server_guild_bank_withdraw, 10_000)
    assert Guilds.bank_items(gid, 0) == []

    a = money(a, gid, 30_000)
    {a, _} = TestClient.expect(a, :server_combat_reward, 10_000)
    assert Guilds.get(gid).data.money == 0
    assert [%{type: 1001}, %{type: 1000}] = Guilds.events(gid, :money)

    # -- Alpha kicks Beta
    a = operation(a, gid, 9, beta.name)
    {b, _} = TestClient.expect(b, :server_guild_remove, 10_000)
    b = expect_result(b, :kicked_you)
    {a, _} = TestClient.expect(a, :server_guild_member_remove, 10_000)
    assert Manager.guild_ids(beta.id) == []

    # -- Beta can no longer talk in guild chat; Alpha disbands
    b = chat(b, 15, gid, "can you hear me", 14)
    {b, _} = TestClient.expect(b, :server_chat_result, 10_000)

    a = operation(a, gid, 1)
    {a, _} = TestClient.expect(a, :server_guild_remove, 10_000)
    assert Manager.guild(gid) == nil
    assert Guilds.get(gid).deleted_at

    TestClient.close(a)
    TestClient.close(b)
    Process.sleep(300)
  end

  test "a member wears the guild's holomark, where the player wants it, until the guild is gone",
       ctx do
    alpha = ctx.alpha.character
    guid = BezgelorCore.EntityId.player(alpha.id)
    a = enter(ctx.port, ctx.alpha)
    b = enter(ctx.port, ctx.beta)

    # -- The founder wears it at once: the parts 4, 5 and 6 of GuildStandardPart, the projector, and
    #    the back and both shoulders seen from afar. The founder and the other player both see it.
    a = register(a, "Bright Banner", npc(@registrar))
    a = expect_result(a, :you_created)
    gid = Manager.guild_ids(alpha.id) |> hd()

    worn = %{52 => 2961, 54 => 2634, 55 => 2635, 56 => 5411, 61 => 5580, 62 => 5581, 63 => 5582}
    a = expect_holomark(a, guid, worn)
    b = expect_holomark(b, guid, worn)

    # -- Left shoulder off, near: kept in the character's flags (0x20 and 0x200), the other flags stay
    {:ok, _} = Characters.set_flag(alpha.id, 0x8, true)
    # (the flags told at the map's entry are still in the client's inbox)
    {a, entered} = TestClient.expect(a, :server_character_flags_updated, 10_000)
    assert entered == <<0::little-32>>
    a = holomark_choice(a, [1, 0, 0, 1])
    {a, flags} = TestClient.expect(a, :server_character_flags_updated, 10_000)
    assert flags == <<0x228::little-32>>
    near = %{52 => 2961, 54 => 2634, 55 => 2635, 56 => 5411, 61 => 7163, 63 => 7165}
    b = expect_holomark(b, guid, near)

    # -- Another background (part 61 is GuildBanner_IconBack_019)
    :ok = Manager.add_influence(gid, 1_000)
    a = modify_standard(a, gid, 61, 5, 6)
    a = expect_result(a, :standard_changed)
    changed = %{near | 54 => 5474}
    b = expect_holomark(b, guid, changed)

    # -- Who comes later sees it in the player's create
    character = :sys.get_state(Instance.via_tuple(@world_id, 1)).player_info[guid].character
    assert holomark(ServerEntityCreate.player_visuals(character)) == changed

    # -- No guild, no holomark
    a = operation(a, gid, 1)
    {a, _} = TestClient.expect(a, :server_guild_remove, 10_000)
    b = expect_holomark(b, guid, %{})

    TestClient.close(a)
    TestClient.close(b)
    Process.sleep(300)
  end

  test "a guild's members are told at login and see each other come and go", ctx do
    alpha = ctx.alpha.character
    beta = ctx.beta.character

    {:ok, guild} =
      Guilds.create(%{
        type: 1,
        name: "Old Guard",
        leader_id: alpha.id,
        ranks: BezgelorWorld.Guild.Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
        data: %{motd: "Welcome back", background_part_id: 4, foreground_part_id: 5, scan_lines_part_id: 6}
      })

    {:ok, _} = Guilds.apply_ops([{:member, guild.id, beta.id, %{rank: 9}}, {:affiliation, alpha.id, guild.id}])
    Manager.reload()

    a = enter(ctx.port, ctx.alpha)
    assert :server_guild_init in opcodes(a)

    b = enter(ctx.port, ctx.beta)
    assert :server_guild_init in opcodes(b)
    {a, _change} = TestClient.expect(a, :server_guild_member_change, 10_000)
    a = expect_result(a, :member_online)

    TestClient.close(b)
    {a, _} = TestClient.expect(a, :server_guild_member_change, 10_000)
    a = expect_result(a, :member_offline)

    TestClient.close(a)
    Process.sleep(300)
  end
end
