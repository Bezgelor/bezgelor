defmodule BezgelorMod.AuctionBot.PricingTest do
  use ExUnit.Case, async: true

  alias BezgelorMod.AuctionBot.Pricing

  test "parse_stock reads item:count entries and leaves out the rest" do
    assert Pricing.parse_stock("15891:100, 15892:50") == [{15891, 100}, {15892, 50}]
    assert Pricing.parse_stock("") == []
    assert Pricing.parse_stock("x:1,5:y,7,8:0,-1:5,9:2:3, 3:4") == [{3, 4}]
  end

  test "price is the value times the multiplier, at least one copper" do
    assert Pricing.price(100, 1.2) == 120
    assert Pricing.price(0, 1.2) == 1
    assert Pricing.price(1, 0.1) == 1
  end

  test "the buyer pays a share of the fair price by temperament, and nothing when off or unknown" do
    assert Pricing.buyer_limit("fair", 100, 1.2) == 120
    assert Pricing.buyer_limit("stingy", 100, 1.2) == 72
    assert Pricing.buyer_limit("off", 100, 1.2) == 0
    assert Pricing.buyer_limit("generous", 100, 1.2) == 0
  end

  test "markets lists the known ones" do
    assert Pricing.markets("commodity, auction") == [:commodity, :auction]
    assert Pricing.markets("auction,bazaar") == [:auction]
    assert Pricing.markets("") == []
  end
end
