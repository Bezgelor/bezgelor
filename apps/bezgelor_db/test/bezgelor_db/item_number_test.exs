defmodule BezgelorDb.ItemNumberTest do
  use ExUnit.Case, async: true

  alias BezgelorDb.ItemNumber
  alias BezgelorDb.Schema.MarketAuction

  @moduletag :no_client_data

  test "an item's number is the stored one, else the id of its row" do
    assert ItemNumber.of(%{id: 5, random_seed: 0}) == 0
    assert ItemNumber.of(%{id: 5, random_seed: nil}) == 5
    assert ItemNumber.of(%{id: 5}) == 5
    # `random_seed` holds four bytes
    assert ItemNumber.of(%{id: ItemNumber.seeds() + 5}) == 5
    assert ItemNumber.of(%{item_id: 1}) == nil
    # an item that is not stored yet
    assert ItemNumber.of(%{id: {:new, 1}}) == nil
  end

  test "another row of an item that does not stack stores its number, from copy to copy" do
    assert ItemNumber.kept(%{id: 5, max_stack: 1, random_seed: 77}) == 77
    assert ItemNumber.kept(%{id: 5, max_stack: 1, random_seed: 0}) == 0
    number = ItemNumber.kept(%{id: 5, max_stack: 1, random_seed: nil})
    assert number == 5
    assert ItemNumber.kept(%{id: 6, max_stack: 1, random_seed: number}) == 5
  end

  test "a stack has none: it would no longer stack" do
    assert ItemNumber.kept(%{id: 5, max_stack: 20, random_seed: nil}) == nil
    assert ItemNumber.kept(%{id: 5, max_stack: 20}) == nil
  end

  test "an auction hands its item on with its number, also one listed without" do
    auction = %MarketAuction{id: 9, item_id: 1, max_stack: 1, random_seed: 4}
    assert MarketAuction.attachment(auction).random_seed == 4
    assert MarketAuction.attachment(%{auction | random_seed: nil}).random_seed == 9

    assert MarketAuction.attachment(%{auction | random_seed: nil, max_stack: 20}).random_seed ==
             nil
  end
end
