defmodule BezgelorProtocol.ClientOracle.PregamePacketsTest do
  @moduledoc "Character-select and storefront packets, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerAccountCurrencySet,
    ServerAccountEntitlements,
    ServerAccountTier,
    ServerCharacterCreate,
    ServerCharacterList,
    ServerCharacterRenameResult,
    ServerGenericUnlockAccountList,
    ServerMaxCharacterLevelAchieved,
    ServerRewardPropertySet,
    ServerStoreFinalise,
    ServerStoreOffers
  }

  # The packets CharacterListHandler and BezgelorWorld.Handler.StorefrontHandler.RequestCatalog sends.
  cases = [
    {:server_account_currency_set, ServerAccountCurrencySet,
     quote(do: %ServerAccountCurrencySet{currencies: []})},
    {:server_generic_unlock_account_list, ServerGenericUnlockAccountList,
     quote(do: %ServerGenericUnlockAccountList{unlock_ids: []})},
    {:server_account_entitlements, ServerAccountEntitlements,
     quote(
       do: %ServerAccountEntitlements{
         entitlements: [%ServerAccountEntitlements.Entitlement{type: 12, count: 10}]
       }
     )},
    {:server_account_tier, ServerAccountTier, quote(do: %ServerAccountTier{tier: 1})},
    {:server_reward_property_set, ServerRewardPropertySet,
     quote(do: ServerRewardPropertySet.with_character_slots(12))},
    {:server_max_character_level_achieved, ServerMaxCharacterLevelAchieved,
     quote(do: %ServerMaxCharacterLevelAchieved{level: 50})},
    {:server_store_offers, ServerStoreOffers, quote(do: %ServerStoreOffers{offer_groups: []})},
    {:server_store_finalise, ServerStoreFinalise, quote(do: %ServerStoreFinalise{})}
  ]

  for {opcode, module, packet} <- cases do
    test "#{opcode}" do
      assert :ok =
               ClientOracle.accepts?(
                 unquote(opcode),
                 ClientOracle.encode(unquote(module), unquote(packet))
               )
    end
  end

  defp cut(payload), do: binary_part(payload, 0, byte_size(payload) - 1)

  describe "realm packets" do
    alias BezgelorProtocol.Packets.Realm.{ServerRealmInfo, ServerRealmMessages}

    test "ServerRealmInfo: accepted whole, rejected when cut short" do
      packet = %ServerRealmInfo{
        address: ServerRealmInfo.ip_to_uint32("127.0.0.1"),
        port: 24000,
        session_key: :binary.copy(<<7>>, 16),
        account_id: 42,
        realm_name: "Bezgelor",
        flags: 0,
        type: :pve,
        note_text_id: 0
      }

      payload = ClientOracle.encode(ServerRealmInfo, packet)
      assert :ok = ClientOracle.accepts?(:server_realm_info, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_realm_info, cut(payload))
    end

    test "ServerRealmMessages: accepted whole, rejected when cut short" do
      packet = %ServerRealmMessages{
        messages: [
          %ServerRealmMessages.Message{index: 0, message: "Welcome"},
          %ServerRealmMessages.Message{index: 1, messages: ["Line one", "Line two"]}
        ]
      }

      payload = ClientOracle.encode(ServerRealmMessages, packet)
      assert :ok = ClientOracle.accepts?(:server_realm_messages, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_realm_messages, cut(payload))
    end
  end

  describe "ServerCharacterCreate" do
    for {label, packet} <- [
          {"success", quote(do: ServerCharacterCreate.success(12_345, 870))},
          {"name taken", quote(do: ServerCharacterCreate.failure(:name_taken))},
          {"invalid faction", quote(do: ServerCharacterCreate.failure(:invalid_faction))},
          {"insufficient funds (Level 50 without a boost token)",
           quote(do: ServerCharacterCreate.failure(:insufficient_funds))}
        ] do
      test "#{label}: accepted whole, rejected when cut short" do
        payload = ClientOracle.encode(ServerCharacterCreate, unquote(packet))
        assert :ok = ClientOracle.accepts?(:server_character_create, payload)
        assert {:error, _} = ClientOracle.accepts?(:server_character_create, cut(payload))
      end
    end

    test "Result is 6 bits: the client reads 0x39 (InsufficientFunds) and 0x0C whole" do
      for {reason, code} <- [insufficient_funds: 0x39, server_error: 0x0C, name_taken: 0x06, success: 0x03] do
        payload = ClientOracle.encode(ServerCharacterCreate, ServerCharacterCreate.failure(reason))
        {:ok, %{struct: struct, consumed_bits: 102}} = ClientOracle.unpack(:server_character_create, payload)
        <<_id::little-64, _world::little-32, result::little-32, _::binary>> = Base.decode16!(struct, case: :mixed)
        assert result == code
      end
    end
  end

  describe "ServerCharacterRenameResult" do
    for {label, result, name} <- [
          {"renamed", :ok, "Kit Brinny"},
          {"name taken", :name_taken, "Kit"},
          {"character online", :character_online, ""}
        ] do
      test "#{label}: accepted whole, rejected when cut short" do
        packet = %ServerCharacterRenameResult{
          result: unquote(result),
          character_id: 12_345,
          name: unquote(name)
        }

        payload = ClientOracle.encode(ServerCharacterRenameResult, packet)
        assert :ok = ClientOracle.accepts?(:server_character_rename_result, payload)
        assert {:error, _} = ClientOracle.accepts?(:server_character_rename_result, cut(payload))
      end
    end

    test "Result is 6 bits and the character id follows it: the client reads RenameOk and 0x2B whole" do
      id = 0x0102_0304_0506_0708

      for {result, code} <- [ok: 0x12, character_online: 0x2B, no_currency: 0x13, failed: 0x0D] do
        packet = %ServerCharacterRenameResult{result: result, character_id: id, name: "Kit"}
        payload = ClientOracle.encode(ServerCharacterRenameResult, packet)

        # 6 + 64 bits, then the name: 1 + 7 bits of length and three 16-bit characters.
        {:ok, %{struct: struct, consumed_bits: 126}} =
          ClientOracle.unpack(:server_character_rename_result, payload)

        <<read::little-32, _pad::32, character_id::little-64, _::binary>> =
          Base.decode16!(struct, case: :mixed)

        assert read == code
        assert character_id == id
      end
    end
  end

  describe "ServerCharacterList" do
    alias BezgelorProtocol.Packets.World.ServerCharacterList.{CharacterEntry, ItemVisual}

    defp entry(id, overrides \\ []) do
      struct!(
        CharacterEntry,
        Keyword.merge(
          [
            id: id,
            name: "Tester#{id}",
            sex: 1,
            race: 1,
            class: 1,
            faction: 167,
            level: 3,
            appearance: [%ItemVisual{slot: 0, display_id: 12, colour_set_id: 3, dye_data: -5}],
            gear: [%ItemVisual{slot: 2, display_id: 1500, colour_set_id: 0, dye_data: 0}],
            world_id: 426,
            world_zone_id: 1,
            position: {1.5, 2.5, -3.5},
            yaw: 0.5,
            pitch: 0.25,
            path: 1,
            gear_mask: 0xFFFFFFFF,
            costume_items: [1, 0, 0, 0, 0, 0, 52_594],
            costume_dyes: [0x8000_0401, 0, 0, 0, 0, 0, 0],
            bones: [0.5, -0.5, 1.0],
            last_logged_out_days: -1.5
          ],
          overrides
        )
      )
    end

    test "an empty list" do
      payload = ClientOracle.encode(ServerCharacterList, %ServerCharacterList{server_time: 1})
      assert :ok = ClientOracle.accepts?(:server_character_list, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_character_list, cut(payload))
    end

    test "characters with appearance, gear, a costume and bones" do
      packet = %ServerCharacterList{
        server_time: 1_700_000_000_000,
        characters: [entry(1), entry(2, costume_items: [], costume_dyes: [], bones: [], gear: [])],
        enabled_character_creation_ids: [1, 2, 3],
        disabled_character_creation_ids: [9],
        max_characters: 12
      }

      payload = ClientOracle.encode(ServerCharacterList, packet)
      assert :ok = ClientOracle.accepts?(:server_character_list, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_character_list, cut(payload))
    end

    test "every enabled creation row (the start types the client may offer) is accepted" do
      ids = BezgelorProtocol.CreationStart.enabled_ids()
      assert length(ids) > 200
      packet = %ServerCharacterList{server_time: 1, enabled_character_creation_ids: ids}
      payload = ClientOracle.encode(ServerCharacterList, packet)
      assert :ok = ClientOracle.accepts?(:server_character_list, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_character_list, cut(payload))
    end

    test "the packet built from database characters" do
      db_character = %{
        id: 100,
        name: "DBChar",
        sex: 0,
        race: 1,
        class: 1,
        active_path: 2,
        faction_id: 167,
        level: 30,
        world_id: 426,
        world_zone_id: 50,
        last_online: DateTime.add(DateTime.utc_now(), -86_400, :second),
        gear_mask: -1,
        appearance: nil
      }

      packet = ServerCharacterList.from_characters([db_character])
      payload = ClientOracle.encode(ServerCharacterList, packet)
      assert :ok = ClientOracle.accepts?(:server_character_list, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_character_list, cut(payload))
    end
  end
end
