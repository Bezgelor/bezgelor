defmodule BezgelorDb.SocialTest do
  @moduledoc "Friends, account friends, chat channels, the chat log and mutes."
  use ExUnit.Case

  alias BezgelorDb.{
    Accounts,
    AccountFriends,
    Characters,
    ChatChannels,
    ChatModeration,
    Friendships,
    Repo
  }

  @moduletag :database

  setup do
    case Repo.start_link([]) do
      {:ok, _pid} -> :ok
      {:error, {:already_started, _pid}} -> :ok
    end

    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, a: character("Alpha"), b: character("Beta"), c: character("Gamma")}
  end

  defp character(prefix, attrs \\ %{}) do
    n = System.unique_integer([:positive])

    account_id =
      attrs[:account_id] ||
        elem(Accounts.create_account("social#{n}@test.com", "password123"), 1).id

    realm =
      List.first(BezgelorDb.Realms.list_realms()) ||
        elem(
          BezgelorDb.Realms.create_realm(%{
            name: "Test",
            address: "127.0.0.1",
            port: 24000,
            type: :pve
          }),
          1
        )

    suffix = n |> Integer.to_string() |> String.to_charlist() |> Enum.map(&(&1 + 49)) |> to_string()

    {:ok, character} =
      Characters.create_character(account_id, %{
        name: prefix <> suffix,
        sex: 0,
        race: 1,
        class: 1,
        level: attrs[:level] || 1,
        realm_id: realm.id,
        faction_id: 166,
        world_id: 1,
        world_zone_id: 1
      })

    character
  end

  describe "friends, rivals and ignores" do
    test "put, count by kind, change type, note, delete", %{a: a, b: b, c: c} do
      assert {:ok, f} = Friendships.put(a.id, b.id, 0, "hi")
      assert {:ok, _} = Friendships.put(a.id, c.id, 1)
      assert Friendships.count(a.id, :friend) == 1
      assert Friendships.count(a.id, :ignore) == 1
      assert Friendships.count(a.id, :rival) == 0

      assert {:ok, f} = Friendships.set_type(f, 4)
      assert Friendships.count(a.id, :friend) == 1
      assert Friendships.count(a.id, :rival) == 1

      assert {:ok, f} = Friendships.set_note(f, "tank")
      assert Friendships.get(f.id).note == "tank"
      assert Friendships.get_pair(a.id, b.id).id == f.id
      assert Friendships.get_pair(b.id, a.id) == nil

      assert {:ok, _} = Friendships.delete(f)
      assert Friendships.count(a.id, :friend) == 0
    end

    test "putting an existing pair changes its type instead of failing", %{a: a, b: b} do
      assert {:ok, f1} = Friendships.put(a.id, b.id, 0)
      assert {:ok, f2} = Friendships.put(a.id, b.id, 1)
      assert f1.id == f2.id
      assert f2.type == 1
    end

    test "watchers are the characters listing someone as friend or rival, not ignore",
         %{a: a, b: b, c: c} do
      {:ok, fa} = Friendships.put(a.id, c.id, 0)
      {:ok, _} = Friendships.put(b.id, c.id, 1)
      assert Friendships.watchers(c.id) == [{a.id, fa.id}]
      assert Friendships.ignored_by(c.id) == [b.id]
    end

    test "the portal graph shows both directions and the invites", %{a: a, b: b} do
      {:ok, _} = Friendships.put(a.id, b.id, 0)
      {:ok, _} = Friendships.create_invite(b.id, a.id, "back?", 60)
      graph = Friendships.graph(a.id)
      assert [{%{type: 0}, %{id: id}}] = graph.listed
      assert id == b.id
      assert graph.listed_by == []
      assert [{%{note: "back?"}, _}] = graph.invites_received
      assert Friendships.graph(b.id).listed_by |> length() == 1
      assert [{_, _}] = Friendships.graph(b.id).invites_sent
    end
  end

  describe "friend invites" do
    test "create, list, mark seen, delete, expire", %{a: a, b: b} do
      assert {:ok, invite} = Friendships.create_invite(a.id, b.id, "friend?", 60)
      assert Friendships.invite_count(b.id) == 1
      assert Friendships.pending_invite(a.id, b.id).id == invite.id
      assert [{%{id: id, seen: false}, %{id: inviter}}] = Friendships.invites_for(b.id)
      assert id == invite.id and inviter == a.id

      assert Friendships.mark_seen([invite.id], b.id) == 1
      assert [{%{seen: true}, _}] = Friendships.invites_for(b.id)
      # Only the invitee can mark it
      assert Friendships.mark_seen([invite.id], a.id) == 0

      # a duplicate is refused
      assert {:error, _} = Friendships.create_invite(a.id, b.id, nil, 60)

      assert {:ok, _} = Friendships.delete_invite(invite)
      assert Friendships.invite_count(b.id) == 0
    end

    test "expired invites aren't listed and are deleted by housekeeping", %{a: a, b: b} do
      {:ok, _} = Friendships.create_invite(a.id, b.id, nil, -5)
      assert Friendships.invite_count(b.id) == 0
      assert Friendships.invites_for(b.id) == []
      assert Friendships.delete_expired_invites() == 1
    end
  end

  describe "account friends" do
    test "settings default, update, nickname is unique", %{a: a, b: b} do
      assert %{presence: 0, nickname: nil} = AccountFriends.social(a.account_id)
      assert {:ok, s} = AccountFriends.update_social(a.account_id, %{nickname: "Nick", presence: 2})
      assert s.presence == 2
      assert AccountFriends.social(a.account_id).nickname == "Nick"
      assert {:ok, _} = AccountFriends.update_social(a.account_id, %{away_message: "brb"})
      assert AccountFriends.social(a.account_id).nickname == "Nick"
      assert {:error, cs} = AccountFriends.update_social(b.account_id, %{nickname: "nick"})
      assert cs.errors[:nickname]
    end

    test "email lookup is case-insensitive", %{a: a} do
      account = Accounts.get_by_id(a.account_id)
      assert AccountFriends.account_by_email(String.upcase(account.email)).id == account.id
      assert AccountFriends.account_by_email("nobody@nowhere.test") == nil
    end

    # Report 2875: an account friend stood in the list as "Account" and a number.
    test "without a nickname the friend has the name of its highest-level character", %{a: a} do
      id = a.account_id
      assert AccountFriends.display_name(id) == a.name

      main = character("Main", %{account_id: id, level: 20})
      _twin = character("Twin", %{account_id: id, level: 20})
      assert AccountFriends.display_name(id) == main.name

      {:ok, _} = AccountFriends.update_social(id, %{presence: 3})
      assert AccountFriends.display_name(id) == main.name

      {:ok, _} = AccountFriends.update_social(id, %{nickname: "Nick"})
      assert AccountFriends.display_name(id) == "Nick"
    end

    test "on an invitation it has its nickname, else its number, and no character's name", %{a: a} do
      id = a.account_id
      assert AccountFriends.invitation_name(id) == "Account #{id}"

      {:ok, _} = AccountFriends.update_social(id, %{presence: 3})
      assert AccountFriends.invitation_name(id) == "Account #{id}"

      {:ok, _} = AccountFriends.update_social(id, %{nickname: "Nick"})
      assert AccountFriends.invitation_name(id) == "Nick"
    end

    test "deleted characters don't count, and the e-mail address is never the name", %{a: a} do
      id = a.account_id
      {:ok, _} = Characters.delete_character(id, a.id)
      assert AccountFriends.display_name(id) == "Account #{id}"
    end

    test "each friend is found by the name it is shown with", %{a: a, b: b, c: c} do
      {:ok, _} = AccountFriends.create(a.account_id, b.account_id)
      {:ok, _} = AccountFriends.create(c.account_id, a.account_id)
      {:ok, _} = AccountFriends.update_social(c.account_id, %{nickname: "Nick"})

      assert AccountFriends.friend_by_display_name(a.account_id, String.upcase(b.name)) ==
               b.account_id

      assert AccountFriends.friend_by_display_name(a.account_id, "nick") == c.account_id
      assert AccountFriends.friend_by_display_name(a.account_id, c.name) == nil
      assert AccountFriends.friend_by_display_name(b.account_id, c.name) == nil
    end

    test "of two friends shown with one name, the one with a character of that name is found",
         %{a: a, b: b, c: c} do
      {:ok, _} = AccountFriends.create(a.account_id, c.account_id)
      {:ok, _} = AccountFriends.create(a.account_id, b.account_id)
      {:ok, _} = AccountFriends.update_social(c.account_id, %{nickname: b.name})

      assert AccountFriends.display_name(c.account_id) ==
               AccountFriends.display_name(b.account_id)

      assert AccountFriends.friend_by_display_name(a.account_id, b.name) == b.account_id
    end

    test "a friend is found by the name of any character, a deleted one too", %{a: a, b: b, c: c} do
      {:ok, _} = AccountFriends.create(a.account_id, b.account_id)
      twin = character("Twin", %{account_id: b.account_id, level: 1})

      assert AccountFriends.friend_by_character_name(a.account_id, String.upcase(twin.name)) ==
               b.account_id

      {:ok, _} = Characters.delete_character(b.account_id, twin.id)
      assert AccountFriends.friend_by_character_name(a.account_id, twin.name) == b.account_id
      assert AccountFriends.friend_by_character_name(a.account_id, c.name) == nil
    end

    test "a name of another account's character", %{a: a, b: b} do
      assert Characters.name_of_another?(String.upcase(b.name), a.account_id)
      refute Characters.name_of_another?(a.name, a.account_id)
      refute Characters.name_of_another?("Nobody", a.account_id)
    end

    test "invite, friendship, private notes, removal", %{a: a, b: b} do
      assert {:ok, invite} = AccountFriends.create_invite(a.account_id, b.account_id, "hi", 60)
      assert AccountFriends.invite_count(b.account_id) == 1
      assert AccountFriends.pending_invite(b.account_id, a.account_id).id == invite.id
      assert [{%{id: _}, %{id: inviter}}] = AccountFriends.invites_for(b.account_id)
      assert inviter == a.account_id
      assert AccountFriends.mark_seen(invite.id, b.account_id) == 1
      {:ok, _} = AccountFriends.delete_invite(invite)

      assert {:ok, friendship} = AccountFriends.create(a.account_id, b.account_id)
      assert AccountFriends.friendship_id(b.account_id, a.account_id) == friendship.id
      assert AccountFriends.count(a.account_id) == 1

      assert [%{friend_account_id: fb}] = AccountFriends.list(a.account_id)
      assert fb == b.account_id
      assert [%{friend_account_id: fa}] = AccountFriends.list(b.account_id)
      assert fa == a.account_id

      assert :ok = AccountFriends.set_note(friendship.id, a.account_id, "mine")
      assert :ok = AccountFriends.set_note(friendship.id, b.account_id, "theirs")
      assert AccountFriends.get(friendship.id, a.account_id).note == "mine"
      assert AccountFriends.get(friendship.id, b.account_id).note == "theirs"
      assert :error = AccountFriends.set_note(friendship.id, 0, "x")

      assert {:ok, ^fa} = AccountFriends.delete(friendship.id, b.account_id)
      assert AccountFriends.count(a.account_id) == 0
    end
  end

  describe "chat channels" do
    test "create, members, flags, lookup, delete cascades", %{a: a, b: b} do
      assert {:ok, channel} = ChatChannels.create(%{type: 18, name: "Tanks", owner_character_id: a.id})
      assert {:error, _} = ChatChannels.create(%{type: 18, name: "tanks"})
      assert ChatChannels.get_by_name(18, "TANKS").id == channel.id

      {:ok, _} = ChatChannels.add_member(channel.id, a.id, 1, 3)
      {:ok, _} = ChatChannels.add_member(channel.id, b.id)
      :ok = ChatChannels.set_flags(channel.id, b.id, 2)

      assert [loaded] = Enum.filter(ChatChannels.list_all(), &(&1.id == channel.id))
      assert loaded.owner_character_id == a.id
      assert Enum.sort(Enum.map(loaded.members, &{&1.character_id, &1.flags})) ==
               Enum.sort([{a.id, 1}, {b.id, 2}])

      assert [{%{name: "Tanks"}, %{flags: 1, position: 3}}] = ChatChannels.for_character(a.id)

      :ok = ChatChannels.remove_member(channel.id, b.id)
      assert ChatChannels.for_character(b.id) == []

      {:ok, _} = ChatChannels.change_channel(channel, %{password: "pw"})
      assert ChatChannels.get_by_name(18, "Tanks").password == "pw"

      :ok = ChatChannels.delete(channel.id)
      assert ChatChannels.for_character(a.id) == []
    end
  end

  describe "chat log" do
    defp line(attrs) do
      Map.merge(
        %{
          channel_type: 6,
          sender_character_id: 1,
          sender_account_id: 1,
          sender_name: "Alpha",
          recipient_character_id: 2,
          recipient_name: "Beta",
          text: "hello there",
          gm: false
        },
        attrs
      )
    end

    test "search filters, paging, counts" do
      assert 4 =
               ChatModeration.insert_logs([
                 line(%{text: "hello there"}),
                 line(%{text: "100% sure_thing"}),
                 line(%{channel_type: 4, recipient_character_id: nil, recipient_name: nil, text: "to all"}),
                 line(%{sender_name: "Gamma", sender_character_id: 3, text: "bye"})
               ])

      assert ChatModeration.count() == 4
      assert length(ChatModeration.search(text: "HELLO")) == 1
      # LIKE wildcards in the search are literal
      assert length(ChatModeration.search(text: "100%")) == 1
      assert length(ChatModeration.search(text: "%")) == 1
      assert length(ChatModeration.search(text: "_")) == 1
      assert length(ChatModeration.search(sender: "gam")) == 1
      assert length(ChatModeration.search(recipient: "bet")) == 3
      assert length(ChatModeration.search(channel_type: 4)) == 1
      assert length(ChatModeration.search(character_id: 2)) == 3
      assert length(ChatModeration.search(limit: 2)) == 2
      assert length(ChatModeration.search(limit: 2, offset: 3)) == 1
      assert ChatModeration.count(channel_type: 6) == 3

      future = DateTime.utc_now() |> DateTime.add(3600)
      assert ChatModeration.search(since: future) == []
    end

    test "prune deletes what is older than the retention, delete_logs_for erases a character" do
      old = DateTime.utc_now() |> DateTime.add(-10 * 86_400)
      ChatModeration.insert_logs([line(%{inserted_at: old}), line(%{text: "recent"})])
      assert ChatModeration.prune_logs(7) == 1
      assert [%{text: "recent"}] = ChatModeration.search()
      assert ChatModeration.delete_logs_for(2) == 1
      assert ChatModeration.count() == 0
    end
  end

  describe "mutes" do
    test "mute for minutes, active list, lift", %{a: a, b: b} do
      assert {:ok, mute} =
               ChatModeration.mute(%{character_id: a.id, account_id: a.account_id, reason: "spam", minutes: 30})

      assert mute.expires_at
      assert BezgelorDb.Schema.ChatMute.active?(mute, DateTime.utc_now())
      assert {:ok, forever} = ChatModeration.mute(%{character_id: b.id})
      assert forever.expires_at == nil

      ids = ChatModeration.active_mutes() |> Enum.map(& &1.id)
      assert mute.id in ids and forever.id in ids

      assert {:ok, lifted} = ChatModeration.lift(mute.id, a.account_id)
      refute BezgelorDb.Schema.ChatMute.active?(lifted, DateTime.utc_now())
      refute mute.id in Enum.map(ChatModeration.active_mutes(), & &1.id)
      assert [%{id: id}] = ChatModeration.mutes_for(a.id)
      assert id == mute.id
      assert {:error, :not_found} = ChatModeration.lift(-1, nil)
    end

    test "expired mutes are not active", %{a: a} do
      {:ok, mute} = ChatModeration.mute(%{character_id: a.id, minutes: 1})
      past = DateTime.utc_now() |> DateTime.add(-60, :second)
      refute BezgelorDb.Schema.ChatMute.active?(%{mute | expires_at: past}, DateTime.utc_now())
    end
  end
end
