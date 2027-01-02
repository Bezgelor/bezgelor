defmodule BezgelorWorld.Social.AccountWhisperTest do
  @moduledoc """
  An account whisper is addressed by the friend's account display name, as the client sends it
  (`ContextMenuPlayer.lua` hands `Event_EngageAccountWhisper` the name from the account friend
  list, which is the display name `ServerFriendshipAccountList` carried). The server finds the
  account friend by that name and delivers to one of its online characters.
  """
  use BezgelorDb.DataCase, async: false
  @moduletag no_client_data: :database

  import BezgelorWorld.SocialCase, except: [create_character: 1, create_character: 2, start_db: 0]

  alias BezgelorDb.AccountFriends
  alias BezgelorProtocol.Packets.World.Chat.{ServerChat, ServerChatAccept}
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: P
  alias BezgelorWorld.Social.{Chat, Friends, Presence, Whisper}

  setup do
    on_exit(fn ->
      for %{character_id: id} <- Presence.all(), do: Presence.offline(id)

      Presence.sync()
      Friends.sync()
      Chat.sync()
    end)

    a = BezgelorWorld.SocialCase.create_character("Alfa")
    b = BezgelorWorld.SocialCase.create_character("Bravo")
    c = BezgelorWorld.SocialCase.create_character("Charlie")
    login(a, :a)
    login(b, :b)
    login(c, :c)

    # As on a real account, the display name is not the character's name.
    {:ok, _} = AccountFriends.update_social(b.account_id, %{nickname: "Bravo Friend"})
    {:ok, _} = AccountFriends.update_social(c.account_id, %{nickname: "Charlie Friend"})
    {:ok, _} = AccountFriends.create(a.account_id, b.account_id)

    for tag <- [:a, :b, :c], do: packets(tag)
    {:ok, a: a, b: b, c: c}
  end

  defp record(c), do: Presence.get(c.id)

  defp whisper(sender, to_name, text, opts \\ []) do
    Whisper.send_whisper(record(sender), %{
      to_name: to_name,
      to_realm: "",
      message: text,
      formats: [],
      chat_message_id: opts[:id] || 7,
      account_whisper: opts[:account] || false
    })
  end

  test "an account whisper by display name reaches the friend's online character", %{a: a, b: b} do
    assert [%ServerChatAccept{chat_message_id: 12, sender_name: name}] =
             whisper(a, "Bravo Friend", "hello friend", account: true, id: 12)

    assert name == b.name

    assert expect(:b, :server_chat) ==
             encode(%ServerChat{
               channel_type: 34,
               from_realm_id: 1,
               from_id: a.id,
               from_name: a.name,
               text: "hello friend"
             })

    assert packets(:a) == []
  end

  test "the display name is matched without regard to case", %{a: a, b: b} do
    assert [%ServerChatAccept{sender_name: name}] =
             whisper(a, "bravo FRIEND", "hi", account: true)

    assert name == b.name

    assert expect(:b, :server_chat) ==
             encode(%ServerChat{
               channel_type: 34,
               from_realm_id: 1,
               from_id: a.id,
               from_name: a.name,
               text: "hi"
             })
  end

  # Without a nickname the list shows the name of the account's highest-level character, which
  # need not be the one that is online.
  test "a friend without a nickname is found by the name the list shows", %{a: a, b: b} do
    {:ok, _} = AccountFriends.update_social(b.account_id, %{nickname: nil})

    {:ok, main} =
      BezgelorDb.Characters.create_character(b.account_id, %{
        name: "Main" <> b.name,
        sex: b.sex,
        race: b.race,
        class: b.class,
        level: b.level + 10,
        realm_id: b.realm_id,
        faction_id: b.faction_id,
        world_id: b.world_id,
        world_zone_id: b.world_zone_id
      })

    assert AccountFriends.display_name(b.account_id) == main.name

    assert [%ServerChatAccept{sender_name: name}] = whisper(a, main.name, "hi", account: true)
    assert name == b.name
    assert expect(:b, :server_chat)

    # The list keeps the name it got at login: it still finds the friend after a nickname, and after
    # the character is gone.
    {:ok, _} = AccountFriends.update_social(b.account_id, %{nickname: "Bravo Friend"})
    assert [%ServerChatAccept{}] = whisper(a, main.name, "hi", account: true)
    assert expect(:b, :server_chat)

    {:ok, _} = BezgelorDb.Characters.delete_character(b.account_id, main.id)
    assert [%ServerChatAccept{}] = whisper(a, main.name, "hi", account: true)
    assert expect(:b, :server_chat)
  end

  test "the name of a character of an account that is no friend finds nobody", %{a: a, c: c} do
    assert [%P.WhisperFail{}] = whisper(a, c.name, "hello?", account: true)
    assert packets(:c) == []
  end

  test "an account whisper by character name still works", %{a: a, b: b} do
    assert [%ServerChatAccept{sender_name: name}] = whisper(a, b.name, "by name", account: true)
    assert name == b.name

    assert expect(:b, :server_chat) ==
             encode(%ServerChat{
               channel_type: 34,
               from_realm_id: 1,
               from_id: a.id,
               from_name: a.name,
               text: "by name"
             })
  end

  test "a character whisper by character name still works", %{a: a, b: b} do
    assert [%ServerChatAccept{sender_name: name}] = whisper(a, b.name, "plain")
    assert name == b.name

    assert expect(:b, :server_chat) ==
             encode(%ServerChat{
               channel_type: 6,
               from_realm_id: 1,
               from_id: a.id,
               from_name: a.name,
               text: "plain"
             })
  end

  test "an account whisper to an account that is not a friend fails", %{a: a, c: c} do
    assert [%P.WhisperFail{recipient: "Charlie Friend", account_whisper: true}] =
             whisper(a, "Charlie Friend", "hello?", account: true)

    assert packets(:c) == []
    assert c.account_id != a.account_id
  end

  test "an account whisper to an offline account friend fails", %{a: a, b: b} do
    logout(b, Presence.connection(b.id))

    assert [%P.WhisperFail{recipient: "Bravo Friend", account_whisper: true}] =
             whisper(a, "Bravo Friend", "hello?", account: true)

    assert packets(:b) == []
  end
end
