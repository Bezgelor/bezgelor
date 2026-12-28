defmodule BezgelorWorld.E2E.SocialSessionTest do
  @moduledoc """
  Friends, presence, whispers, channels, ignores and /who end to end with two
  headless clients (two accounts) in Northern Wilds. Every packet either client
  receives is checked by the real client's parser, so the layouts of all the
  social messages are exercised on the way.
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.SocialCase, only: [start_db: 0]
  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorDb.{Accounts, Characters, Realms}
  alias BezgelorProtocol.{PacketReader, PacketWriter, TcpListener}
  alias BezgelorWorld.Social.{Chat, Moderation, Presence}
  alias BezgelorWorld.TestClient

  @moduletag :database
  @moduletag timeout: 400_000

  @position {4150.8, -724.1, -5382.8}
  @unchecked [:server_entity_create, :server_entity_command, :server_item_add]

  setup_all do
    {:ok, _} =
      TcpListener.start_link(
        port: 0,
        handler: BezgelorProtocol.Connection,
        handler_opts: [connection_type: :world],
        name: :e2e_social_listener
      )

    on_exit(fn -> TcpListener.stop(:e2e_social_listener) end)
    {:ok, port: TcpListener.get_port(:e2e_social_listener)}
  end

  setup do
    start_db()
    on_exit(&BezgelorWorld.TestHelpers.stop_all_instances/0)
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
        level: 3,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 647,
        location_x: x,
        location_y: y,
        location_z: z
      })

    %{account: account, email: email, session_key: session_key, character: character}
  end

  # Log in and enter the world; the inbox keeps everything the server sent on the way.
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

  ## Client messages

  defp wstr(w, s), do: PacketWriter.write_wide_string(w, s)

  defp add_by_name(client, name, type, note \\ "") do
    payload =
      PacketWriter.new()
      |> wstr(name)
      |> wstr("")
      |> PacketWriter.write_bits(type, 4)
      |> wstr(note)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_friendship_add_by_name, payload)
  end

  defp invite_response(client, invite_id, response) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_uint64(invite_id)
      |> PacketWriter.write_bits(response, 3)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_friendship_invite_response, payload)
  end

  # ClientFriendshipGetLocations for one friend (realm 1: the server takes the character id).
  defp get_locations(client, character_id) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(1, 8)
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(character_id)
      |> PacketWriter.write_bits(0, 8)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_friendship_get_locations, payload)
  end

  defp whisper(client, name, text, message_id) do
    payload =
      PacketWriter.new()
      |> wstr(name)
      |> wstr("")
      |> wstr(text)
      |> PacketWriter.write_bits(0, 5)
      |> PacketWriter.write_uint16(message_id)
      |> PacketWriter.write_bits(0, 1)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat_whisper, payload)
  end

  defp say(client, channel, chat_id, text, message_id) do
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

  defp join(client, name, order) do
    payload =
      PacketWriter.new()
      |> PacketWriter.write_bits(18, 14)
      |> wstr(name)
      |> wstr("")
      |> PacketWriter.write_uint32(order)
      |> PacketWriter.to_binary()

    TestClient.send_packet(client, :client_chat_join, payload)
  end

  ## Server messages (just enough parsing)

  # ServerChat: channel 14, chat id 64, gm, self, auto 1 each, identity 78, from name, realm, presence 3, text
  defp parse_chat(payload) do
    r = PacketReader.new(payload)
    {:ok, channel, r} = PacketReader.read_bits(r, 14)
    {:ok, chat_id, r} = PacketReader.read_uint64(r)
    {:ok, gm, r} = PacketReader.read_bit(r)
    {:ok, _self, r} = PacketReader.read_bit(r)
    {:ok, auto, r} = PacketReader.read_bit(r)
    {:ok, _realm, r} = PacketReader.read_bits(r, 14)
    {:ok, from_id, r} = PacketReader.read_uint64(r)
    {:ok, from, r} = PacketReader.read_wide_string(r)
    {:ok, _realm_name, r} = PacketReader.read_wide_string(r)
    {:ok, _presence, r} = PacketReader.read_bits(r, 3)
    {:ok, text, _r} = PacketReader.read_wide_string(r)
    %{channel: channel, chat_id: chat_id, gm: gm == 1, auto: auto == 1, from_id: from_id, from: from, text: text}
  end

  # ServerFriendshipLastOnlineUpdate: realm 14, id 64, float
  defp parse_last_online(payload) do
    r = PacketReader.new(payload)
    {:ok, _, r} = PacketReader.read_bits(r, 14)
    {:ok, id, r} = PacketReader.read_uint64(r)
    {:ok, days, _} = PacketReader.read_float32(r)
    {id, days}
  end

  defp chats(client), do: for({:server_chat, payload} <- client.inbox, do: parse_chat(payload))

  defp expect_chat(client, text) do
    {client, payload} = TestClient.expect(client, :server_chat)
    chat = parse_chat(payload)
    if chat.text == text, do: {client, chat}, else: expect_chat(client, text)
  end

  # ServerChatJoin: channel 14, chat id 64
  defp join_chat_id(payload) do
    r = PacketReader.new(payload)
    {:ok, _channel, r} = PacketReader.read_bits(r, 14)
    {:ok, chat_id, _} = PacketReader.read_uint64(r)
    chat_id
  end

  test "login, friend invite, presence, player info", ctx do
    a = enter(ctx.port, ctx.alpha)
    alpha = ctx.alpha.character
    beta = ctx.beta.character

    # What the server sends a player entering the world: the lists, and the chat channels.
    ops = opcodes(a)

    for op <- [
          :server_friendship_list,
          :server_friendship_invite_list,
          :server_friendship_account_personal_status,
          :server_friendship_ignore_strangers_state,
          :server_friendship_account_list,
          :server_friendship_account_invite_list,
          :server_chat_zone_change
        ] do
      assert op in ops, "#{op} not sent at login"
    end

    # Zone, Trade and Nexus are joined; the zone channel is the world's.
    joins = for {:server_chat_join, payload} <- a.inbox, do: join_chat_id(payload)
    assert length(joins) == 3
    assert Chat.zone_chat_id(426) in joins
    assert Chat.realm_channel(:trade) in joins and Chat.realm_channel(:nexus) in joins

    a = TestClient.clear(a)
    b = enter(ctx.port, ctx.beta) |> TestClient.clear()

    # Alpha invites Beta; Beta is told; Alpha too ("friend invited").
    a = add_by_name(a, beta.name, 0, "be my friend")
    {a, _} = TestClient.expect(a, :server_friendship_result)
    {b, invites} = TestClient.expect(b, :server_friendship_invite_list)
    <<1::little-16, invite_id::little-64, _::bits>> = invites

    # Beta answers "mutual": both have each other.
    b = invite_response(b, invite_id, 0)
    {b, _} = TestClient.expect(b, :server_friendship_invite_remove)
    {b, _} = TestClient.expect(b, :server_friendship_add)
    {a, _} = TestClient.expect(a, :server_friendship_add)

    # Alpha's client learns Beta is online. Locations are not pushed: the client asks
    # for them when the Friends tab is open, and the server then answers.
    {a, online} = TestClient.expect(a, :server_friendship_last_online_update)
    assert {beta_id, +0.0} = parse_last_online(online)
    assert beta_id == beta.id
    {a, _} = TestClient.collect(a, 300)
    refute :server_friendship_location_update in opcodes(a)

    a = get_locations(a, beta.id)
    {a, _} = TestClient.expect(a, :server_friendship_location_update)

    # Who is Beta? (ClientPlayerInfoRequest, type friend)
    info =
      PacketWriter.new()
      |> PacketWriter.write_bits(2, 4)
      |> PacketWriter.write_bits(1, 14)
      |> PacketWriter.write_uint64(beta.id)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_player_info_request, info)
    {a, _} = TestClient.expect(a, :server_player_info_full_response)

    # Beta changes zone: Alpha is not told, and gets the new place when it asks. (596, Northern Wilds' area
    # around 647: a zone Beta really is in, so the server takes the report where it
    # works zones out from the map, BezgelorProtocol.WorldZone.)
    zone_change = PacketWriter.new() |> PacketWriter.write_bits(647, 15) |> PacketWriter.write_bits(596, 15) |> PacketWriter.to_binary()
    b = TestClient.send_packet(b, :client_zone_change, zone_change)
    wait_until(fn -> Presence.get(beta.id).world_zone_id == 596 end)
    a = TestClient.clear(a)
    {a, _} = TestClient.collect(a, 300)
    refute :server_friendship_location_update in opcodes(a)

    a = get_locations(a, beta.id)
    {a, location} = TestClient.expect(a, :server_friendship_location_update)
    assert <<1, _rest::binary>> = location

    # Beta logs out: Alpha's client shows it offline (days since, never 0)...
    TestClient.close(b)
    {a, offline} = TestClient.expect(a, :server_friendship_last_online_update)
    assert {^beta_id, days} = parse_last_online(offline)
    assert days < 0.0
    refute Presence.online?(beta.id)

    # ...and online again when it returns.
    b = enter(ctx.port, ctx.beta)
    {a, back} = TestClient.expect(a, :server_friendship_last_online_update)
    assert {^beta_id, +0.0} = parse_last_online(back)
    assert alpha.id != beta.id

    # Beta's list was loaded at login: the mutual friend is in it.
    assert :server_friendship_list in opcodes(b)
    {a, _} = {a, nil}

    TestClient.close(a)
    TestClient.close(b)
    Process.sleep(300)
  end

  test "whispers, channels, zone chat, ignores, /who, mutes and GM whispers", ctx do
    alpha = ctx.alpha.character
    beta = ctx.beta.character

    a = enter(ctx.port, ctx.alpha) |> TestClient.clear()
    b = enter(ctx.port, ctx.beta) |> TestClient.clear()

    # Whispers both ways.
    a = whisper(a, beta.name, "psst", 5)
    {a, accept} = TestClient.expect(a, :server_chat_accept)
    assert <<5::little-16, _::bits>> = accept
    {b, whispered} = expect_chat(b, "psst")
    assert %{channel: 6, from: from, from_id: from_id} = whispered
    assert from == alpha.name and from_id == alpha.id

    b = whisper(b, alpha.name, "hello back", 6)
    {b, _} = TestClient.expect(b, :server_chat_accept)
    {a, reply} = expect_chat(a, "hello back")
    assert reply.channel == 6

    # A whisper to nobody.
    a = whisper(a, "Nobodyatallxyz", "anyone?", 7)
    {a, fail} = TestClient.expect(a, :server_chat_whisper_fail)
    assert fail != <<>>

    # Zone chat and Say reach Beta; the zone line carries the channel's chat id.
    zone = Chat.zone_chat_id(426)
    a = say(a, 9, zone, "to the zone", 8)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    {b, line} = expect_chat(b, "to the zone")
    assert line.channel == 9 and line.chat_id == zone and line.from_id == alpha.id

    a = say(a, 4, 0, "right here", 9)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    {b, line} = expect_chat(b, "right here")
    assert line.channel == 4

    # Trade reaches everyone.
    trade = Chat.realm_channel(:trade)
    a = say(a, 11, trade, "WTS", 10)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    {b, line} = expect_chat(b, "WTS")
    assert line.channel == 11 and line.chat_id == trade

    # A custom channel: join, talk, list.
    a = join(a, "Tanks", 1)
    {a, joined} = TestClient.expect(a, :server_chat_join)
    tanks = join_chat_id(joined)
    b = join(b, "tanks", 2)
    {b, _} = TestClient.expect(b, :server_chat_join)

    a = say(a, 18, tanks, "pull in 5", 11)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    {b, line} = expect_chat(b, "pull in 5")
    assert line.channel == 18 and line.chat_id == tanks

    list = PacketWriter.new() |> PacketWriter.write_bits(18, 14) |> PacketWriter.write_uint64(tanks) |> PacketWriter.to_binary()
    b = TestClient.send_packet(b, :client_chat_list, list)
    {b, _} = TestClient.expect(b, :server_chat_list)

    # /who finds Beta by name.
    who =
      PacketWriter.new()
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.write_bits(6, 4)
      |> wstr(String.slice(beta.name, 0, 5))
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_who_request, who)
    {a, answer} = TestClient.expect(a, :server_who_response)
    assert <<count::little-32, _::bits>> = answer
    assert count >= 1

    # Beta ignores Alpha: whispers, channel lines, zone chat and group invites stop.
    b = add_by_name(b, alpha.name, 1)
    {b, _} = TestClient.expect(b, :server_friendship_add)
    Process.sleep(200)
    b = TestClient.clear(b)

    a = whisper(a, beta.name, "can you hear me", 12)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    a = say(a, 18, tanks, "still there", 13)
    {a, _} = TestClient.expect(a, :server_chat_accept)
    a = say(a, 9, zone, "zone again", 14)
    {a, _} = TestClient.expect(a, :server_chat_accept)

    invite =
      PacketWriter.new() |> wstr(beta.name) |> wstr("") |> PacketWriter.to_binary()

    a = TestClient.send_packet(a, :client_group_invite, invite)
    {a, _} = TestClient.expect(a, :server_group_invite_result)

    {b, _} = TestClient.collect(b, 1_000)
    heard = chats(b)
    refute Enum.any?(heard, &(&1.text in ["can you hear me", "still there", "zone again"]))
    refute :server_group_invite_received in opcodes(b)

    # Alpha is muted by an administrator: the line is refused and Alpha is told.
    {:ok, mute} =
      Moderation.mute(%{character_id: alpha.id, account_id: alpha.account_id, minutes: 5, reason: "e2e"})

    a = TestClient.clear(a)
    a = whisper(a, beta.name, "muted whisper", 15)
    {a, result} = TestClient.expect(a, :server_chat_result)
    assert result != <<>>
    {a, notice} = expect_chat(a, "You have been silenced until " <> Calendar.strftime(mute.expires_at, "%Y-%m-%d %H:%M UTC") <> ". Reason: e2e")
    assert notice.channel == 2

    {:ok, _} = Moderation.lift(mute.id, nil)
    {a, _} = expect_chat(a, "You are no longer silenced.")

    # An administrator whispers Beta.
    assert :ok = Moderation.gm_whisper("Team", beta.id, "hello from the team", nil)
    {b, gm} = expect_chat(b, "hello from the team")
    assert gm.gm and gm.from == "GM Team" and gm.channel == 6

    TestClient.close(a)
    TestClient.close(b)
    Process.sleep(300)
  end
end
