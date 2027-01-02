defmodule BezgelorProtocol.ClientOracle.SocialPacketsTest do
  @moduledoc """
  Every server message of the social systems (chat channels, whispers,
  friendship, player info, /who) against the client's own parser: accepted
  whole, rejected when cut short.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle
  alias BezgelorProtocol.Packets.World.Chat.{Formats, ServerChat, ServerChatAccept}
  alias BezgelorProtocol.Packets.World.Chat.ServerPackets, as: Chat
  alias BezgelorProtocol.Packets.World.Friendship, as: F
  alias BezgelorProtocol.Packets.World.{ServerPlayerInfoBasicResponse, ServerPlayerInfoFullResponse}
  alias BezgelorProtocol.Packets.World.Who

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    opcode = module.opcode()
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  describe "chat channels" do
    test "ServerChatJoinResult",
      do: check(Chat.JoinResult, %Chat.JoinResult{channel_id: 18, name: "Guild Chat", result: 2})

    test "ServerChatJoin",
      do:
        check(Chat.Join, %Chat.Join{
          channel_id: 18,
          chat_id: 77,
          name: "Tanks",
          member_count: 3,
          flags: 1,
          order: 2
        })

    test "ServerChatLeave",
      do: check(Chat.Leave, %Chat.Leave{channel_id: 18, chat_id: 77, reason: 1})

    test "ServerChatList" do
      check(Chat.MemberList, %Chat.MemberList{
        channel_id: 18,
        chat_id: 77,
        members: [{"Tester", 1}, {"Robot", 6}]
      })

      check(Chat.MemberList, %Chat.MemberList{channel_id: 18, chat_id: 77, members: []})
    end

    test "ServerChatAction",
      do:
        check(Chat.Action, %Chat.Action{
          channel_id: 18,
          chat_id: 77,
          actor: "Tester",
          acted_on: "Robot",
          action: 4
        })

    test "ServerChatFlag", do: check(Chat.Flag, %Chat.Flag{channel_id: 18, chat_id: 77, flags: 3})

    test "ServerChatResult",
      do:
        check(Chat.Result, %Chat.Result{
          channel_id: 4,
          chat_id: 0,
          result: 21,
          chat_message_id: 9
        })

    test "ServerChatWhisperFail" do
      check(Chat.WhisperFail, %Chat.WhisperFail{recipient: "Robot", chat_message_id: 12})

      check(Chat.WhisperFail, %Chat.WhisperFail{
        recipient: "Robot",
        account_whisper: true,
        chat_message_id: 12
      })
    end

    test "ServerChatZoneChange", do: check(Chat.ZoneChange, %Chat.ZoneChange{world_zone_id: 647})
  end

  describe "chat lines" do
    test "ServerChat with formats" do
      check(ServerChat, %ServerChat{
        channel_type: 6,
        from_realm_id: 1,
        from_id: 42,
        from_name: "Tester",
        text: "look [I] and [Q]",
        formats: [
          %{type: 4, start: 5, stop: 8, model: {:item_id, 1234}},
          %{type: 5, start: 13, stop: 16, model: {:quest_id, 77}},
          %{type: 6, start: 0, stop: 1, model: {:archive_article, 5}},
          %{type: 10, start: 0, stop: 1, model: {:nav_point, 12, 1.5, -2.5}},
          %{type: 1, start: 0, stop: 1, model: {:u32, 3}},
          %{type: 0, start: 0, stop: 1, model: {:bit, 1}},
          %{
            type: 8,
            start: 0,
            stop: 1,
            model:
              Formats.item_full(
                guid: 9,
                item2_id: 5,
                charge_amounts: [1.0, 2.0],
                rune_slot_item2_ids: [7]
              )
          }
        ]
      })
    end

    test "ServerChat with as many whole items as a line can link" do
      item =
        Formats.item_full(
          guid: 9,
          item2_id: 84_036,
          circuit_data: 0x0133_0000_0000_1E23,
          rune_data: 0x3888,
          effective_item_level: 22,
          world_requirement_item2_id: 13_940,
          charge_amounts: [1.0625, 0.875, 1.0, 1.0, 1.0],
          rune_slot_item2_ids: [22_000, 0, 22_001, 0, 0, 0, 0, 0]
        )

      check(ServerChat, %ServerChat{
        channel_type: 7,
        from_name: "Tester",
        text: String.duplicate("[I]", 31),
        formats: for(n <- 0..30, do: %{type: 8, start: 3 * n, stop: 3 * n + 3, model: item})
      })
    end

    test "ServerChat whisper from a GM, an auto-response, an account whisper" do
      check(ServerChat, %ServerChat{
        channel_type: 6,
        gm: true,
        self: true,
        from_name: "GM Alpha",
        text: "hi"
      })

      check(ServerChat, %ServerChat{
        channel_type: 6,
        auto_response: true,
        presence_state: 1,
        from_name: "Robot",
        text: "afk"
      })

      check(ServerChat, %ServerChat{
        channel_type: 34,
        from_name: "Robot",
        from_realm: "Bezgelor",
        text: "x"
      })
    end

    test "ServerChat on a server-side channel",
      do:
        check(ServerChat, %ServerChat{
          channel_type: 18,
          chat_id: 77,
          from_name: "Robot",
          text: "x"
        })

    test "ServerChatAccept" do
      check(ServerChatAccept, %ServerChatAccept{
        chat_message_id: 3,
        sender_name: "Robot",
        unit_id: 9
      })

      check(ServerChatAccept, %ServerChatAccept{
        chat_message_id: 3,
        sender_name: "Robot",
        item_formats: [Formats.item_full(guid: 9, item2_id: 5)]
      })
    end
  end

  describe "friendship" do
    @friend %{id: 5, identity: {1, 42}, note: "from the guild", type: 0}

    test "ServerFriendshipList" do
      check(F.List, %F.List{
        friends: [@friend, %{@friend | id: 6, identity: {1, 43}, type: 1, note: nil}]
      })

      check(F.List, %F.List{friends: []})
    end

    test "ServerFriendshipAdd", do: check(F.Add, %F.Add{friend: @friend})
    test "ServerFriendshipRemove", do: check(F.Remove, %F.Remove{id: 5})
    test "ServerFriendshipSetNote", do: check(F.SetNote, %F.SetNote{id: 5, note: "tank"})
    test "ServerFriendshipTypeUpdate", do: check(F.TypeUpdate, %F.TypeUpdate{id: 5, type: 4})
    test "ServerFriendshipResult", do: check(F.Result, %F.Result{message: "", result: 28})

    test "ServerFriendshipInviteList" do
      invite = %{
        id: 9,
        identity: {1, 42},
        seen: 1,
        expiry_days: 6.5,
        note: "hello",
        name: "Robot",
        class: 1,
        path: 2,
        level: 12
      }

      check(F.InviteList, %F.InviteList{invites: [invite, %{invite | id: 10, note: nil}]})
      check(F.InviteList, %F.InviteList{invites: []})
    end

    test "ServerFriendshipInviteRemove", do: check(F.InviteRemove, %F.InviteRemove{id: 9})

    test "ServerFriendshipLevelUpdate",
      do: check(F.LevelUpdate, %F.LevelUpdate{identity: {1, 42}, level: 7})

    test "ServerFriendshipLastOnlineUpdate" do
      check(F.LastOnlineUpdate, %F.LastOnlineUpdate{identity: {1, 42}, days: 0.0})
      check(F.LastOnlineUpdate, %F.LastOnlineUpdate{identity: {1, 42}, days: 2.5})
    end

    test "ServerFriendshipLocationUpdate" do
      check(F.LocationUpdate, %F.LocationUpdate{locations: [{5, 647}, {6, 1000}]})
      check(F.LocationUpdate, %F.LocationUpdate{locations: []})
    end

    test "ServerFriendshipIgnoreStrangersState",
      do: check(F.IgnoreStrangersState, %F.IgnoreStrangersState{flags: 1})
  end

  describe "account friends" do
    @character %{
      name: "Robot",
      identity: {1, 42},
      class: 1,
      race: 1,
      path: 2,
      level: 12,
      world_zone_id: 647,
      faction: 167
    }
    @account_friend %{
      account_id: 7,
      id: 3,
      public_note: "pub",
      days_since_login: 0.0,
      private_note: "priv",
      display_name: "Nick",
      presence: 1,
      characters: [@character]
    }

    test "ServerFriendshipAccountList" do
      check(F.AccountList, %F.AccountList{
        friends: [@account_friend, %{@account_friend | characters: []}]
      })

      check(F.AccountList, %F.AccountList{friends: []})
    end

    test "ServerFriendshipAccountUpdate",
      do:
        check(F.AccountUpdate, %F.AccountUpdate{
          account_id: 7,
          presence: 2,
          characters: [@character]
        })

    test "ServerFriendshipAccountRemovedCharacter",
      do:
        check(F.AccountRemovedCharacter, %F.AccountRemovedCharacter{
          account_id: 7,
          identity: {1, 42}
        })

    test "ServerFriendshipAccountDisplayNameUpdate",
      do:
        check(F.AccountDisplayNameUpdate, %F.AccountDisplayNameUpdate{
          account_id: 7,
          display_name: "Nick"
        })

    test "ServerFriendshipAccountInviteList" do
      invite = %{id: 4, display_name: "Nick", note: "hi", expiry_days: 7.0, seen: 0}
      check(F.AccountInviteList, %F.AccountInviteList{account_id: 7, invites: [invite]})
      check(F.AccountInviteList, %F.AccountInviteList{account_id: 7, invites: []})
    end

    test "ServerFriendshipAccountInviteRemove",
      do: check(F.AccountInviteRemove, %F.AccountInviteRemove{account_id: 7, id: 4})

    test "ServerFriendshipAccountPersonalStatus",
      do:
        check(F.AccountPersonalStatus, %F.AccountPersonalStatus{
          public_note: "n",
          nickname: "Nick",
          presence: 2,
          block_stranger_requests: true
        })

    test "ServerFriendshipAccountPresenceUpdate",
      do: check(F.AccountPresenceUpdate, %F.AccountPresenceUpdate{account_id: 7, presence: 3})

    test "ServerFriendshipAccountPublicNote",
      do: check(F.AccountPublicNote, %F.AccountPublicNote{account_id: 7, note: "n"})

    test "ServerFriendshipAccountPrivateNote",
      do: check(F.AccountPrivateNote, %F.AccountPrivateNote{id: 3, note: "n"})

    test "ServerFriendshipAccountRemoved", do: check(F.AccountRemoved, %F.AccountRemoved{id: 3})

    test "ServerFriendshipAccountLastOnlineUpdate",
      do: check(F.AccountLastOnlineUpdate, %F.AccountLastOnlineUpdate{account_id: 7, days: 1.5})

    test "ServerFriendshipAccountCharacterLevelUpdate",
      do:
        check(F.AccountCharacterLevelUpdate, %F.AccountCharacterLevelUpdate{
          account_id: 7,
          identity: {1, 42},
          level: 9
        })

    test "ServerFriendshipAccountCharacterZoneChanged" do
      check(F.AccountCharacterZoneChanged, %F.AccountCharacterZoneChanged{
        zones: [{3, {1, 42}, 647}]
      })

      check(F.AccountCharacterZoneChanged, %F.AccountCharacterZoneChanged{zones: []})
    end
  end

  describe "player info and /who" do
    test "ServerPlayerInfoBasicResponse" do
      check(ServerPlayerInfoBasicResponse, %ServerPlayerInfoBasicResponse{realm_id: 1, id: 42, name: "Robot", faction: 167})

      check(ServerPlayerInfoBasicResponse, %ServerPlayerInfoBasicResponse{
        result_code: 1,
        realm_id: 1,
        id: 42,
        name: "",
        faction: 0
      })
    end

    test "ServerPlayerInfoFullResponse" do
      check(ServerPlayerInfoFullResponse, %ServerPlayerInfoFullResponse{
        realm_id: 1,
        id: 42,
        name: "Robot",
        faction: 167,
        path: 2,
        class: 1,
        level: 12
      })

      check(ServerPlayerInfoFullResponse, %ServerPlayerInfoFullResponse{
        realm_id: 1,
        id: 42,
        name: "Robot",
        faction: 167,
        path: 2,
        class: 1,
        level: 12,
        last_online_days: 3.25
      })
    end

    test "ServerWhoResponse" do
      player = %{
        name: "Robot",
        realm: "Bezgelor",
        level: 12,
        race: 1,
        class: 1,
        sex: 0,
        faction: 167,
        path: 2,
        zone: 647
      }

      check(Who.Response, %Who.Response{players: [player, %{player | name: "Other"}], result: 0})
      check(Who.Response, %Who.Response{players: [], result: 2})
    end
  end
end
