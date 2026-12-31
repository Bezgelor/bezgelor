defmodule BezgelorWorld.Marketplace.CommodityItemTest do
  @moduledoc """
  What the commodity exchange takes is what the client lists there (WildStar64.exe 1.7.8.16042, 0x1406197b0). GitHub 4405:
  dyes, most of which do not stack, were refused. No database.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.Marketplace.Rules

  @dye_type_text "Dye"

  test "a dye that does not bind is a commodity, also one that does not stack" do
    # Spirovine Dye, Laser Beam Dye
    for id <- [29_668, 29_669] do
      assert {:ok, %{max_stack_count: 1}} = Store.get(:items, id)
      assert Rules.commodity_item?(id)
    end

    # Grimvault Violet binds on pickup.
    refute Rules.commodity_item?(91_325)
  end

  test "every dye of the client's table that does not bind on pickup is one" do
    dyes =
      for item <- Store.list(:items),
          {:ok, %{localizedTextId: text}} <- [Store.get(:item_types, item.type_id)],
          BezgelorData.get_text(text) == {:ok, @dye_type_text},
          do: item

    {bound, free} = Enum.split_with(dyes, &(Bitwise.band(&1.bind_flags, 0x08) != 0))
    assert length(free) > 100 and bound != []
    assert Enum.reject(free, &(Rules.commodity_item?(&1.id) or Rules.retired_item?(&1.id))) == []
    refute Enum.any?(bound, &Rules.commodity_item?(&1.id))
  end

  test "materials, food and potions are commodities" do
    # Iron Chunk, Honeywheat, Grilled Roan Steak, Major Potion of Vision
    for id <- [81_821, 3908, 12_912, 11_531], do: assert(Rules.commodity_item?(id), "#{id}")
  end

  test "what the client keeps off the exchange is none, however well it stacks" do
    # Laundry Lines (decor), Stormtalon Reward Bag, Raw Butter (vendor reagent), Lemon-Aid (vanishes on logout), a retired
    # Iron Chunk, Eldan Power Fragment (binds on pickup), and an unknown item
    for id <- [15_891, 20_485, 3876, 28_008, 12_542, 14_407, 0], do: refute(Rules.commodity_item?(id), "#{id}")
  end
end
