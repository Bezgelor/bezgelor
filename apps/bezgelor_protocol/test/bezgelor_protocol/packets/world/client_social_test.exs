defmodule BezgelorProtocol.Packets.World.ClientSocialTest do
  @moduledoc """
  Reader tests for the client's social messages. Each payload is built bit by
  bit from the layout the client's own pack function writes
  (`docs/community/protocol/families/{chat,friendship,social-info}.md`).
  """
  use ExUnit.Case, async: true
  @moduletag :no_client_data

  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.{ClientChat, ClientMessages, Formats}
  alias BezgelorProtocol.Packets.World.{ClientFriendship, ClientPlayerInfoRequest, Who}

  defp bits(fun), do: PacketWriter.new() |> fun.() |> PacketWriter.to_binary()
  defp identity(w, {realm, id}), do: w |> PacketWriter.write_bits(realm, 14) |> PacketWriter.write_uint64(id)
  defp wstr(w, s), do: PacketWriter.write_wide_string(w, s)

  describe "Chat.Formats" do
    test "every format type round-trips" do
      formats = [
        %{type: 0, start: 0, stop: 1, model: {:bit, 1}},
        %{type: 1, start: 2, stop: 3, model: {:u32, 99}},
        %{type: 4, start: 1, stop: 4, model: {:item_id, 1234}},
        %{type: 5, start: 1, stop: 4, model: {:quest_id, 4321}},
        %{type: 6, start: 0, stop: 2, model: {:archive_article, 55}},
        %{type: 9, start: 0, stop: 3, model: {:item_guid, 0xDEADBEEF12}},
        %{type: 10, start: 0, stop: 3, model: {:nav_point, 10, 1.5, -3.25}},
        %{
          type: 8,
          start: 0,
          stop: 3,
          model: Formats.item_full(guid: 5, item2_id: 77, maker_character_id: 3, charge_amounts: [0.5], rune_slot_item2_ids: [1, 2])
        }
      ]

      payload = bits(&Formats.write_list(&1, formats))
      assert {:ok, ^formats, _} = Formats.read_list(PacketReader.new(payload), length(formats))
    end

    test "unknown format types are refused" do
      payload = bits(&(&1 |> PacketWriter.write_bits(12, 4) |> PacketWriter.write_bits(0, 40)))
      assert {:error, {:unknown_chat_format, 12}} = Formats.read(PacketReader.new(payload))
    end

    test "relay turns item guids into the items and drops unknown ones" do
      formats = [
        %{type: 9, start: 0, stop: 3, model: {:item_guid, 1}},
        %{type: 9, start: 4, stop: 7, model: {:item_guid, 2}},
        %{type: 9, start: 4, stop: 7, model: {:item_guid, 4}},
        %{type: 5, start: 8, stop: 9, model: {:quest_id, 3}}
      ]

      full = Formats.item_full(guid: 2, item2_id: 600, circuit_data: 35)

      assert [
               %{type: 4, start: 0, stop: 3, model: {:item_id, 500}},
               %{type: 8, start: 4, stop: 7, model: ^full},
               %{type: 5, model: {:quest_id, 3}}
             ] = Formats.relay(formats, fn 1 -> {:item_id, 500}; 2 -> full; _ -> nil end)
    end

    test "relay passes on no ItemFull from a client" do
      full = %{type: 8, start: 0, stop: 3, model: Formats.item_full(guid: 2, item2_id: 600)}
      assert Formats.relay([full], fn _ -> {:item_id, 600} end) == []
    end

    test "valid? keeps formats inside the text" do
      assert Formats.valid?([%{start: 0, stop: 3, type: 0, model: {:bit, 0}}], "abc")
      refute Formats.valid?([%{start: 0, stop: 4, type: 0, model: {:bit, 0}}], "abc")
      refute Formats.valid?([%{start: 3, stop: 1, type: 0, model: {:bit, 0}}], "abc")
    end

    # An emoji is a surrogate pair in the client's string, an accent put on with U+0301 a place of its own.
    test "valid? counts the places of the client's UTF-16 string" do
      for text <- ["\u{1F600} [Q]", "e\u0301 [Q]"] do
        assert Formats.valid?([%{start: 3, stop: 6, type: 5, model: {:quest_id, 3}}], text)
        refute Formats.valid?([%{start: 3, stop: 7, type: 5, model: {:quest_id, 3}}], text)
      end
    end
  end

  describe "ClientChat and ClientChatWhisper" do
    test "a plain line" do
      payload =
        bits(fn w ->
          w
          |> PacketWriter.write_bits(4, 14)
          |> PacketWriter.write_uint64(0)
          |> wstr("hello")
          |> PacketWriter.write_bits(0, 5)
          |> PacketWriter.write_uint16(17)
        end)

      assert {:ok, %ClientChat{channel_type: 4, chat_id: 0, message: "hello", formats: [], chat_message_id: 17}, _} =
               ClientChat.read(PacketReader.new(payload))
    end

    test "a line with an item link keeps its message id" do
      payload =
        bits(fn w ->
          w
          |> PacketWriter.write_bits(18, 14)
          |> PacketWriter.write_uint64(77)
          |> wstr("see [I]")
          |> PacketWriter.write_bits(1, 5)
          |> Formats.write(%{type: 9, start: 4, stop: 7, model: {:item_guid, 42}})
          |> PacketWriter.write_uint16(5)
        end)

      assert {:ok,
              %ClientChat{
                channel_type: 18,
                chat_id: 77,
                formats: [%{model: {:item_guid, 42}}],
                chat_message_id: 5
              }, _} = ClientChat.read(PacketReader.new(payload))
    end

    test "a whisper, character and account" do
      payload = fn account ->
        bits(fn w ->
          w
          |> wstr("Robot")
          |> wstr("")
          |> wstr("psst")
          |> PacketWriter.write_bits(0, 5)
          |> PacketWriter.write_uint16(9)
          |> PacketWriter.write_bits(account, 1)
        end)
      end

      assert {:ok, %{to_name: "Robot", to_realm: "", message: "psst", chat_message_id: 9, account_whisper: false}} =
               ClientMessages.read(:client_chat_whisper, payload.(0))

      assert {:ok, %{account_whisper: true}} = ClientMessages.read(:client_chat_whisper, payload.(1))
    end

    test "truncated lines are errors" do
      assert {:error, _} = ClientChat.read(PacketReader.new(<<1, 2>>))
      assert {:error, _} = ClientMessages.read(:client_chat_whisper, <<0>>)
    end
  end

  describe "chat channel messages" do
    test "join" do
      payload =
        bits(fn w ->
          w
          |> PacketWriter.write_bits(18, 14)
          |> wstr("Tanks")
          |> wstr("secret")
          |> PacketWriter.write_uint32(3)
        end)

      assert {:ok, %{type: 18, name: "Tanks", password: "secret", order: 3}} =
               ClientMessages.read(:client_chat_join, payload)
    end

    test "leave and list read a channel" do
      payload = bits(&(&1 |> PacketWriter.write_bits(18, 14) |> PacketWriter.write_uint64(77)))
      assert {:ok, %{type: 18, chat_id: 77}} = ClientMessages.read(:client_chat_leave, payload)
      assert {:ok, %{type: 18, chat_id: 77}} = ClientMessages.read(:client_chat_list, payload)
    end

    test "kick and owner name a character" do
      payload =
        bits(&(&1 |> PacketWriter.write_bits(18, 14) |> PacketWriter.write_uint64(77) |> wstr("Robot")))

      assert {:ok, %{chat_id: 77, character: "Robot"}} = ClientMessages.read(:client_chat_kick, payload)
      assert {:ok, %{chat_id: 77, character: "Robot"}} = ClientMessages.read(:client_chat_owner, payload)
    end

    test "moderator and mute carry a flag" do
      payload = fn flag ->
        bits(
          &(&1
            |> PacketWriter.write_bits(18, 14)
            |> PacketWriter.write_uint64(77)
            |> wstr("Robot")
            |> PacketWriter.write_bits(flag, 1))
        )
      end

      assert {:ok, %{character: "Robot", set: true}} = ClientMessages.read(:client_chat_moderator, payload.(1))
      assert {:ok, %{character: "Robot", set: false}} = ClientMessages.read(:client_chat_mute, payload.(0))
    end

    test "password" do
      payload =
        bits(&(&1 |> PacketWriter.write_bits(18, 14) |> PacketWriter.write_uint64(77) |> wstr("pw")))

      assert {:ok, %{chat_id: 77, password: "pw"}} = ClientMessages.read(:client_chat_password, payload)
    end
  end

  describe "friendship messages" do
    test "block and ignore strangers are one bit" do
      assert {:ok, %{block: true}} = ClientFriendship.read(:client_friendship_block, <<1>>)
      assert {:ok, %{ignore: false}} = ClientFriendship.read(:client_friendship_ignore_strangers_state, <<0>>)
    end

    test "add by name" do
      payload =
        bits(
          &(&1
            |> wstr("Robot")
            |> wstr("")
            |> PacketWriter.write_bits(3, 4)
            |> wstr("rival!"))
        )

      assert {:ok, %{name: "Robot", realm_name: "", type: 3, note: "rival!"}} =
               ClientFriendship.read(:client_friendship_add_by_name, payload)
    end

    test "add by identity" do
      payload =
        bits(&(&1 |> identity({1, 42}) |> PacketWriter.write_bits(1, 4) |> wstr("")))

      assert {:ok, %{identity: {1, 42}, type: 1, note: ""}} =
               ClientFriendship.read(:client_friendship_account_add_by_identity, payload)
    end

    test "invite response" do
      payload = bits(&(&1 |> PacketWriter.write_uint64(9) |> PacketWriter.write_bits(2, 3)))

      assert {:ok, %{invite_id: 9, response: 2}} =
               ClientFriendship.read(:client_friendship_invite_response, payload)
    end

    test "invite mark seen has an 8 bit count" do
      payload =
        bits(
          &(&1
            |> PacketWriter.write_bits(2, 8)
            |> PacketWriter.write_uint64(5)
            |> PacketWriter.write_uint64(6))
        )

      assert {:ok, %{invite_ids: [5, 6]}} =
               ClientFriendship.read(:client_friendship_invite_mark_seen, payload)
    end

    test "remove and notes by identity or name" do
      assert {:ok, %{identity: {1, 42}, type: 3}} =
               ClientFriendship.read(
                 :client_friendship_remove_by_identity,
                 bits(&(&1 |> identity({1, 42}) |> PacketWriter.write_bits(3, 4)))
               )

      assert {:ok, %{name: "Robot", realm_name: "", type: 0}} =
               ClientFriendship.read(
                 :client_friendship_remove_by_name,
                 bits(&(&1 |> wstr("Robot") |> wstr("") |> PacketWriter.write_bits(0, 4)))
               )

      assert {:ok, %{identity: {1, 42}, note: "tank"}} =
               ClientFriendship.read(
                 :client_friendship_set_note_by_identity,
                 bits(&(&1 |> identity({1, 42}) |> wstr("tank")))
               )

      assert {:ok, %{name: "Robot", note: "tank"}} =
               ClientFriendship.read(
                 :client_friendship_set_note_by_name,
                 bits(&(&1 |> wstr("Robot") |> wstr("") |> wstr("tank")))
               )
    end

    test "get locations: identities, then account friend ids" do
      payload =
        bits(
          &(&1
            |> PacketWriter.write_bits(2, 8)
            |> identity({1, 42})
            |> identity({1, 43})
            |> PacketWriter.write_bits(1, 8)
            |> PacketWriter.write_uint64(77))
        )

      assert {:ok, %{identities: [{1, 42}, {1, 43}], account_friend_ids: [77]}} =
               ClientFriendship.read(:client_friendship_get_locations, payload)
    end

    test "auto response messages and presence" do
      assert {:ok, %{away: "brb", busy: "raiding"}} =
               ClientFriendship.read(
                 :client_friendship_set_auto_response_message,
                 bits(&(&1 |> wstr("brb") |> wstr("raiding")))
               )

      assert {:ok, %{presence: 2}} =
               ClientFriendship.read(:client_friendship_account_personal_presence_change, bits(&PacketWriter.write_bits(&1, 2, 3)))
    end

    test "account messages" do
      assert {:ok, %{email: "a@b.c", note: "hi"}} =
               ClientFriendship.read(:client_friendship_account_add_by_email, bits(&(&1 |> wstr("a@b.c") |> wstr("hi"))))

      assert {:ok, %{identity: {1, 5}, note: "up"}} =
               ClientFriendship.read(
                 :client_friendship_account_upgrade_from_friend,
                 bits(&(&1 |> identity({1, 5}) |> wstr("up")))
               )

      assert {:ok, %{text: "Nick"}} =
               ClientFriendship.read(:client_friendship_account_set_public_display_name, bits(&wstr(&1, "Nick")))

      assert {:ok, %{text: "pub"}} =
               ClientFriendship.read(:client_friendship_account_set_public_note, bits(&wstr(&1, "pub")))

      assert {:ok, %{account_friend_id: 4, text: "priv"}} =
               ClientFriendship.read(
                 :client_friendship_account_set_private_data,
                 bits(&(&1 |> PacketWriter.write_uint64(4) |> PacketWriter.write_uint32(0) |> wstr("priv")))
               )

      assert {:ok, %{invite_id: 4, accept: true}} =
               ClientFriendship.read(
                 :client_friendship_account_invite_response,
                 bits(&(&1 |> PacketWriter.write_uint64(4) |> PacketWriter.write_bits(1, 1)))
               )

      assert {:ok, %{invite_id: 4}} =
               ClientFriendship.read(:client_friendship_account_invite_mark_seen, bits(&PacketWriter.write_uint64(&1, 4)))

      assert {:ok, %{account_friend_id: 4}} =
               ClientFriendship.read(:client_friendship_account_remove, bits(&PacketWriter.write_uint64(&1, 4)))
    end

    test "truncated messages are errors" do
      assert {:error, _} = ClientFriendship.read(:client_friendship_add_by_name, <<0>>)
      assert {:error, _} = ClientFriendship.read(:client_friendship_get_locations, <<5>>)
    end
  end

  describe "ClientPlayerInfoRequest" do
    test "type and identity" do
      payload = bits(&(&1 |> PacketWriter.write_bits(2, 4) |> identity({1, 42})))
      assert {:ok, %ClientPlayerInfoRequest{type: 2, realm_id: 1, id: 42}, _} =
               ClientPlayerInfoRequest.read(PacketReader.new(payload))

      assert {:error, _} = ClientPlayerInfoRequest.read(PacketReader.new(<<2>>))
    end
  end

  describe "ClientWhoRequest" do
    test "every parameter type, with groups" do
      payload =
        bits(fn w ->
          w
          |> PacketWriter.write_uint32(9)
          |> param(0, &(&1 |> PacketWriter.write_uint32(10) |> PacketWriter.write_uint32(20)))
          |> param(1, &PacketWriter.write_bits(&1, 3, 14))
          |> param(2, &PacketWriter.write_bits(&1, 1, 3))
          |> param(3, &PacketWriter.write_bits(&1, 4, 14))
          |> param(4, &PacketWriter.write_bits(&1, 647, 15))
          |> param(5, &wstr(&1, "The Guild"))
          |> param(6, &wstr(&1, "Rob"))
          |> param(
            7,
            &(&1
              |> wstr("Esper")
              |> PacketWriter.write_bits(0, 14)
              |> PacketWriter.write_bits(0, 3)
              |> PacketWriter.write_bits(5, 14)
              |> PacketWriter.write_bits(0, 15)
              |> PacketWriter.write_bits(0, 14))
          )
          |> param(8, &PacketWriter.write_bits(&1, 167, 14))
          |> PacketWriter.write_uint32(2)
          |> PacketWriter.write_uint32(3)
          |> PacketWriter.write_uint32(6)
        end)

      assert {:ok, %{parameters: parameters, group_counts: [3, 6]}} = Who.read(payload)

      assert [
               {:level, 10, 20},
               {:race, 3},
               {:path, 1},
               {:class, 4},
               {:zone, 647},
               {:guild, "The Guild"},
               {:player, "Rob"},
               {:combo, %{text: "Esper", class: 5, race: 0}},
               {:faction, 167}
             ] = parameters
    end

    test "an empty request" do
      payload = bits(&(&1 |> PacketWriter.write_uint32(0) |> PacketWriter.write_uint32(0)))
      assert {:ok, %{parameters: [], group_counts: []}} = Who.read(payload)
    end

    test "unknown parameter types and absurd counts are refused" do
      bad = bits(&(&1 |> PacketWriter.write_uint32(1) |> PacketWriter.write_bits(12, 4)))
      assert {:error, {:unknown_who_parameter, 12}} = Who.read(bad)
      assert {:error, :too_many_parameters} = Who.read(bits(&PacketWriter.write_uint32(&1, 100_000)))
    end
  end

  defp param(w, type, data), do: w |> PacketWriter.write_bits(type, 4) |> data.()
end
