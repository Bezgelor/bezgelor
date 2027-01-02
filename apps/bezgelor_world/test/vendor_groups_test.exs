defmodule BezgelorWorld.VendorGroupsTest do
  @moduledoc """
  GitHub #2634: the client froze when a player opened the shop of Quartermaster Perax (54619) or Dekaar (54622) and
  again on each purchase. It draws every row of the open group, and their shops were one group of over a thousand rows.
  They now send groups named by the client's own texts (`BezgelorWorld.Vendor.Groups`). Nothing else of them changes,
  and no other shop does.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Names, Store}
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Marketplace.Rules
  alias BezgelorWorld.Vendor
  alias BezgelorWorld.Vendor.Groups

  @quartermasters [54_619, 54_622]
  # `BezgelorProtocol.Connection`: the longest message the client accepts by default.
  @message_limit 131_070

  test "every item is in exactly one group, and every group has an item" do
    for vendor <- @quartermasters do
      {:ok, shop} = Vendor.stock(vendor)
      indexes = Enum.map(shop.categories, & &1.index)
      texts = Enum.map(shop.categories, & &1.localised_text_id)

      assert indexes == Enum.to_list(1..length(shop.categories)//1) and indexes != []
      assert texts == Enum.uniq(texts)
      assert Enum.all?(shop.items, &(&1.category_index in indexes))
      assert shop.items |> Enum.map(& &1.category_index) |> Enum.uniq() |> Enum.sort() == indexes
    end
  end

  test "no group has more than 150 rows" do
    for vendor <- @quartermasters do
      {:ok, shop} = Vendor.stock(vendor)
      assert length(shop.items) > 1_000

      largest =
        shop.items |> Enum.frequencies_by(& &1.category_index) |> Map.values() |> Enum.max()

      assert largest <= 150
    end
  end

  test "the items, their order and their prices are those of the archived page" do
    for vendor <- @quartermasters do
      {:ok, inventory} = Store.get_vendor_inventory_for_creature(vendor)
      page = inventory.items |> Enum.map(& &1.item_id) |> Enum.reject(&Rules.retired_item?/1)
      {:ok, packet} = Vendor.open(vendor, 77)

      # (an entry with no extra cost is priced by the client's own item row, as before)
      assert Enum.map(packet.items, &Map.delete(&1, :category_index)) ==
               for({item, index} <- Enum.with_index(page, 1), do: %{index: index, item_id: item})

      assert packet.sell_price_multiplier == 1.0
      assert packet.buy_price_multiplier == 1.0
      # A purchase names the item by its index, whatever its group.
      assert Vendor.item_at(length(page)) == List.last(page)
    end
  end

  test "the groups are kind by kind, level rising, by the client's names" do
    {:ok, shop} = Vendor.stock(54_619)
    names = Enum.map(shop.categories, &Names.text(&1.localised_text_id))
    assert hd(names) == "Weapons - Level 5"
    assert List.last(names) == "Gadgets - Level 50"

    kinds = names |> Enum.map(&(&1 |> String.split(" - ") |> hd())) |> Enum.dedup()

    assert kinds == [
             "Weapons",
             "Light Armor",
             "Medium Armor",
             "Heavy Armor",
             "Accessories",
             "Gadgets"
           ]

    levels = for "Weapons - Level " <> level <- names, do: String.to_integer(level)
    assert levels == Enum.sort(levels)

    # An item is under the highest named level that is not above its own (a gadget of level 20 is under the lowest, 22).
    for %{item_id: id, category_index: index} <- shop.items do
      {:ok, item} = Store.get(:items, id)
      [kind, "Level " <> level] = names |> Enum.at(index - 1) |> String.split(" - ")
      level = String.to_integer(level)
      gadget? = item.type_id == 215
      assert gadget? == (kind == "Gadgets")
      assert level <= item.required_level or (gadget? and level == 22), "item #{id}"
      unless gadget?, do: assert(item.required_level - level < 5 or level == 50, "item #{id}")
    end
  end

  test "the message is under the client's limit" do
    for vendor <- @quartermasters do
      {:ok, packet} = Vendor.open(vendor, 77)
      assert byte_size(bytes(packet)) < @message_limit
    end
  end

  test "a shop without groups sends the same bytes as before" do
    # Amylee Silverstand (an archived page of 16 armor items) and every other vendor with a list whose lines name no
    # group (those that do, as the rune exchange, have tests of their own).
    others =
      for v <- Store.get_all_vendors(),
          v.creature_id not in @quartermasters,
          Store.get_entity_vendor(v.creature_id) == :error,
          not names_groups?(v.creature_id),
          do: v.creature_id

    assert 312 in others

    for vendor <- Enum.uniq(others), {:ok, shop} <- [Vendor.stock(vendor)] do
      assert shop.categories == []
      assert Enum.all?(shop.items, &(&1.category_index == 0))
    end

    {:ok, inventory} = Store.get_vendor_inventory_for_creature(312)

    before = %ServerVendorItemsUpdated{
      guid: 91,
      categories: [],
      items:
        for {item, index} <- Enum.with_index(inventory.items, 1) do
          %{index: index, item_id: item.item_id, category_index: 0}
        end
    }

    {:ok, now} = Vendor.open(312, 91)
    assert bytes(now) == bytes(before)
  end

  test "an item of no known kind stays in the client's General" do
    # Weak Power Core (a tradeskill reagent), beside a weapon.
    shop = %{
      categories: [],
      items: [
        %{index: 1, item_id: 84_106, category_index: 0},
        %{index: 2, item_id: 13_179, category_index: 0}
      ]
    }

    assert %{categories: [%{index: 1, localised_text_id: 712_282}], items: [core, weapon]} =
             Groups.arrange(shop, 54_619)

    assert core.category_index == 0
    assert weapon.category_index == 1
    assert Groups.arrange(shop, 312) == shop
  end

  defp bytes(packet) do
    {:ok, writer} = ServerVendorItemsUpdated.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp names_groups?(creature_id) do
    case Store.get_vendor_inventory_for_creature(creature_id) do
      {:ok, %{items: [_ | _] = items}} -> Enum.any?(items, & &1[:group])
      _ -> false
    end
  end
end
