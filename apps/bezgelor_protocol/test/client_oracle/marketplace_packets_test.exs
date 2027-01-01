defmodule BezgelorProtocol.ClientOracle.MarketplacePacketsTest do
  @moduledoc """
  Every commodity exchange and auction house message the server sends, parsed by
  the real client's unpack function: accepted whole, rejected when cut short, and
  the values the client decoded compared with what we sent.
  """
  use ExUnit.Case, async: true

  @moduletag :client_oracle

  alias BezgelorProtocol.ClientOracle

  alias BezgelorProtocol.Packets.World.{
    MarketplaceWire,
    ServerAuctionBidPosted,
    ServerAuctionBidResult,
    ServerAuctionCancelResult,
    ServerAuctionExpired,
    ServerAuctionOutbid,
    ServerAuctionPostResult,
    ServerAuctionSearchResults,
    ServerAuctionWon,
    ServerCommodityAuctionFilledPartial,
    ServerCommodityAuctionRemoved,
    ServerCommodityInfoResults,
    ServerCommodityOrderResult,
    ServerMarketplaceStatus,
    ServerOwnedCommodityOrders,
    ServerOwnedItemAuctions
  }

  defp check(module, packet) do
    payload = ClientOracle.encode(module, packet)
    opcode = module.opcode()
    assert :ok = ClientOracle.accepts?(opcode, payload)

    assert {:error, _} =
             ClientOracle.accepts?(opcode, binary_part(payload, 0, byte_size(payload) - 1))
  end

  # The client's decoded struct, as bytes.
  defp decoded(module, packet) do
    {:ok, %{struct: hex}} =
      ClientOracle.unpack(module.opcode(), ClientOracle.encode(module, packet))

    Base.decode16!(hex, case: :lower)
  end

  @listed ~U[2026-10-12 10:00:00Z]
  @expires ~U[2026-10-19 10:00:00Z]

  defp order(extra \\ %{}) do
    Map.merge(
      %{
        order_id: 0x1122334455,
        item_id: 12_886,
        quantity: 37,
        price_per_unit: 12_345,
        price: 37 * 12_345,
        buy?: true,
        force_immediate?: false,
        listed_at: @listed,
        expires_at: @expires
      },
      extra
    )
  end

  defp auction(extra \\ %{}) do
    Map.merge(
      %{
        auction_id: 0xAABBCCDD,
        owner_id: 101,
        min_bid: 5_000,
        buyout: 90_000,
        current_bid: 6_500,
        top_bidder_id: 202,
        seconds_left: 604_000,
        item_id: 33_333,
        quantity: 4
      },
      extra
    )
  end

  describe "commodity exchange" do
    test "ServerCommodityInfoResults, with and without orders" do
      check(ServerCommodityInfoResults, %ServerCommodityInfoResults{item_id: 12_886})

      check(ServerCommodityInfoResults, %ServerCommodityInfoResults{
        item_id: 12_886,
        buy_count: 120,
        buy_prices: [900, 880, 850],
        sell_count: 75,
        sell_prices: [1_000, 1_100, 1_300],
        orders: [order(), order(%{buy?: false, order_id: 0})]
      })
    end

    test "ServerCommodityOrderResult, ok and refused" do
      check(ServerCommodityOrderResult, %ServerCommodityOrderResult{result: :ok, order: order(), cost: 2_000})

      check(ServerCommodityOrderResult, %ServerCommodityOrderResult{
        result: :cannot_fill_order,
        order: order(%{order_id: 0, force_immediate?: true}),
        cost: 0
      })
    end

    test "ServerCommodityAuctionRemoved and FilledPartial" do
      for type <- [:fill, :expire, :cancel] do
        check(ServerCommodityAuctionRemoved, %ServerCommodityAuctionRemoved{order: order(), type: type})
      end

      check(ServerCommodityAuctionFilledPartial, %ServerCommodityAuctionFilledPartial{order: order(%{quantity: 12})})
    end

    test "ServerOwnedCommodityOrders" do
      check(ServerOwnedCommodityOrders, %ServerOwnedCommodityOrders{})

      check(ServerOwnedCommodityOrders, %ServerOwnedCommodityOrders{
        orders: [order(), order(%{buy?: false, order_id: 7, item_id: 1})]
      })
    end
  end

  describe "auction house" do
    test "ServerAuctionSearchResults, empty and with a page" do
      check(ServerAuctionSearchResults, %ServerAuctionSearchResults{})

      check(ServerAuctionSearchResults, %ServerAuctionSearchResults{
        total: 61,
        page: 1,
        auctions: [auction(), auction(%{auction_id: 2, current_bid: 0, top_bidder_id: 0, buyout: 0})]
      })
    end

    test "ServerOwnedItemAuctions" do
      check(ServerOwnedItemAuctions, %ServerOwnedItemAuctions{})
      check(ServerOwnedItemAuctions, %ServerOwnedItemAuctions{auctions: [auction()]})
    end

    test "the results" do
      for result <- [:ok, :not_found, :bid_too_low, :own_item, :bid_too_high, :already_has_bid, :too_many_bids] do
        check(ServerAuctionPostResult, %ServerAuctionPostResult{result: result, auction: auction()})
        check(ServerAuctionBidResult, %ServerAuctionBidResult{result: result, auction: auction()})
        check(ServerAuctionCancelResult, %ServerAuctionCancelResult{result: result, auction: auction()})
      end
    end

    test "the notices" do
      for module <- [ServerAuctionBidPosted, ServerAuctionOutbid, ServerAuctionWon, ServerAuctionExpired] do
        check(module, struct(module, auction: auction()))
      end
    end

    test "an auction with item instance data the client reads (circuit, rune slots)" do
      check(ServerAuctionBidPosted, %ServerAuctionBidPosted{
        auction: auction(%{microchips: [1, 2, 3], random_circuit_data: 99, random_glyph_data: 7, threshold_data: 5, unknown: 3, core_item_id: 44})
      })
    end

    test "ServerMarketplaceStatus" do
      check(ServerMarketplaceStatus, %ServerMarketplaceStatus{})
      check(ServerMarketplaceStatus, %ServerMarketplaceStatus{auctions_disabled: true})
      check(ServerMarketplaceStatus, %ServerMarketplaceStatus{commodities_disabled: true, auctions_disabled: true})
    end
  end

  describe "the client decodes the values we send" do
    test "ServerCommodityInfoResults: item, counts, the three prices per side" do
      assert <<12_886::little-32, 120::little-32, 900::little-64, 880::little-64, 850::little-64,
               75::little-32, _pad::32, 1_000::little-64, 1_100::little-64, 1_300::little-64, _::binary>> =
               decoded(ServerCommodityInfoResults, %ServerCommodityInfoResults{
                 item_id: 12_886,
                 buy_count: 120,
                 buy_prices: [900, 880, 850],
                 sell_count: 75,
                 sell_prices: [1_000, 1_100, 1_300]
               })
    end

    test "ServerCommodityOrderResult: the order and the cost" do
      bytes = decoded(ServerCommodityOrderResult, %ServerCommodityOrderResult{result: :ok, order: order(), cost: 2_000})
      assert <<0, _::binary-size(7), _::binary>> = bytes
      # the order (id, item, quantity, prices) is in the decoded struct
      assert find64(bytes, 0x1122334455)
      assert find64(bytes, 12_345)
      assert find64(bytes, 37 * 12_345)
      assert find64(bytes, MarketplaceWire.filetime(@listed))
      assert find64(bytes, MarketplaceWire.filetime(@expires))
      assert find64(bytes, 2_000)
      assert find32(bytes, 12_886)
      assert find32(bytes, 37)
    end

    test "AuctionInfo: every field reaches the client's structure" do
      bytes = decoded(ServerAuctionOutbid, %ServerAuctionOutbid{auction: auction()})

      for value <- [0xAABBCCDD, 101, 5_000, 90_000, 6_500, 202, 604_000] do
        assert find64(bytes, value), "#{value} not found in the decoded auction"
      end

      assert find32(bytes, 33_333)
      assert find32(bytes, 4)
    end

    # The offsets the auction window reads them at (0x1406a1530), for the stats of the listed item: the power core,
    # the number of multipliers, the circuit, the slot types and the threshold data.
    test "AuctionInfo: a crafted item's circuit, power core and rune slots" do
      crafted = %{
        item_id: 81_698,
        random_circuit_data: 0x0100_0000_0022_2123,
        microchips: [0x3F88_0000, 0x3F80_0000, 0x3F80_0000, 0x3F80_0000, 0x3F80_0000],
        core_item_id: 82_657,
        random_glyph_data: 0x0D14,
        threshold_data: 5
      }

      assert <<_::binary-size(0x38), 81_698::little-32, 4::little-32, 82_657::little-32, 5::little-8, _::binary-size(3),
               _multipliers::little-64, 0x0100_0000_0022_2123::little-64, 0x0D14::little-32, _::binary-size(4), 5::little-64,
               _::binary>> = decoded(ServerAuctionOutbid, %ServerAuctionOutbid{auction: auction(crafted)})
    end

    test "ServerAuctionSearchResults: totals and page" do
      assert <<61::little-32, 1::little-32, _::binary>> =
               decoded(ServerAuctionSearchResults, %ServerAuctionSearchResults{total: 61, page: 1, auctions: [auction()]})
    end

    test "ServerMarketplaceStatus: the flags" do
      assert <<3::little-32, _::binary>> =
               decoded(ServerMarketplaceStatus, %ServerMarketplaceStatus{commodities_disabled: true, auctions_disabled: true})
    end
  end

  # The decoded structure holds each field at an aligned offset; look for the value.
  defp find64(bytes, value), do: :binary.match(bytes, <<value::little-64>>) != :nomatch
  defp find32(bytes, value), do: :binary.match(bytes, <<value::little-32>>) != :nomatch
end
