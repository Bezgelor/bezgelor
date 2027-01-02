defmodule BezgelorProtocol.ClientOracle.InventoryPacketsTest do
  @moduledoc "Inventory, equipment and vendor packets, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerEntityVisualUpdate,
    ServerItemAdd,
    ServerItemDelete,
    ServerItemError,
    ServerItemMove,
    ServerItemStackCountUpdate,
    ServerItemSwap,
    ServerPlayerCreate
  }

  # Tester's starting Warrior gear at EquippedItem indexes, plus a stack in the
  # flat Inventory at index 17 (past the 16 default slots, i.e. in a bag).
  @inventory [
    %{
      guid: 2,
      item_id: 81359,
      location: :equipped,
      bag_index: 0,
      stack_count: 1,
      durability: 100
    },
    %{
      guid: 5,
      item_id: 81346,
      location: :equipped,
      bag_index: 16,
      stack_count: 1,
      durability: 100
    },
    %{
      guid: 4,
      item_id: 8534,
      location: :equipped,
      bag_index: 15,
      stack_count: 1,
      durability: 100
    },
    %{guid: 9, item_id: 33270, location: :bag, bag_index: 17, stack_count: 20, durability: 100}
  ]

  defp truncated(payload), do: binary_part(payload, 0, byte_size(payload) - 4)

  describe "ServerPlayerCreate (0x025E)" do
    test "with equipped and bag items and money" do
      packet = %ServerPlayerCreate{
        inventory: @inventory,
        money: %{1 => 123_456, 2 => 7, 7 => 0xFFFF_FFFF_FF},
        xp: 1050,
        faction_id: 167
      }

      payload = ClientOracle.encode(ServerPlayerCreate, packet)
      assert :ok = ClientOracle.accepts?(:server_player_create, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_player_create, truncated(payload))
    end
  end

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)
    assert {:error, _} = ClientOracle.accepts?(opcode, truncated(payload))
  end

  test "ServerItemMove (0x0569)" do
    check(:server_item_move, ServerItemMove, %ServerItemMove{guid: 5, location: 1, bag_index: 3})
  end

  test "ServerItemSwap (0x0568)" do
    check(:server_item_swap, ServerItemSwap, %ServerItemSwap{
      to: %{guid: 9, location: :equipped, bag_index: 0},
      from: %{guid: 2, location: :bag, bag_index: 3}
    })
  end

  test "ServerItemError (0x056A)" do
    check(:server_item_error, ServerItemError, %ServerItemError{
      item_guid: 9,
      error_code: :item_not_valid_for_slot
    })
  end

  test "ServerItemStackCountUpdate (0x017F)" do
    check(
      :server_item_stack_count_update,
      ServerItemStackCountUpdate,
      %ServerItemStackCountUpdate{
        guid: 11,
        stack_count: 12
      }
    )
  end

  test "ServerItemDelete (0x0148)" do
    check(:server_item_delete, ServerItemDelete, %ServerItemDelete{guid: 10, reason: :loot})
  end

  test "ServerEntityVisualUpdate (0x0905)" do
    check(:server_entity_visual_update, ServerEntityVisualUpdate, %ServerEntityVisualUpdate{
      unit_id: 0x1000_0001,
      race: 1,
      sex: 0,
      item_visuals: [{24, 1234, 0, 0}, {1, 9001, 12, 0xFFFF_FFFF}, {20, 4321, 0, 0}]
    })
  end

  describe "ServerItemAdd (0x0111)" do
    test "a stored item with reason NoReason" do
      payload =
        ClientOracle.encode(
          ServerItemAdd,
          struct(ServerItemAdd, Map.put(hd(@inventory), :reason, :no_reason))
        )

      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
      assert {:error, _} = ClientOracle.accepts?(:server_item_add, truncated(payload))
    end

    # The client's unpack puts the item flags byte at struct offset 0x48 (its item construction,
    # 0x140569d30, copies it to the byte ServerItemFlags sets) and the remaining time in ms at
    # 0x50 (non-zero: the item expires that long from now). A bound item read back from the
    # database must arrive Soulbound with no remaining time.
    test "a bound stored item arrives Soulbound with no remaining time" do
      stored = %{
        id: 2,
        item_id: 81359,
        container_type: :bag,
        slot: 3,
        quantity: 1,
        charges: 0,
        durability: 100,
        bound: true
      }

      payload = ClientOracle.encode(ServerItemAdd, ServerItemAdd.from_db(stored))
      assert :ok = ClientOracle.accepts?(:server_item_add, payload)
      {:ok, %{struct: hex}} = ClientOracle.unpack(:server_item_add, payload)
      record = Base.decode16!(hex, case: :mixed)

      <<_::binary-size(0x48), flags, _::binary>> = record
      <<_::binary-size(0x50), time_left::little-32, _::binary>> = record
      assert flags == 0x01
      assert time_left == 0
    end
  end
