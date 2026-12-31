defmodule BezgelorWorld.Marketplace.CommoditySatchelTest do
  @moduledoc """
  A commodity sell order of a crafting material kept in the supply satchel (report 1871, 1.1.4
  build: "At the Commodity Broker, cannot create sell order or sell if item is in tradeskill
  bag"). The client's Commodities Exchange lists the player's non-soulbound commodity items from
  the inventory and the supply satchel on its Sell tabs (MarketplaceCommodity.lua,
  `Unit:GetSupplySatchelItems`; docs/community/lua-api/addons/MarketplaceCommodity.md), so it
  offers a sell order for satchel stock; the server took the order's units from the bags only.
  Designed: the bags' units go first, the satchel covers the rest (an order the bags could fill
  alone is unchanged).
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, except: [ctx: 1, ctx: 2]

  alias BezgelorDb.Marketplace, as: Db
  alias BezgelorDb.Repo
  alias BezgelorDb.Tradeskills, as: Satchel
  alias BezgelorProtocol.Packets.World.ServerCommodityOrderResult
  alias BezgelorProtocol.Packets.World.Tradeskills.ServerSupplySatchelUpdate
  alias BezgelorWorld.Marketplace

  @moduletag :database

  # Iron Chunk: Item2 81821, stacks to 250, the item of TradeskillMaterial 165 (item2IdStatRevolution).
  @iron 81_821
  @iron_material 165

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, seller: player("Seller")}
  end

  defp sell(p, quantity) do
    Marketplace.place_order(
      %{character_id: p.character.id, character_name: p.character.name, account_id: p.account.id, access?: fn _ -> true end},
      %{
        order_id: 0,
        item_id: @iron,
        quantity: quantity,
        price_per_unit: 1_000,
        price: quantity * 1_000,
        buy?: false,
        force_immediate?: false,
        listed_at: 0,
        expires_at: 0
      }
    )
  end

  defp result(packets), do: Enum.find(packets, &match?(%ServerCommodityOrderResult{}, &1))
  defp satchel(p), do: Map.get(Satchel.satchel(p.character.id), @iron_material, 0)

  test "the material is a commodity and a satchel material" do
    assert BezgelorWorld.Marketplace.Rules.commodity_item?(@iron)
    assert BezgelorWorld.SupplySatchel.material_id(@iron) == @iron_material
  end

  test "a sell order of Iron Chunks held only in the supply satchel is placed, and the satchel gives them up", %{seller: s} do
    Satchel.put_satchel(s.character.id, %{@iron_material => 20})
    packets = sell(s, 20)

    assert %ServerCommodityOrderResult{result: :ok, order: %{quantity: 20}} = result(packets)
    assert satchel(s) == 0
    assert [%ServerSupplySatchelUpdate{material_id: @iron_material, stack_count: 0}] = Enum.filter(packets, &match?(%ServerSupplySatchelUpdate{}, &1))
    assert Db.holdings().items == %{@iron => 20}
  end

  test "the bags' units go first and the satchel covers the rest", %{seller: s} do
    give(s, @iron, 5, 250)
    Satchel.put_satchel(s.character.id, %{@iron_material => 10})

    assert %ServerCommodityOrderResult{result: :ok} = result(sell(s, 12))
    assert bag_items(s) == []
    assert satchel(s) == 3
    assert Db.holdings().items == %{@iron => 12}
  end

  # Controls: an order the bags fill alone leaves the satchel alone; one neither can fill moves nothing.
  test "an order the bags can fill alone does not touch the satchel", %{seller: s} do
    give(s, @iron, 30, 250)
    Satchel.put_satchel(s.character.id, %{@iron_material => 10})

    packets = sell(s, 20)
    assert %ServerCommodityOrderResult{result: :ok} = result(packets)
    assert [%{quantity: 10}] = bag_items(s)
    assert satchel(s) == 10
    assert Enum.filter(packets, &match?(%ServerSupplySatchelUpdate{}, &1)) == []
  end

  test "more than the bags and the satchel hold together is refused and nothing moves", %{seller: s} do
    give(s, @iron, 5, 250)
    Satchel.put_satchel(s.character.id, %{@iron_material => 10})

    assert %ServerCommodityOrderResult{result: :not_enough_to_fill_quantity} = result(sell(s, 16))
    assert [%{quantity: 5}] = bag_items(s)
    assert satchel(s) == 10
    assert Db.holdings().open_orders == 0
  end

  # Review 4, finding C1: a bind-on-pickup material (Item2 bind_flags 0x08) is soulbound and may not
  # reach the exchange, from the satchel or the bags (the client's Sell tabs list only non-soulbound
  # items; a modified client can still send the order). Eldan Power Fragment: Item2 14407, stacks to
  # 250, bind_flags 8, TradeskillMaterial 209. Mail, auctions and the guild bank already refuse it
  # (`Trade.Rules.soulbound?/2`).
  @eldan_fragment 14_407
  @eldan_material 209

  defp sell_item(p, item_id, quantity) do
    Marketplace.place_order(
      %{character_id: p.character.id, character_name: p.character.name, account_id: p.account.id, access?: fn _ -> true end},
      %{order_id: 0, item_id: item_id, quantity: quantity, price_per_unit: 1_000, price: quantity * 1_000, buy?: false,
        force_immediate?: false, listed_at: 0, expires_at: 0}
    )
  end

  test "the Eldan Power Fragment is a bind-on-pickup satchel material and no commodity" do
    refute BezgelorWorld.Marketplace.Rules.commodity_item?(@eldan_fragment)
    assert BezgelorWorld.SupplySatchel.material_id(@eldan_fragment) == @eldan_material
    assert BezgelorWorld.Trade.Rules.soulbound?(@eldan_fragment)
  end

  test "a bind-on-pickup material in the satchel cannot be sold, and stays", %{seller: s} do
    Satchel.put_satchel(s.character.id, %{@eldan_material => 10})

    assert %ServerCommodityOrderResult{result: :item_bad_id} = result(sell_item(s, @eldan_fragment, 10))
    assert Map.get(Satchel.satchel(s.character.id), @eldan_material, 0) == 10
    assert Db.holdings().open_orders == 0
  end

  test "a bind-on-pickup material in the bags cannot be sold, and stays", %{seller: s} do
    give(s, @eldan_fragment, 10, 250)

    assert %ServerCommodityOrderResult{result: :item_bad_id} = result(sell_item(s, @eldan_fragment, 10))
    assert [%{quantity: 10}] = bag_items(s)
    assert Db.holdings().open_orders == 0
  end
end
