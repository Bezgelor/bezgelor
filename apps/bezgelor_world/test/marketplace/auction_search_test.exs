defmodule BezgelorWorld.Marketplace.AuctionSearchTest do
  @moduledoc """
  The auction house's search by rune slot and by stat goes by the listed copy of an item: its own rune
  slots and the stats its maker chose, not those of its Item2 row.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, except: [ctx: 1, ctx: 2]
  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.MarketAuction
  alias BezgelorProtocol.Packets.World.{ServerAuctionPostResult, ServerAuctionSearchResults}
  alias BezgelorWorld.{ItemProperties, Marketplace, Runecrafting}

  @moduletag :database

  # Crafted armour: all three of its stats are its maker's choice, so its Item2 row has none.
  @doublet 81_698
  # Its maker's choices in `crafted_state/0`: Critical Hit rating and two more.
  @critical 34

  # Item.CodeEnumRuneType
  @air 7
  @water 8
  @earth 9
  @fire 10
  @life 12

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo)
    Ecto.Adapters.SQL.Sandbox.mode(Repo, {:shared, self()})
    {:ok, seller: player("Seller"), buyer: player("Buyer")}
  end

  defp mctx(p) do
    %{
      character_id: p.character.id,
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _kind -> true end
    }
  end

  defp list(p, item) do
    packets = Marketplace.post_auction(mctx(p), %{item_guid: item.id, min_bid: 500, buyout: 0})

    assert %{result: :ok, auction: %{auction_id: id}} =
             Enum.find(packets, &match?(%ServerAuctionPostResult{}, &1))

    id
  end

  # The ids a search for the doublet finds, in its order.
  defp search(p, filters, extra \\ %{}) do
    request = %{
      family_id: 0,
      category_id: 0,
      type_id: 0,
      item_ids: [@doublet],
      filters: filters,
      reverse?: false,
      sort: :min_bid,
      sort_property: 0,
      page: 0
    }

    assert [%ServerAuctionSearchResults{total: total, auctions: auctions}] =
             Marketplace.search(mctx(p), Map.merge(request, extra))

    assert total == length(auctions)
    Enum.map(auctions, & &1.auction_id)
  end

  test "a rune slot filter finds the listings with that many slots of the element", %{
    seller: s,
    buyer: b
  } do
    # Slots: fire (with a rune in it), water, air, life.
    id = list(s, give_crafted(s))

    for element <- [@fire, @water, @air, @life],
        do: assert(search(b, [{:rune_slot, element, 1}]) == [id])

    assert search(b, [{:rune_slot, @earth, 1}]) == []
    assert search(b, [{:rune_slot, @fire, 2}]) == []
    # All of a search's filters count.
    assert search(b, [{:rune_slot, @fire, 1}, {:rune_slot, @earth, 1}]) == []
  end

  test "an item nobody engraved is found by the slots it was listed with", %{seller: s, buyer: b} do
    item = give(s, @doublet, 1)
    slots = Runecrafting.state(item, item.runes).slots
    assert slots != []
    id = list(s, item)

    for element <- 1..7 do
      count = Enum.count(slots, &(&1 == element))
      assert search(b, [{:rune_slot, element + 6, count + 1}]) == []
      if count > 0, do: assert(search(b, [{:rune_slot, element + 6, count}]) == [id])
    end
  end

  test "a listing without stored slots has none to find", %{seller: s, buyer: b} do
    id = list(s, give(s, @doublet, 1))
    Repo.update_all(from(a in MarketAuction, where: a.id == ^id), set: [runes: nil])
    for type <- 7..13, do: assert(search(b, [{:rune_slot, type, 1}]) == [])
    assert search(b, []) == [id]
  end

  test "a stat filter and the order by a stat go by what the maker chose", %{seller: s, buyer: b} do
    crafted = list(s, give_crafted(s))
    plain = list(b, give(b, @doublet, 1))

    # As the window asks: at least 1.
    assert search(b, [{:property_min, @critical, 1.0}]) == [crafted]
    assert search(b, [{:property_max, @critical, 0.0}]) == [plain]

    by_critical = %{sort: :property, sort_property: @critical}
    assert search(b, [], by_critical) == [plain, crafted]
    assert search(b, [], Map.put(by_critical, :reverse?, true)) == [crafted, plain]
  end

  test "a rune in a slot does not count: the listing shows the slot empty", %{seller: s, buyer: b} do
    %{runes: %{"installed" => [rune | _]} = runes} = crafted_state()
    {property, value} = Enum.max_by(ItemProperties.properties(rune), &elem(&1, 1))
    assert value > 0
    without = Map.get(ItemProperties.properties(@doublet), property, 0.0)

    item = s |> give(@doublet, 1) |> Ecto.Changeset.change(runes: runes) |> Repo.update!()
    assert ItemProperties.sum([item])[property] > without + value / 2

    id = list(s, item)
    assert search(b, [{:property_min, property, without + value / 2}]) == []
    assert search(b, []) == [id]
  end
end
