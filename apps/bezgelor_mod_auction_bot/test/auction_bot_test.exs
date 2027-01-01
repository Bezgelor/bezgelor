defmodule BezgelorMod.AuctionBotTest do
  use ExUnit.Case, async: false

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.MarketListed
  alias Bezgelor.Module.Api
  alias BezgelorMod.AuctionBot, as: Mod
  alias BezgelorMod.AuctionBot.Seller

  # The backend records what the bot asks of the game, as messages to the test.
  defmodule Backend do
    @moduledoc false
    def character(_ctx, name), do: {:ok, %{id: 900, name: name}}
    def item_value(_ctx, 1), do: 100
    def item_value(_ctx, _), do: 0

    def open_quantity(_ctx, _who, item_id),
      do: :persistent_term.get({__MODULE__, :open, item_id}, 0)

    def mint(kind, spec, _ctx), do: tell({:mint, kind, spec})
    def place_order(_ctx, _who, order), do: tell({:order, order})
    def post_auction(_ctx, _who, listing), do: tell({:auction, listing})
    def buy(_ctx, _who, listing), do: tell({:buy, listing})
    def bid(_ctx, _who, bid), do: tell({:bid, bid})

    defp tell({:mint, _, _} = message) do
      send(:persistent_term.get({__MODULE__, :test}), message)
      :ok
    end

    defp tell(message) do
      send(:persistent_term.get({__MODULE__, :test}), message)
      {:ok, %{}}
    end
  end

  setup do
    previous = Api.backend()
    Api.put_backend(Backend)
    :persistent_term.put({Backend, :test}, self())

    on_exit(fn ->
      Api.put_backend(previous)
      Hooks.put_settings(:auction_bot, %{})
      :persistent_term.erase({Backend, :open, 1})
    end)

    :ok
  end

  defp put_settings(overrides) do
    defaults = Bezgelor.Module.Settings.defaults(Mod.settings())
    Hooks.put_settings(:auction_bot, Map.merge(defaults, Map.new(overrides)))
  end

  defp listed(overrides),
    do:
      struct!(
        MarketListed,
        [kind: :auction, item_id: 1, character_id: 5, quantity: 1, price: 0] ++ overrides
      )

  defp event(listing, state \\ %{}), do: Mod.handle_event(:market_listed, listing, state)

  test "it listens to market_listed only" do
    assert Mod.hooks() == [event: [:market_listed]]
  end

  describe "the buyer" do
    test "off by default: nothing happens" do
      put_settings(%{})
      assert {:ok, _} = event(listed(buyout: 10, auction_id: 7))
      refute_received _
    end

    test "buys an auction whose unit price is within what a fair buyer pays, minting the credits first" do
      put_settings(buyer: "fair")
      assert {:ok, %{who: %{id: 900}}} = event(listed(buyout: 120, auction_id: 7))
      assert_received {:mint, :credits, %{character_id: 900, amount: 120}}
      assert_received {:buy, %{auction_id: 7, buyout: 120}}
    end

    test "leaves an auction above the limit, and one with no buyout" do
      put_settings(buyer: "fair")
      event(listed(buyout: 121, auction_id: 7))
      event(listed(buyout: 0, auction_id: 8))
      refute_received _
    end

    test "a stingy buyer pays 60% of the fair price, per unit of a stack" do
      put_settings(buyer: "stingy")
      event(listed(buyout: 73 * 5, quantity: 5, auction_id: 7))
      refute_received _
      event(listed(buyout: 72 * 5, quantity: 5, auction_id: 8))
      assert_received {:buy, %{auction_id: 8}}
    end

    test "never buys what it listed itself" do
      put_settings(buyer: "fair")
      event(listed(buyout: 10, auction_id: 7, character_id: 900))
      refute_received _
    end

    test "an item with no value is not bought" do
      put_settings(buyer: "fair")
      event(listed(item_id: 2, buyout: 1, auction_id: 7))
      refute_received _
    end

    test "buys a commodity sell order in full at its price, and ignores a buy order" do
      put_settings(buyer: "fair")
      event(listed(kind: :order, side: :sell, price: 100, quantity: 10, order_id: 3))
      assert_received {:mint, :credits, %{amount: 1_000}}
      assert_received {:order, %{side: :buy, item_id: 1, count: 10, price: 100}}
      event(listed(kind: :order, side: :buy, price: 100, quantity: 10, order_id: 4))
      refute_received _
    end

    test "a market the settings leave out is not bought from" do
      put_settings(buyer: "fair", markets: "commodity")
      event(listed(buyout: 100, auction_id: 7))
      refute_received _
    end

    test "a commodity order is not bought when the settings leave the commodity exchange out" do
      put_settings(buyer: "fair", markets: "auction")
      event(listed(kind: :order, side: :sell, price: 100, quantity: 10, order_id: 3))
      refute_received _
    end
  end

  describe "the seller" do
    test "tops the book up to the target, at the item's value times the multiplier" do
      put_settings(commodities: "1:50", price_multiplier: 1.5)
      :persistent_term.put({Backend, :open, 1}, 20)
      state = Seller.cycle(Hooks.settings(:auction_bot), %{who: nil})
      assert %{who: %{id: 900}} = state
      assert_received {:order, %{side: :sell, item_id: 1, count: 30, price: 150}}
    end

    test "sells nothing when the book is full, the item has no value, or the list is empty" do
      put_settings(commodities: "1:50,2:50")
      :persistent_term.put({Backend, :open, 1}, 50)
      Seller.cycle(Hooks.settings(:auction_bot), %{who: nil})
      refute_received {:order, _}

      put_settings(commodities: "")
      Seller.cycle(Hooks.settings(:auction_bot), %{who: nil})
      refute_received {:order, _}
    end

    test "serves the commodity exchange only when the settings list it" do
      put_settings(commodities: "1:50", markets: "auction")
      Seller.cycle(Hooks.settings(:auction_bot), %{who: nil})
      refute_received {:order, _}
    end

    test "a cycle lists at most listings_per_cycle commodities" do
      put_settings(commodities: "1:5,1:6,1:7", listings_per_cycle: 2)
      Seller.cycle(Hooks.settings(:auction_bot), %{who: nil})
      assert_received {:order, %{count: 5}}
      assert_received {:order, %{count: 6}}
      refute_received {:order, %{count: 7}}
    end
  end
end
