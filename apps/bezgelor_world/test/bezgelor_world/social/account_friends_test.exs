defmodule BezgelorWorld.Social.AccountFriendsTest do
  @moduledoc "Account friends, the account settings, and who-is-this answers."
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.SocialCase

  alias BezgelorDb.{AccountFriends, Accounts, Friendships}
  alias BezgelorProtocol.Packets.World.Friendship, as: F
  alias BezgelorProtocol.Packets.World.{
    ClientPlayerInfoRequest,
    ServerPlayerInfoBasicResponse,
    ServerPlayerInfoFullResponse
  }

  alias BezgelorWorld.Handler.PlayerInfoHandler
  alias BezgelorWorld.Social.{Friends, Info, Presence}

  @moduletag :database

  setup do
    start_db()
    a = create_character("Alfa")
    b = create_character("Bravo")
    login(a, :a)
    login(b, :b)
    for tag <- [:a, :b], do: packets(tag)
    {:ok, a: a, b: b, a_email: Accounts.get_by_id(a.account_id).email, b_email: Accounts.get_by_id(b.account_id).email}
  end

  defp result(code), do: encode(%F.Result{result: code})

  describe "account friend invites" do
    test "by email: invite, accept, both sides get the list", %{a: a, b: b, b_email: email} do
      Friends.account(a.id, {:add_by_email, String.upcase(email), "hi"})
      settle()

      assert expect(:a, :server_friendship_result) == result(17)
      assert expect(:b, :server_friendship_account_invite_list)

      invite = AccountFriends.pending_invite(a.account_id, b.account_id)
      Friends.account(b.id, {:invite_response, invite.id, true})
      settle()

      assert expect(:b, :server_friendship_account_invite_remove) ==
               encode(%F.AccountInviteRemove{account_id: b.account_id, id: invite.id})

      id = AccountFriends.friendship_id(a.account_id, b.account_id)
      assert id

      assert expect(:a, :server_friendship_account_list) ==
               encode(%F.AccountList{
                 friends: [
                   %{
                     account_id: b.account_id,
                     id: id,
                     public_note: "",
                     days_since_login: 0.0,
                     private_note: "",
                     # no nickname set (report 2875): the character's name
                     display_name: b.name,
                     presence: 0,
                     characters: [
                       %{
                         name: b.name,
                         identity: {1, b.id},
                         class: b.class,
                         race: b.race,
                         path: 0,
                         level: b.level,
                         world_zone_id: 100,
                         faction: b.faction_id
                       }
                     ]
                   }
                 ]
               })
    end

    test "an invitation carries no character's name: when it is sent, at login and after a decline",
         %{a: a, b: b, b_email: email} do
      number = "Account #{a.account_id}"
      Friends.account(a.id, {:add_by_email, email, "hi"})
      settle()
      assert invited_by(expect(:b, :server_friendship_account_invite_list)) == [number]
      # the one who invited hears that it was sent, and nothing of the other account
      assert packets(:a) == [{:server_friendship_result, result(17)}]

      for {who, tag} <- [{a, :a}, {b, :b}] do
        logout(who, Presence.connection(who.id))
        login(who, tag)
      end

      assert invited_by(expect(:b, :server_friendship_account_invite_list)) == [number]
      at_login = packets(:a)
      assert {:server_friendship_account_list, encode(%F.AccountList{friends: []})} in at_login

      assert {:server_friendship_account_invite_list,
              encode(%F.AccountInviteList{account_id: a.account_id, invites: []})} in at_login

      # with a nickname, the nickname
      {:ok, _} = AccountFriends.update_social(a.account_id, %{nickname: "Alfa Prime"})
      logout(b, Presence.connection(b.id))
      login(b, :b)
      assert invited_by(expect(:b, :server_friendship_account_invite_list)) == ["Alfa Prime"]

      for tag <- [:a, :b], do: packets(tag)
      invite = AccountFriends.pending_invite(a.account_id, b.account_id)
      Friends.account(b.id, {:invite_response, invite.id, false})
      settle()

      assert packets(:b) == [
               {:server_friendship_account_invite_remove,
                encode(%F.AccountInviteRemove{account_id: b.account_id, id: invite.id})}
             ]

      assert packets(:a) == []
    end

    test "once it is accepted both see a character's name, also while the friend is invisible or offline",
         %{a: a, b: b} do
      {:ok, invite} = AccountFriends.create_invite(a.account_id, b.account_id, nil, 60)
      {:ok, _} = AccountFriends.update_social(b.account_id, %{presence: 3})
      Friends.account(b.id, {:invite_response, invite.id, true})
      settle()
      assert friend_name(expect(:a, :server_friendship_account_list)) == b.name
      assert friend_name(expect(:b, :server_friendship_account_list)) == a.name

      logout(b, Presence.connection(b.id))
      logout(a, Presence.connection(a.id))
      packets(:a)
      login(a, :a)
      assert friend_name(expect(:a, :server_friendship_account_list)) == b.name
    end

    test "by upgrading a character friend, and by adding a character with the account type",
         %{a: a, b: b} do
      Friends.account(a.id, {:upgrade, {1, b.id}, nil})
      settle()
      assert expect(:a, :server_friendship_result) == result(17)
      assert AccountFriends.pending_invite(a.account_id, b.account_id)

      c = create_character("Charlie")
      login(c, :c)
      Friends.add_by_name(a.id, c.name, "", 8, "account please")
      settle()
      assert AccountFriends.pending_invite(a.account_id, c.account_id)
    end

    test "refusals: yourself, unknown email, duplicates, already friends, blocked", %{a: a, b: b, a_email: mine, b_email: theirs} do
      Friends.account(a.id, {:add_by_email, mine, nil})
      Friends.account(a.id, {:add_by_email, "nobody@nowhere.test", nil})
      Friends.account(a.id, {:add_by_email, theirs, nil})
      Friends.account(a.id, {:add_by_email, theirs, nil})
      settle()

      results = for {:server_friendship_result, data} <- packets(:a), do: data
      # self 29, not found 0, sent 17, already queued 16
      assert results == Enum.map([29, 0, 17, 16], &result/1)

      {:ok, _} = AccountFriends.create(a.account_id, b.account_id)
      Friends.account(a.id, {:add_by_email, theirs, nil})
      settle()
      assert expect(:a, :server_friendship_result) == result(3)

      other = create_character("Delta")
      AccountFriends.update_social(other.account_id, %{block_friend_requests: true})
      Friends.account(a.id, {:add_by_email, Accounts.get_by_id(other.account_id).email, nil})
      settle()
      assert expect(:a, :server_friendship_result) == result(36)
    end

    test "decline and expiry", %{a: a, b: b} do
      {:ok, invite} = AccountFriends.create_invite(a.account_id, b.account_id, nil, 60)
      Friends.account(b.id, {:invite_response, invite.id, false})
      settle()
      assert AccountFriends.friendship_id(a.account_id, b.account_id) == nil
      assert AccountFriends.get_invite(invite.id) == nil

      {:ok, old} = AccountFriends.create_invite(a.account_id, b.account_id, nil, -1)
      Friends.account(b.id, {:invite_response, old.id, true})
      settle()
      assert expect(:b, :server_friendship_result) == result(8)
      assert AccountFriends.friendship_id(a.account_id, b.account_id) == nil

      Friends.account(b.id, {:invite_response, 424_242, true})
      settle()
      assert expect(:b, :server_friendship_result) == result(7)
    end
  end

  describe "an account friendship" do
    setup %{a: a, b: b} do
      {:ok, friendship} = AccountFriends.create(a.account_id, b.account_id)
      logout(a, Presence.connection(a.id))
      logout(b, Presence.connection(b.id))
      login(a, :a)
      login(b, :b)
      for tag <- [:a, :b], do: packets(tag)
      {:ok, friendship: friendship}
    end

    test "notes, nickname and public note", %{a: a, b: b, friendship: f} do
      Friends.account(a.id, {:set_private_data, f.id, "owes me"})
      settle()
      assert expect(:a, :server_friendship_account_private_note) == encode(%F.AccountPrivateNote{id: f.id, note: "owes me"})
      assert AccountFriends.get(f.id, a.account_id).note == "owes me"
      assert AccountFriends.get(f.id, b.account_id).note == nil

      Friends.account(a.id, {:set_display_name, "Alfa Prime"})
      settle()

      assert expect(:b, :server_friendship_account_display_name_update) ==
               encode(%F.AccountDisplayNameUpdate{account_id: a.account_id, display_name: "Alfa Prime"})

      assert AccountFriends.social(a.account_id).nickname == "Alfa Prime"

      Friends.account(a.id, {:set_public_note, "raid leader"})
      settle()

      assert expect(:b, :server_friendship_account_public_note) ==
               encode(%F.AccountPublicNote{account_id: a.account_id, note: "raid leader"})

      # nicknames are unique and tidy
      Friends.account(b.id, {:set_display_name, "alfa prime"})
      Friends.account(b.id, {:set_display_name, "bad<>name"})
      settle()
      results = for {:server_friendship_result, data} <- packets(:b), do: data
      assert results == [result(39), result(33)]
    end

    test "a nickname can't be another player's character name; one's own is fine", %{a: a, b: b} do
      Friends.account(a.id, {:set_display_name, String.upcase(b.name)})
      settle()
      assert expect(:a, :server_friendship_result) == result(39)
      assert AccountFriends.social(a.account_id).nickname == nil

      Friends.account(a.id, {:set_display_name, a.name})
      settle()
      assert AccountFriends.social(a.account_id).nickname == a.name
    end

    test "presence and the settings the client sets", %{a: a, b: b} do
      Friends.set_presence(a.id, 2)
      settle()
      assert expect(:b, :server_friendship_account_presence_update) ==
               encode(%F.AccountPresenceUpdate{account_id: a.account_id, presence: 2})

      assert AccountFriends.social(a.account_id).presence == 2
      assert Presence.get(a.id).presence == 2

      Friends.set_auto_response(a.id, "back soon", "do not disturb")
      Friends.set_ignore_strangers(a.id, true)
      Friends.set_block(a.id, true)
      settle()
      social = AccountFriends.social(a.account_id)
      assert {social.away_message, social.busy_message} == {"back soon", "do not disturb"}
      assert social.ignore_strangers and social.block_friend_requests
      assert Presence.get(a.id).block_friend_requests

      states = for {:server_friendship_ignore_strangers_state, data} <- packets(:a), do: data
      assert encode(%F.IgnoreStrangersState{flags: 1}) in states

      # a friend request from b is now refused for a's settings
      Friends.add_by_name(b.id, a.name, "", 0, nil)
      settle()
      assert expect(:b, :server_friendship_result) == result(26)
    end

    test "an account friend hears about logins, zones and levels", %{a: a, friendship: f} do
      logout(a, Presence.connection(a.id))

      assert expect(:b, :server_friendship_account_update) ==
               encode(%F.AccountUpdate{account_id: a.account_id, presence: 0, characters: []})

      login(a, :a)
      assert %{characters: [%{name: name}]} = decode_update(expect(:b, :server_friendship_account_update))
      assert name == a.name

      Presence.zone_changed(a.id, 888)
      settle()

      assert expect(:b, :server_friendship_account_character_zone_changed) ==
               encode(%F.AccountCharacterZoneChanged{zones: [{f.id, {1, a.id}, 888}]})

      Presence.level_changed(a.id, 12)
      settle()

      assert expect(:b, :server_friendship_account_character_level_update) ==
               encode(%F.AccountCharacterLevelUpdate{account_id: a.account_id, identity: {1, a.id}, level: 12})
    end

    test "removing the friendship tells both", %{a: a, b: b, friendship: f} do
      Friends.account(a.id, {:remove, f.id})
      settle()
      assert expect(:a, :server_friendship_account_removed) == encode(%F.AccountRemoved{id: f.id})
      assert expect(:b, :server_friendship_account_removed) == encode(%F.AccountRemoved{id: f.id})
      assert AccountFriends.count(a.account_id) == 0

      Friends.account(a.id, {:remove, f.id})
      settle()
      assert expect(:a, :server_friendship_result) == result(5)
      _ = b
    end
  end

  describe "who is this" do
    defp ask(asker, target, type) do
      request = %ClientPlayerInfoRequest{type: type, realm_id: 1, id: target.id}

      if type in ClientPlayerInfoRequest.basic_types(),
        do: PlayerInfoHandler.basic_response(request),
        else: Info.full(Presence.get(asker.id), request)
    end

    test "online: no last-online time", %{a: a, b: b} do
      assert %ServerPlayerInfoFullResponse{name: name, level: 5, last_online_days: nil, result_code: 0} = ask(a, b, 2)
      assert name == b.name
      assert %ServerPlayerInfoBasicResponse{name: ^name, faction: 166} = ask(a, b, 0)
      assert %ServerPlayerInfoBasicResponse{} = ask(a, b, 9)
    end

    test "offline: days since, positive", %{a: a} do
      offline = create_character("Delta")
      {:ok, _} = Friendships.put(a.id, offline.id, 0)
      Friendships.touch_last_online(offline.id)
      assert %ServerPlayerInfoFullResponse{last_online_days: days} = ask(a, offline, 2)
      assert days > 0 and days < 0.01
    end

    test "unknown characters are not found", %{a: a} do
      assert %ServerPlayerInfoFullResponse{result_code: 1} = ask(a, %{id: 99_999_999}, 2)
      assert %ServerPlayerInfoBasicResponse{result_code: 1} = ask(a, %{id: 99_999_999}, 0)
    end

    test "an invisible character looks offline to strangers, online to its friends", %{a: a, b: b} do
      Friends.set_presence(b.id, 3)
      settle()
      assert %ServerPlayerInfoFullResponse{last_online_days: days} = ask(a, b, 2)
      assert days > 0

      {:ok, _} = Friendships.put(b.id, a.id, 0)
      logout(b, Presence.connection(b.id))
      login(b, :b)
      Friends.set_presence(b.id, 3)
      settle()
      assert %ServerPlayerInfoFullResponse{last_online_days: nil} = ask(a, b, 2)
    end
  end

  # AccountInviteList: account id 32, count 32, then per invitation its id 64, 2 bits, the name, the note, days 32, seen 32.
  defp invited_by(payload) do
    alias BezgelorProtocol.PacketReader
    {:ok, _account_id, r} = PacketReader.read_uint32(PacketReader.new(payload))
    {:ok, count, r} = PacketReader.read_uint32(r)

    {names, _r} =
      Enum.map_reduce(List.duplicate(nil, count), r, fn nil, r ->
        {:ok, _id, r} = PacketReader.read_uint64(r)
        {:ok, _, r} = PacketReader.read_bits(r, 2)
        {:ok, name, r} = PacketReader.read_wide_string(r)
        {:ok, _note, r} = PacketReader.read_wide_string(r)
        {:ok, _days, r} = PacketReader.read_bits(r, 32)
        {:ok, _seen, r} = PacketReader.read_uint32(r)
        {name, r}
      end)

    names
  end

  # AccountList with one friend: count 32, account id 32, id 64, public note, days 32, private note, the name.
  defp friend_name(payload) do
    alias BezgelorProtocol.PacketReader
    {:ok, 1, r} = PacketReader.read_uint32(PacketReader.new(payload))
    {:ok, _account_id, r} = PacketReader.read_uint32(r)
    {:ok, _id, r} = PacketReader.read_uint64(r)
    {:ok, _note, r} = PacketReader.read_wide_string(r)
    {:ok, _days, r} = PacketReader.read_bits(r, 32)
    {:ok, _note, r} = PacketReader.read_wide_string(r)
    {:ok, name, _r} = PacketReader.read_wide_string(r)
    name
  end

  # AccountUpdate: account id 32, presence 3, count 32, then the character's name.
  defp decode_update(payload) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(payload)
    {:ok, account_id, r} = PacketReader.read_uint32(r)
    {:ok, presence, r} = PacketReader.read_bits(r, 3)
    {:ok, count, r} = PacketReader.read_uint32(r)
    names = decode_names(r, count, [])
    %{account_id: account_id, presence: presence, characters: Enum.map(names, &%{name: &1})}
  end

  defp decode_names(_r, 0, acc), do: Enum.reverse(acc)

  defp decode_names(r, n, acc) do
    alias BezgelorProtocol.PacketReader
    {:ok, name, r} = PacketReader.read_wide_string(r)
    # skip the rest of a CharacterData: identity 78, class 14, race 14, path 32, level 32, zone 15, faction 14
    {:ok, _, r} = PacketReader.read_bits(r, 78)
    {:ok, _, r} = PacketReader.read_bits(r, 14 + 14 + 32 + 32 + 15 + 14)
    decode_names(r, n - 1, [name | acc])
  end
end