end

defmodule BezgelorProtocol.ClientOracle.VendorPacketsTest do
  @moduledoc "Vendor, buyback and currency packets, checked against the client's parser."
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    ServerBuybackItemRemoved,
    ServerBuybackItems,
    ServerBuybackItemUpdated,
    ServerCombatReward,
    ServerVendorItemsUpdated
  }

  defp check(opcode, module, packet) do
    payload = ClientOracle.encode(module, packet)
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 4))
  end

  @buyback %{unique_id: 3, item_id: 13179, quantity: 1, currencies: [{1, 78}]}

  test "ServerVendorItemsUpdated (0x090B): Supply Officer Mazzu's stock" do
    items =
      for {item_id, i} <- Enum.with_index([13179, 13176, 13148, 83720, 27873], 1),
          do: %{index: i, category_index: div(i + 1, 2), item_id: item_id}

    items =
      items ++
        [
          %{
            index: 6,
            category_index: 4,
            item_id: 83725,
            extra_cost1: %{type: 2, quantity: 50, item_or_currency_id: 2},
            extra_cost2: %{type: 1, quantity: 3, item_or_currency_id: 987}
          }
        ]

    check(:server_vendor_items_updated, ServerVendorItemsUpdated, %ServerVendorItemsUpdated{
      guid: 0x2000_0042,
      categories: [
        %{index: 1, localised_text_id: 712_282},
        %{index: 2, localised_text_id: 712_302}
      ],
      items: items
    })
  end

  test "ServerCombatReward (0x0919): credits total" do
    check(:server_combat_reward, ServerCombatReward, ServerCombatReward.currency(1, 123_456_789))
  end

  test "ServerBuybackItemUpdated (0x00BA)" do
    check(:server_buyback_item_updated, ServerBuybackItemUpdated, %ServerBuybackItemUpdated{
      item: @buyback
    })
  end

  test "ServerBuybackItemUpdated: a crafted item with runes" do
    stored = %{
      circuit: %{
        "props" => [34, 29, 0, 0, 0],
        "mults" => [1.0625, 0.875],
        "apsp" => 1,
        "apsp_max" => 5,
        "core" => 13_940
      },
      runes: %{"slots" => [1, 4, 6], "installed" => [22_000, 0, 22_001]}
    }

    check(:server_buyback_item_updated, ServerBuybackItemUpdated, %ServerBuybackItemUpdated{
      item: @buyback |> Map.put(:item_id, 1_137) |> Map.put(:stored, stored)
    })
  end

  test "ServerBuybackItems (0x00BC)" do
    check(:server_buyback_items, ServerBuybackItems, %ServerBuybackItems{
      items: [@buyback, %{@buyback | unique_id: 4, currencies: [{1, 5}, {2, 9}]}]
    })
  end

  test "ServerBuybackItemRemoved (0x00BD)" do
    check(:server_buyback_item_removed, ServerBuybackItemRemoved, %ServerBuybackItemRemoved{
      unique_id: 3
    })
  end
end
