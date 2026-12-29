defmodule BezgelorWorld.WriteBehind.ChangedMeanwhileTest do
  @moduledoc """
  What a player asks for is planned from the bags as they are read. When something else changes them before the plan is
  written, the write is refused (`BezgelorDb.Inventory.write_changes/2`): the player gets an answer, and nothing is
  lost. With real commits, on two connections.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{AccountItems, Characters, Inventory, Mail, Repo, WriteBehind}
  alias BezgelorDb.Schema.{InventoryItem, MarketAuction, MarketOrder}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerAuctionPostResult, ServerCommodityOrderResult, ServerItemAdd}
  alias BezgelorWorld.{ItemUse, Marketplace, RealCommits, Social}
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Handler.ClientChatHandler

  @moduletag :database
  @moduletag :capture_log
  @moduletag timeout: 120_000

  # Iron Chunk, a commodity.
  @iron 81_821
  # What `/c item fill` puts in the bags.
  @filler 81_889
  @weapon 50_873
  # A stack of these is used one at a time.
  @amp_power_upgrade 41_261

  setup do
    :ok = RealCommits.setup(gm_commands_for_all: true)
    {:ok, c: RealCommits.player(gold: 100_000)}
  end

  defp put(c, slots, item_id, attrs \\ %{}) do
    {:ok, items} =
      Inventory.apply_changes(
        for slot <- slots,
            do: {:insert, Map.merge(%{character_id: c.id, item_id: item_id, slot: slot, quantity: 1}, attrs)}
      )

    items
  end

  defp rows(c, item_id), do: from(i in InventoryItem, where: i.character_id == ^c.id and i.item_id == ^item_id)

  test "a sell order for more than is left of the stack is answered, and takes nothing", %{c: c} do
    put(c, [0], @iron, %{quantity: 50, max_stack: 250})

    order = %{
      order_id: 0,
      item_id: @iron,
      quantity: 20,
      price_per_unit: 1_000,
      price: 20_000,
      buy?: false,
      force_immediate?: false,
      listed_at: 0,
      expires_at: 0
    }

    ctx = %{character_id: c.id, character_name: c.name, account_id: c.account_id, access?: fn _ -> true end}

    packets =
      RealCommits.while_uncommitted(
        fn -> {1, _} = Repo.update_all(rows(c, @iron), set: [quantity: 5]) end,
        fn -> Marketplace.place_order(ctx, order) end
      )

    assert [%ServerCommodityOrderResult{result: :db_failure} = answer] = packets
    assert {:ok, _} = ServerCommodityOrderResult.write(answer, PacketWriter.new())
    assert [%{quantity: 5}] = Repo.all(rows(c, @iron))
    assert Repo.all(from(o in MarketOrder, where: o.character_id == ^c.id)) == []
    assert Inventory.get_currency(c.id, :gold) == 100_000
  end

  test "an item that is no longer as it was listed is not taken", %{c: c} do
    ctx = %{character_id: c.id, character_name: c.name, account_id: c.account_id, access?: fn _ -> true end}

    for {change, slot} <- Enum.with_index(charges: 3, durability: 40, enchant_id: 7, quantity: 2) do
      put(c, [slot], @weapon, %{max_stack: 5})
      item = Repo.one!(from(i in rows(c, @weapon), where: i.slot == ^slot))
      row = from(i in InventoryItem, where: i.id == ^item.id)

      packets =
        RealCommits.while_uncommitted(
          fn -> {1, _} = Repo.update_all(row, set: [change]) end,
          fn -> Marketplace.post_auction(ctx, %{item_guid: item.id, min_bid: 500, buyout: 0}) end
        )

      assert [%ServerAuctionPostResult{result: :item_bad_id} = answer] = packets
      assert {:ok, _} = ServerAuctionPostResult.write(answer, PacketWriter.new())
      {field, value} = change
      assert %{^field => value} == row |> Repo.one!() |> Map.take([field])
    end

    assert Repo.all(from(a in MarketAuction, where: a.seller_id == ^c.id)) == []
    assert Inventory.get_currency(c.id, :gold) == 100_000
  end

  test "clear-filler says so when the filler is gone", %{c: c} do
    put(c, [0, 1], @filler)

    assert {[{:server_chat, said}], _state} =
             RealCommits.while_uncommitted(
               fn -> {2, _} = Repo.delete_all(rows(c, @filler)) end,
               fn ->
                 ClientChatHandler.command("item clear-filler", %{session_data: %{character_id: c.id}})
               end
             )

    text = "Your bags changed in the meantime. Nothing was done. Please try again."
    assert said == Social.encode(ServerChat.system(text))
  end

  test "an account item stays where it is when the bags fill up while it is taken", %{c: c} do
    # AccountItem 27 grants an Item2.
    {:ok, %{item2Id: item_id}} = BezgelorData.Store.get_account_item(27)
    {:ok, row} = AccountItems.add(c.account_id, 27)
    ctx = %{account_id: c.account_id, character_id: c.id, character: c}

    # The bags are looked at before the account item is taken, which waits for its row. Its removal is undone with
    # the item that finds no place.
    {packets, effects} =
      RealCommits.while_uncommitted(
        fn -> Repo.query!("SELECT 1 FROM account_items WHERE id = $1 FOR UPDATE", [row.id]) end,
        fn -> Items.take(ctx, row.id) end,
        fn -> put(c, 0..15, @filler) end
      )

    assert [_refusal] = packets
    refute Enum.any?(packets, &is_struct(&1, ServerItemAdd))
    assert effects == []
    assert [%{account_item_id: 27}] = AccountItems.list(c.account_id)
    assert Repo.all(rows(c, item_id)) == []
    assert Mail.list_inbox(c.id) == []
  end

  # The write needs the character's row, which the item use has locked by then.
  test "an item use whose effect flushes does not wait for a write queued meanwhile", %{c: c} do
    put(c, [0], @amp_power_upgrade, %{quantity: 2, max_stack: 99})
    [item] = Repo.all(rows(c, @amp_power_upgrade))

    gain = fn ->
      with :ok <- Characters.lock_for_write(c.id), do: Inventory.modify_currency(c.id, :gold, 5)
    end

    effect = fn ->
      :ok = WriteBehind.enqueue(c.id, :currency, gain)
      WriteBehind.flush(c.id, [:currency])
    end

    assert {:ok, {_packets, _deltas, nil}} = ItemUse.consume_with(%{character_id: c.id, guid: item.id}, effect)
    assert [%{quantity: 1}] = Repo.all(rows(c, @amp_power_upgrade))
    assert :ok = WriteBehind.flush(c.id)
    assert Inventory.get_currency(c.id, :gold) == 100_005
  end
end
