defmodule BezgelorWorld.Social.FriendsTest do
  @moduledoc """
  Friends, rivals, ignores, invites and presence notifications through the
  running services, with real database characters and fake connections.
  """
  use ExUnit.Case, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.SocialCase

  alias BezgelorDb.Friendships
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Friendship, as: F
  alias BezgelorWorld.Handler.BugReportHandler
  alias BezgelorWorld.Social.{Friends, Presence}

  @moduletag :database

  setup do
    start_db()

    a = create_character("Alfa")
    b = create_character("Bravo")
    c = create_character("Charlie")
    conns = %{a: login(a, :a), b: login(b, :b), c: login(c, :c)}

    # Drop the login packets.
    for tag <- [:a, :b, :c], do: packets(tag)
    {:ok, a: a, b: b, c: c, conns: conns}
  end

  defp identity(c), do: {1, c.id}

  defp teleport_to_zone_777(a, conns) do
    Presence.online(%{
      character_id: a.id,
      account_id: a.account_id,
      name: a.name,
      faction: a.faction_id,
      race: a.race,
      class: a.class,
      sex: a.sex,
      path: 0,
      level: a.level,
      world_id: 2,
      instance_id: 1,
      world_zone_id: 777,
      guid: 1,
      connection: conns.a
    })

    settle()
  end

  # The expiry (days, float32) of the first invite in a ServerFriendshipInviteList:
  # count 16 bits, invite id 64, identity 14 + 64, seen 3, then the float.
  defp invite_days(payload) do
    alias BezgelorProtocol.PacketReader
    r = PacketReader.new(payload)
    {:ok, 1, r} = PacketReader.read_bits(r, 16)
    {:ok, _, r} = PacketReader.read_uint64(r)
    {:ok, _, r} = PacketReader.read_bits(r, 14)
    {:ok, _, r} = PacketReader.read_uint64(r)
    {:ok, _, r} = PacketReader.read_bits(r, 3)
    {:ok, days, _} = PacketReader.read_float32(r)
    days
  end

  describe "login" do
    test "the player gets its list, its invites and its account state", %{a: a, b: b} do
      {:ok, _} = Friendships.put(a.id, b.id, 0, "hello")
      {:ok, _} = Friendships.create_invite(b.id, a.id, "friend?", 60)

      # a logs in again (new session)
      logout(a, nil)
      login(a, :a2)

      login_packets = Map.new(packets(:a2))

      assert login_packets.server_friendship_list ==
               encode(%F.List{
                 friends: [
                   %{id: Friendships.get_pair(a.id, b.id).id, identity: identity(b), note: "hello", type: 0}
                 ]
               })

      invite = Friendships.pending_invite(b.id, a.id)

      payload = login_packets.server_friendship_invite_list
      days = invite_days(payload)
      # an hour (60 minutes) was asked for; a little of it has gone by
      assert days > 0.04 and days <= 60 / 1440

      assert payload ==
               encode(%F.InviteList{
                 invites: [
                   %{
                     id: invite.id,
                     identity: identity(b),
                     seen: 0,
                     expiry_days: days,
                     note: "friend?",
                     name: b.name,
                     class: b.class,
                     path: 0,
                     level: b.level
                   }
                 ]
               })

      assert login_packets.server_friendship_account_personal_status ==
               encode(%F.AccountPersonalStatus{public_note: "", nickname: "", presence: 0, block_stranger_requests: false})
    end

    test "login initializes offline status for listed friends", %{a: a} do
      offline_friend = create_character("Delta")
      {:ok, friendship} = Friendships.put(a.id, offline_friend.id, 0)
      Friendships.touch_last_online(offline_friend.id)

      logout(a, nil)
      login(a, :a2)
      settle()

      assert expect(:a2, :server_friendship_list) ==
               encode(%F.List{
                 friends: [
                   %{id: friendship.id, identity: identity(offline_friend), note: nil, type: 0}
                 ]
               })

      # The client requests full details after loading the list. Its callback
      # replaces the friend's timestamp even if an earlier update set it.
      request = %BezgelorProtocol.Packets.World.ClientPlayerInfoRequest{
        type: 2,
        realm_id: 1,
        id: offline_friend.id
      }

      response = BezgelorWorld.Social.Info.full(Presence.get(a.id), request)
      reader = PacketReader.new(encode(response))
      {:ok, 0, reader} = PacketReader.read_bits(reader, 3)
      {:ok, 1, reader} = PacketReader.read_bits(reader, 14)
      {:ok, id, reader} = PacketReader.read_uint64(reader)
      assert id == offline_friend.id
      {:ok, length, reader} = PacketReader.read_bits(reader, 16)
      {:ok, _, reader} = PacketReader.read_bits(reader, length * 16)
      # faction, class/path flag, path, class, level
      {:ok, _, reader} = PacketReader.read_bits(reader, 14 + 1 + 3 + 14 + 32)
      {:ok, 1, reader} = PacketReader.read_bits(reader, 1)
      {:ok, days, _} = PacketReader.read_float32(reader)
      assert days < 0.0
      assert_in_delta days, -response.last_online_days, 1.0e-6
    end

    test "friends who are online hear it, with a last-online of 0", %{a: a, b: b} do
      {:ok, _} = Friendships.put(b.id, a.id, 0)
      # b's list is loaded at login; log b in again so the relation is there
      logout(b, nil)
      b_conn = login(b, :b2)
      packets(:b2)

      logout(a, nil)
      # b hears that a went offline, then that it is back
      assert expect(:b2, :server_friendship_last_online_update) !=
               encode(%F.LastOnlineUpdate{identity: identity(a), days: 0.0})

      login(a, :a2)

      assert expect(:b2, :server_friendship_last_online_update) ==
               encode(%F.LastOnlineUpdate{identity: identity(a), days: 0.0})

      _ = b_conn
    end

    # The FriendsList addon's OnFriendshipLocation reads its window, which exists
    # only once the Friends tab has been opened; a location update that arrives
    # at login (before that) raises a Lua error. Locations are sent on request.
    test "login sends no location update, the player asks for them", %{a: a, b: b} do
      {:ok, _friendship} = Friendships.put(a.id, b.id, 0)
      logout(a, nil)
      login(a, :a2)

      refute received?(:a2, :server_friendship_location_update)
    end

  end

  describe "invites" do
    test "an invite reaches the invitee, who accepts: only the inviter has an entry", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 0, "be my friend")
      settle()

      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 17})
      invites = expect(:b, :server_friendship_invite_list)
      assert invites =~ "be my friend" or byte_size(invites) > 10

      invite = Friendships.pending_invite(a.id, b.id)
      assert invite

      Friends.respond(b.id, invite.id, 1)
      settle()

      assert expect(:b, :server_friendship_invite_remove) == encode(%F.InviteRemove{id: invite.id})
      friendship = Friendships.get_pair(a.id, b.id)
      assert friendship.type == 0
      assert Friendships.get_pair(b.id, a.id) == nil
      assert Friendships.pending_invite(a.id, b.id) == nil

      assert expect(:a, :server_friendship_add) ==
               encode(%F.Add{friend: %{id: friendship.id, identity: identity(b), note: nil, type: 0}})

      # the inviter sees the new friend is online, and where
      assert expect(:a, :server_friendship_last_online_update) ==
               encode(%F.LastOnlineUpdate{identity: identity(b), days: 0.0})

      refute received?(:a, :server_friendship_location_update)

      assert Friends.friend?(a.id, b.id)
      refute Friends.friend?(b.id, a.id)
    end

    test "mutual adds the invitee's entry as well", %{a: a, b: b} do
      Friends.add_by_identity(a.id, identity(b), 0, nil)
      settle()
      invite = Friendships.pending_invite(a.id, b.id)

      Friends.respond(b.id, invite.id, 0)
      settle()

      assert Friendships.get_pair(a.id, b.id).type == 0
      assert Friendships.get_pair(b.id, a.id).type == 0
      assert Friends.friend?(b.id, a.id)
    end

    test "declining removes the invite and nothing else", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      invite = Friendships.pending_invite(a.id, b.id)

      Friends.respond(b.id, invite.id, 2)
      settle()

      assert Friendships.pending_invite(a.id, b.id) == nil
      assert Friendships.get_pair(a.id, b.id) == nil
      assert expect(:b, :server_friendship_invite_remove) == encode(%F.InviteRemove{id: invite.id})
    end

    test "answering ignore on the invite makes the invitee ignore the inviter", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      invite = Friendships.pending_invite(a.id, b.id)

      Friends.respond(b.id, invite.id, 3)
      settle()

      assert Friendships.get_pair(b.id, a.id).type == 1
      assert Friends.ignores?(b.id, a.id)
      assert Friendships.get_pair(a.id, b.id) == nil
    end

    test "an offline player gets the invite when it logs in", %{a: a} do
      offline = create_character("Delta")
      Friends.add_by_name(a.id, offline.name, "", 0, "hi")
      settle()
      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 17})
      assert Friendships.pending_invite(a.id, offline.id)

      login(offline, :d)
      assert expect(:d, :server_friendship_invite_list)
    end

    test "unknown invites, unknown players, yourself, the other faction", %{a: a, b: b} do
      Friends.respond(b.id, 999_999, 1)
      Friends.add_by_name(a.id, "Nobodyxyz", "", 0, nil)
      Friends.add_by_name(a.id, a.name, "", 0, nil)
      enemy = create_character("Enemy", %{race: 4, faction_id: 167})
      Friends.add_by_name(a.id, enemy.name, "", 0, nil)
      settle()

      assert expect(:b, :server_friendship_result) == encode(%F.Result{result: 7})

      results = for {:server_friendship_result, data} <- packets(:a), do: data
      assert results == Enum.map([0, 29, 2], &encode(%F.Result{result: &1}))
    end

    test "a second invite while one is pending, and an unseen flag", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      results = for {:server_friendship_result, data} <- packets(:a), do: data
      assert results == [encode(%F.Result{result: 17}), encode(%F.Result{result: 16})]

      invite = Friendships.pending_invite(a.id, b.id)
      Friends.mark_seen(b.id, [invite.id])
      settle()
      assert Friendships.get_invite(invite.id).seen
    end

    test "an expired invite can't be accepted", %{a: a, b: b} do
      {:ok, invite} = Friendships.create_invite(a.id, b.id, nil, -1)
      Friends.respond(b.id, invite.id, 1)
      settle()
      assert expect(:b, :server_friendship_result) == encode(%F.Result{result: 8})
      assert Friendships.get_invite(invite.id) == nil
      assert Friendships.get_pair(a.id, b.id) == nil
    end

    test "only the invitee can answer", %{a: a, b: b, c: c} do
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      invite = Friendships.pending_invite(a.id, b.id)
      Friends.respond(c.id, invite.id, 1)
      settle()
      assert expect(:c, :server_friendship_result) == encode(%F.Result{result: 7})
      assert Friendships.get_invite(invite.id)
    end
  end

  describe "rivals and ignores" do
    test "ignore adds an entry at once and blocks the other way round", %{a: a, b: b} do
      Friends.add_by_name(a.id, b.name, "", 1, nil)
      settle()
      friendship = Friendships.get_pair(a.id, b.id)
      assert friendship.type == 1

      assert expect(:a, :server_friendship_add) ==
               encode(%F.Add{friend: %{id: friendship.id, identity: identity(b), note: nil, type: 1}})

      # no online notification for an ignore
      refute received?(:a, :server_friendship_last_online_update)
      assert Friends.ignores?(a.id, b.id)

      # an ignored player can't be invited
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 21})
    end

    test "a player who ignores you denies your invite", %{a: a, b: b} do
      Friends.add_by_name(b.id, a.name, "", 1, nil)
      settle()
      packets(:b)
      Friends.add_by_name(a.id, b.name, "", 0, nil)
      settle()
      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 2})
      assert Friendships.pending_invite(a.id, b.id) == nil
    end

    test "rival on a friend makes the entry both, removing the friend half leaves the rival", %{a: a, b: b} do
      {:ok, _} = Friendships.put(a.id, b.id, 0)
      logout(a, nil)
      login(a, :a2)
      packets(:a2)

      Friends.add_by_name(a.id, b.name, "", 3, nil)
      settle()
      friendship = Friendships.get_pair(a.id, b.id)
      assert friendship.type == 4
      assert expect(:a2, :server_friendship_type_update) == encode(%F.TypeUpdate{id: friendship.id, type: 4})

      Friends.remove_by_identity(a.id, identity(b), 0)
      settle()
      assert Friendships.get_pair(a.id, b.id).type == 3
      assert expect(:a2, :server_friendship_type_update) == encode(%F.TypeUpdate{id: friendship.id, type: 3})

      Friends.remove_by_name(a.id, b.name, "", 3)
      settle()
      assert Friendships.get_pair(a.id, b.id) == nil
      assert expect(:a2, :server_friendship_remove) == encode(%F.Remove{id: friendship.id})
      refute Friends.friend?(a.id, b.id)
    end

    test "list limits", %{a: a, b: b} do
      Application.put_env(:bezgelor_world, :social, max_ignored: 1)
      on_exit(fn -> Application.delete_env(:bezgelor_world, :social) end)

      Friends.add_by_name(a.id, b.name, "", 1, nil)
      Friends.add_by_name(a.id, create_character("Echo").name, "", 1, nil)
      settle()
      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 13})
    end

    test "removing someone who isn't listed", %{a: a, b: b} do
      Friends.remove_by_identity(a.id, identity(b), 0)
      settle()
      assert expect(:a, :server_friendship_result) == encode(%F.Result{result: 15})
    end
    # A rival added while the friend is online. The owner hears that it is online
    # but not where it is (issue 1328).
    test "a rival added while online: no location", %{a: a, b: b} do
      Friends.add_by_identity(a.id, identity(b), 3, nil)
      settle()

      opcodes = for {op, _} <- packets(:a), do: op
      assert :server_friendship_last_online_update in opcodes
      refute :server_friendship_location_update in opcodes
    end

  end

  # The client's Report Player window with its box "ignore this player" (#252): the client says "added to your ignore
  # list" by itself and sends no other message for it.
  describe "the Report Player window's ignore box" do
    defp report(from, id, name, ignore) do
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(if(id == 0, do: 0, else: 1), 14)
        |> PacketWriter.write_bits(id, 64)
        |> PacketWriter.write_bits(0, 3)
        |> PacketWriter.write_bits(0, 4)
        |> PacketWriter.write_wide_string(name)
        |> PacketWriter.write_bits(0, 64)
        |> PacketWriter.write_bits(0, 32)
        |> PacketWriter.write_bits(ignore, 1)
        |> PacketWriter.to_binary()

      session = %{character_id: from.id, account_id: from.account_id}
      assert {:ok, _} = BugReportHandler.incident(payload, %{session_data: session})
      settle()
    end

    test "ticked, the reported player is ignored, by identity", %{a: a, b: b} do
      report(a, b.id, b.name, 1)
      assert Friends.ignores?(a.id, b.id)
      assert %{type: 1, id: id} = Friendships.get_pair(a.id, b.id)

      assert expect(:a, :server_friendship_add) ==
               encode(%F.Add{friend: %{id: id, identity: identity(b), note: nil, type: 1}})

      refute Friends.ignores?(b.id, a.id)
    end

    test "ticked, a name typed into the window is enough", %{a: a, b: b} do
      report(a, 0, b.name, 1)
      assert Friends.ignores?(a.id, b.id)
    end

    test "not ticked, or with nobody named, nobody is ignored", %{a: a, b: b} do
      report(a, b.id, b.name, 0)
      report(a, 0, "", 1)
      assert Friendships.get_pair(a.id, b.id) == nil
      refute received?(:a, :server_friendship_result)
    end
  end

  describe "notes" do
    test "set, read back, refuse too long", %{a: a, b: b} do
      {:ok, friendship} = Friendships.put(a.id, b.id, 0)
      logout(a, nil)
      login(a, :a2)
      packets(:a2)

      Friends.set_note_by_identity(a.id, identity(b), "great tank")
      settle()
      assert expect(:a2, :server_friendship_set_note) == encode(%F.SetNote{id: friendship.id, note: "great tank"})
      assert Friendships.get(friendship.id).note == "great tank"

      Friends.set_note_by_name(a.id, b.name, "", String.duplicate("x", 300))
      settle()
      assert expect(:a2, :server_friendship_result) == encode(%F.Result{result: 10})

      Friends.set_note_by_identity(a.id, identity(create_character("Foxtrot")), "x")
      settle()
      assert expect(:a2, :server_friendship_result) == encode(%F.Result{result: 15})
    end
  end

  describe "presence" do
    setup %{a: a, b: b, conns: conns} do
      {:ok, fa} = Friendships.put(b.id, a.id, 0)
      logout(b, conns.b)
      login(b, :b2)
      packets(:b2)
      {:ok, friendship: fa}
    end

    test "logout tells friends how long ago, never exactly 0", %{a: a, conns: conns} do
      logout(a, conns.a)
      data = expect(:b2, :server_friendship_last_online_update)
      assert data != encode(%F.LastOnlineUpdate{identity: identity(a), days: 0.0})

      {:ok, 1, reader} = PacketReader.read_bits(PacketReader.new(data), 14)
      {:ok, id, reader} = PacketReader.read_uint64(reader)
      assert id == a.id
      {:ok, days, _} = PacketReader.read_float32(reader)
      assert days < 0.0
    end

    test "a zone change sends no location, a friend asks for it", %{a: a} do
      Presence.zone_changed(a.id, 555)
      settle()
      refute received?(:b2, :server_friendship_location_update)
    end

    test "a level up sends the friend the level", %{a: a} do
      Presence.level_changed(a.id, 9)
      settle()
      assert expect(:b2, :server_friendship_level_update) == encode(%F.LevelUpdate{identity: identity(a), level: 9})
    end

    test "locations on request", %{a: a, b: b, friendship: _} do
      {:ok, mine} = Friendships.put(b.id, a.id, 0) |> then(fn _ -> {:ok, Friendships.get_pair(b.id, a.id)} end)
      Friends.locations(b.id, [identity(a)], [])
      settle()
      assert expect(:b2, :server_friendship_location_update) ==
               encode(%F.LocationUpdate{locations: [{mine.id, 100}]})
    end

    test "a teleport (the same connection again) is a move, not a login", %{a: a, conns: conns} do
      teleport_to_zone_777(a, conns)

      opcodes = for {op, _} <- packets(:b2), do: op
      refute :server_friendship_last_online_update in opcodes
      refute :server_friendship_location_update in opcodes
    end

    test "a dropped connection is a logout", %{a: a, conns: conns} do
      Process.exit(conns.a, :kill)
      Process.sleep(100)
      settle()
      refute Presence.online?(a.id)
      assert expect(:b2, :server_friendship_last_online_update)
    end
  end
end
