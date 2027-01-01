defmodule BezgelorWorld.VendorRepeatTest do
  @moduledoc """
  A right or a double click on a good without a price in the client's own row makes the vendor window buy it twice
  (`BezgelorWorld.Vendor.repeated?/1`): the player pays for one. The Grimgourds of Peddler Cal, whose shop is open at
  Shade's Eve, are such goods.
  """
  # Not async: turns the holiday on.
  use BezgelorDb.DataCase

  alias BezgelorDb.Inventory
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.{LiveEvents, Vendor}

  @peddler_cal 68_080
  @grimgourd 83_698
  @other_grimgourd 83_699
  @shade_silver 6

  setup do
    before = LiveEvents.overrides()
    on_exit(fn -> Application.put_env(:bezgelor_world, :live_event_overrides, before) end)
    LiveEvents.override("shades_eve", :on)
    Vendor.reset_session()
    {_account, character} = account_with_character()
    {:ok, _} = Inventory.modify_currency(character.id, :shade_silver, 10_000)
    {:ok, %{items: items}} = Vendor.open(@peddler_cal, nil)

    state = %{
      session_data: %{
        character_id: character.id,
        character_name: character.name,
        character: character
      }
    }

    {:ok, state: state, items: items, character: character}
  end

  test "one click's two messages buy one, whatever quantity the second one has", ctx do
    price = price(@grimgourd)
    assert Vendor.unpriced_in_client?(@grimgourd)

    buy(ctx, @grimgourd, 2)
    buy(ctx, @grimgourd, 1)
    assert {2, spent} = bought(ctx, @grimgourd)
    assert spent == 2 * price

    # A second click, with its own repeat: one more.
    buy(ctx, @grimgourd, 1)
    buy(ctx, @grimgourd, 1)
    assert {3, _} = bought(ctx, @grimgourd)
  end

  test "a later click and another good are purchases of their own", ctx do
    buy(ctx, @grimgourd, 1)
    buy(ctx, @other_grimgourd, 1)
    assert {1, _} = bought(ctx, @grimgourd)
    assert {1, _} = bought(ctx, @other_grimgourd)

    Process.sleep(150)
    buy(ctx, @other_grimgourd, 1)
    assert {2, _} = bought(ctx, @other_grimgourd)
  end

  test "a good the client has a price for is bought as often as it is asked for", ctx do
    %{item_id: priced} =
      Enum.find(ctx.items, fn %{item_id: id} ->
        not Vendor.unpriced_in_client?(id) and
          match?([{@shade_silver, _}, _], Vendor.buy_price(id))
      end)

    buy(ctx, priced, 1)
    buy(ctx, priced, 1)
    assert {2, _} = bought(ctx, priced)
  end

  defp buy(%{state: state, items: items}, item_id, count) do
    %{index: index} = Enum.find(items, &(&1.item_id == item_id))
    VendorPurchaseHandler.handle(<<index::little-32, count::little-32>>, state)
  end

  # How many the character has, and the Shade Silver that is gone.
  defp bought(%{character: character}, item_id) do
    count =
      for(i <- Inventory.get_items(character.id), i.item_id == item_id, do: i.quantity)
      |> Enum.sum()

    {count, 10_000 - Inventory.get_currency(character.id, :shade_silver)}
  end

  defp price(item_id) do
    [{@shade_silver, amount}, _] = Vendor.buy_price(item_id)
    amount
  end
end
