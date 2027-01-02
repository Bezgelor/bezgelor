defmodule BezgelorWorld.RandomStatsAwayAndBackTest do
  @moduledoc """
  An item with random stats has the same ones after every way out of the bags and back: the mail, the
  auction house, the guild bank, a vendor's buyback, a trade, and being worn. So has an item its maker
  chose the stats of, and none of them gets other rune slots by it.

  An item from before items had a number has none in its row: its number is the row's id. Each way out
  makes another row, so each of these tests fails if one of them forgets to store the number.
  """
  use BezgelorDb.DataCase

  import Ecto.Query, only: [from: 2]

  import BezgelorWorld.MailFixtures,
    only: [player: 1, player: 2, ctx: 1, credits: 1, bag_items: 1]

  alias BezgelorData.RandomStats
  alias BezgelorDb.{Guilds, ItemNumber, Repo, Trades}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Mail, as: DbMail
  alias BezgelorDb.Marketplace, as: DbMarketplace
  alias BezgelorDb.Schema.{GuildBankItem, InventoryItem, MailAttachment, MarketAuction}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P

  alias BezgelorProtocol.Packets.World.{
    NetworkItem,
    ServerAuctionSearchResults,
    ServerAuctionBidResult,
    ServerAuctionCancelResult,
    ServerAuctionPostResult
  }

  alias BezgelorWorld.Guild.{Bank, Manager, Permissions}
  alias BezgelorWorld.{Inventory, Mail, Marketplace, RandomStatTable, Runecrafting, Vendor}
  alias BezgelorWorld.ItemProperties
  alias BezgelorWorld.Mail.Rules
  alias BezgelorWorld.Mail.{Admin, Expiry}

  # Both bind when worn (Item2 bindFlags 16): a level 5 weapon with one random stat and one rune slot, and
  # level 35 armour with two of each.
  @weapon 50_873
  @armour 66_464

  # Supply Officer Mazzu
  @vendor 24_491

  @circuit %{
    "props" => [34, 32, 0, 0, 0],
    "mults" => [1.0625, 0.875],
    "apsp" => 40,
    "apsp_max" => 100,
    "core" => 13_940
  }

  @items [
    # players own these: made before items had a number
    from_before: {@weapon, %{}},
    from_before_with_two: {@armour, %{}},
    with_a_number: {@weapon, %{random_seed: 2_147_483_647}},
    crafted: {@weapon, %{circuit: @circuit}}
  ]

  setup do
    RandomStatTable.put()
    on_exit(fn -> Application.delete_env(:bezgelor_world, :marketplace_disabled) end)
    {:ok, a: player("Finder"), b: player("Friend")}
  end

  # -- the item, before and after ---------------------------------------------------------

  defp put_item(p, kind) do
    {item_id, state} = @items[kind]
    attrs = Map.put(state, :max_stack, 1)
    {:ok, [item]} = DbInventory.add_item(p.character.id, item_id, 1, attrs)
    Repo.get!(InventoryItem, item.id)
  end

  defp rolled(row), do: RandomStats.roll(row.item_id, ItemNumber.of(row))
  defp slots(row), do: Runecrafting.state(row, row.runes).slots

  # The Item structure the client is sent, but for its guid and its place.
  defp bytes(row) do
    item = Map.merge(NetworkItem.from_db(row), %{guid: 0, location: :inventory, bag_index: 0})

    PacketWriter.new()
    |> NetworkItem.write_item(item)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  # What is shown of the item while it is away: the stats' bytes, as in the bags.
  defp stats(row), do: NetworkItem.from_db(row).random_circuit_data

  defp assert_same(before, back, way) do
    assert rolled(before) != [], "#{way}: not an item with random stats"
    assert ItemNumber.of(back) == ItemNumber.of(before), "#{way}: another number"
    assert rolled(back) == rolled(before), "#{way}: rolled again"
    assert slots(back) == slots(before), "#{way}: other rune slots"
    assert back.circuit == before.circuit, "#{way}: other crafted stats"
    assert bytes(back) == bytes(before), "#{way}: the client is sent another item"

    assert ItemProperties.sum([back]) == ItemProperties.sum([before]),
           "#{way}: worth less or more"
  end

  # Every kind of item through `trip`, which gets the item as it is in player `a`'s bags and returns the
  # row it ends up as. The bags are empty again for the next one.
  defp each_item(a, way, trip) do
    for {kind, _} <- @items do
      before = put_item(a, kind)
      back = trip.(before)
      assert back.id != before.id or way in ["trade"], "#{way}: the test's item kept its row"
      assert_same(before, back, "#{way}, #{kind}")
      Repo.delete_all(from(i in InventoryItem, where: i.id == ^back.id))
      DbInventory.items_changed([back.character_id])
    end
  end

  defp only_item(p) do
    assert [row] = bag_items(p)
    row
  end

  # -- mail -------------------------------------------------------------------------------

  defp post(from, to, item, extra \\ %{}) do
    request = %{
      name: to.character.name,
      realm: "",
      subject: "Yours",
      message: "Here it is.",
      credits: 0,
      cash_on_delivery: 0,
      delivery_speed: 0,
      mailbox_unit_id: 1,
      item_guids: [item.id]
    }

    Mail.send_mail(ctx(from), Map.merge(request, extra))
    assert bag_items(from) == []
    inbox(to)
  end

  defp inbox(p) do
    assert [mail] = p.character.id |> DbMail.list_inbox() |> Enum.filter(&(&1.attachments != []))
    mail
  end

  defp take(p, mail) do
    Mail.take_attachment(ctx(p), %{mail_id: mail.id, index: 0, mailbox_unit_id: 1})
    only_item(p)
  end

  describe "the mail" do
    test "sent and taken; the letter shows what is attached", %{a: a, b: b} do
      each_item(a, "mail", fn item ->
        mail = post(a, b, item)
        assert %{attachments: [shown]} = Rules.to_wire(mail, DateTime.utc_now())
        assert shown.random_circuit_data == stats(item)
        take(b, mail)
      end)
    end

    test "sent and taken with take all", %{a: a, b: b} do
      each_item(a, "take all", fn item ->
        mail = post(a, b, item)
        Mail.take_all(ctx(b), %{mail_ids: [mail.id], mailbox_unit_id: 1})
        only_item(b)
      end)
    end

    test "cash on delivery, paid and taken", %{a: a, b: b} do
      each_item(a, "cash on delivery", fn item ->
        mail = post(a, b, item, %{cash_on_delivery: 500})
        Mail.pay_cod(ctx(b), %{mail_id: mail.id, mailbox_unit_id: 1})
        take(b, mail)
      end)
    end

    # (The log keeps no crafted stats, so a crafted item comes back plain, as before.)
    test "a mail a game master deleted and restores from the log", %{a: a} do
      for kind <- [:from_before, :from_before_with_two, :with_a_number] do
        item = put_item(a, kind)
        send = %{item_id: item.item_id, quantity: 1, random_seed: ItemNumber.of(item)}
        {:ok, mail} = Mail.send_system(a.character.id, subject: "Loot", items: [send])
        {:ok, _} = Admin.delete_mail(mail.id, a.account.id, "oops")
        log = DbMail.search_log(event: "admin_deleted")
        assert [%{id: log_id}] = Enum.filter(log, &(&1.mail_id == mail.id))

        assert {:ok, %{attachments: [back]}} = Admin.restore(log_id, a.account.id)
        assert ItemNumber.of(back) == ItemNumber.of(item), "another number: #{kind}"
        assert rolled(back) == rolled(item), "rolled again: #{kind}"
        assert rolled(back) != []
      end
    end

    test "returned by the recipient, and when it expires", %{a: a, b: b} do
      each_item(a, "returned", fn item ->
        mail = post(a, b, item)
        Mail.return_mail(ctx(b), %{mail_id: mail.id})
        take(a, inbox(a))
      end)

      each_item(a, "expired", fn item ->
        mail = post(a, b, item)

        Repo.update_all(from(m in BezgelorDb.Schema.Mail, where: m.id == ^mail.id),
          set: [expires_at: DateTime.add(DateTime.utc_now(), -5, :second)]
        )

        Expiry.sweep()
        take(a, inbox(a))
      end)
    end

    test "going round and round never rolls it again", %{a: a, b: b} do
      item = put_item(a, :from_before_with_two)

      back =
        Enum.reduce(1..6, item, fn _, row ->
          row = take(b, post(a, b, row))
          take(a, post(b, a, row))
        end)

      assert back.id != item.id
      assert back.random_seed == item.id
      assert_same(item, back, "six times there and back")
    end
  end

  # -- the auction house ------------------------------------------------------------------

  defp market(p) do
    %{
      character_id: p.character.id,
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _kind -> true end
    }
  end

  defp result(packets, module), do: Enum.find(packets, &match?(%^module{}, &1))

  defp list(p, item) do
    packets =
      Marketplace.post_auction(market(p), %{item_guid: item.id, min_bid: 100, buyout: 5_000})

    assert %{result: :ok, auction: auction} = result(packets, ServerAuctionPostResult)
    assert bag_items(p) == []
    auction
  end

  defp bid(p, item, auction, amount) do
    packets =
      Marketplace.bid(market(p), %{
        item_id: item.item_id,
        auction_id: auction.auction_id,
        amount: amount
      })

    assert %{result: :ok} = result(packets, ServerAuctionBidResult)
  end

  defp end_auction(auction) do
    Repo.update_all(from(a in MarketAuction, where: a.id == ^auction.auction_id),
      set: [expires_at: DateTime.add(DateTime.utc_now(), -5, :second)]
    )

    assert [_] = DbMarketplace.expire_auctions()
  end

  defp search(p, item, filters) do
    assert [%ServerAuctionSearchResults{auctions: auctions}] =
             Marketplace.search(market(p), %{
               family_id: 0,
               category_id: 0,
               type_id: 0,
               item_ids: [item.item_id],
               filters: filters,
               reverse?: false,
               sort: :min_bid,
               sort_property: 0,
               page: 0
             })

    auctions
  end

  describe "the auction house" do
    test "bought out; the list shows the item's stats", %{a: a, b: b} do
      each_item(a, "buyout", fn item ->
        auction = list(a, item)
        assert auction.random_circuit_data == stats(item)
        assert [%{random_circuit_data: found}] = search(b, item, [])
        assert found == stats(item)
        bid(b, item, auction, 5_000)
        take(b, inbox(b))
      end)
    end

    test "won by the last bid, and not sold", %{a: a, b: b} do
      each_item(a, "won", fn item ->
        auction = list(a, item)
        bid(b, item, auction, 200)
        end_auction(auction)
        take(b, inbox(b))
      end)

      each_item(a, "not sold", fn item ->
        end_auction(list(a, item))
        take(a, inbox(a))
      end)
    end

    test "cancelled", %{a: a} do
      each_item(a, "cancelled", fn item ->
        auction = list(a, item)

        packets =
          Marketplace.cancel_auction(market(a), %{
            item_id: item.item_id,
            auction_id: auction.auction_id
          })

        assert %{result: :ok} = result(packets, ServerAuctionCancelResult)
        take(a, inbox(a))
      end)
    end

    test "an item is found by the stat it rolled, and by no other", %{a: a, b: b} do
      item = put_item(a, :from_before)
      [{_slot, _place, stat}] = rolled(item)
      value = ItemProperties.sum([item])[stat]
      auction = list(a, item)
      found = fn filter -> b |> search(item, [filter]) |> Enum.map(& &1.auction_id) end

      # critical hit, critical severity, strikethrough: the three it could have
      for property <- [34, 47, 32] do
        expected = if property == stat, do: [auction.auction_id], else: []
        assert found.({:property_min, property, 0.001}) == expected, "property #{property}"
      end

      assert found.({:property_min, stat, value + 1.0}) == []
      assert found.({:property_max, stat, value + 1.0}) == [auction.auction_id]
    end
  end

  # -- the guild bank ---------------------------------------------------------------------

  describe "the guild bank" do
    setup do
      Manager.reload()
      leader = player("Keeper", faction_id: 166, level: 20, credits: 1_000_000)

      {:ok, guild} =
        Guilds.create(%{
          type: 1,
          name: "Keepers",
          leader_id: leader.character.id,
          ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
          data: %{}
        })

      # the perks of two bank tabs
      now = DateTime.utc_now()

      {:ok, _} =
        Guilds.apply_ops(for perk <- [36, 3], do: {:perk, guild.id, perk, %{unlocked_at: now}})

      {:ok, gid: guild.id, leader: leader}
    end

    defp bank(leader), do: Map.take(ctx(leader), [:character_id, :character_name])

    test "deposited, moved, swapped and withdrawn; the tab shows the item", %{gid: gid, leader: l} do
      ctx = bank(l)

      each_item(l, "guild bank", fn item ->
        Bank.deposit(ctx, gid, %{tab: 0, slot: 0, inventory_guid: item.id, count: 0})
        assert bag_items(l) == []

        # to a free place, and to another tab against another item, which stays what it is
        {:ok, other} =
          Guilds.insert_bank_item(%{
            guild_id: gid,
            tab: 1,
            slot: 3,
            item_id: @weapon,
            quantity: 1,
            max_stack: 1
          })

        Bank.move(ctx, gid, %{from: {0, 0}, to: {0, 7}, count: 0})
        Bank.move(ctx, gid, %{from: {0, 7}, to: {1, 3}, count: 0})
        assert [%{slot: 7} = swapped] = Guilds.bank_items(gid, 0)
        assert rolled(swapped) == rolled(other)

        assert [%P.BankTabInventory{items: [shown]}] = Bank.open_tab(ctx, gid, 101)
        assert shown.random_circuit_data == stats(item)

        Bank.withdraw(ctx, gid, %{tab: 1, slot: 3, count: 0})
        Repo.delete!(other)
        only_item(l)
      end)
    end

    test "an item that was in there before comes out with the number it had there", %{
      gid: gid,
      leader: l
    } do
      item = put_item(l, :from_before)
      Bank.deposit(bank(l), gid, %{tab: 0, slot: 0, inventory_guid: item.id, count: 0})

      Repo.update_all(from(i in GuildBankItem, where: i.guild_id == ^gid),
        set: [random_seed: nil]
      )

      [there] = Guilds.bank_items(gid, 0)
      [%P.BankTabInventory{items: [shown]}] = Bank.open_tab(bank(l), gid, 100)

      Bank.withdraw(bank(l), gid, %{tab: 0, slot: 0, count: 0})
      back = only_item(l)
      assert back.random_seed == there.id
      assert stats(back) == shown.random_circuit_data
    end
  end

  # -- items that were away when they had no number yet -------------------------------------

  test "a mail that was under way before brings what it shows", %{a: a, b: b} do
    mail = post(a, b, put_item(a, :from_before))
    # as it was stored then
    Repo.update_all(from(x in MailAttachment, where: x.mail_id == ^mail.id),
      set: [random_seed: nil]
    )

    mail = inbox(b)
    assert %{attachments: [shown]} = Rules.to_wire(mail, DateTime.utc_now())
    back = take(b, mail)
    assert back.random_seed == hd(mail.attachments).id
    assert stats(back) == shown.random_circuit_data
  end

  test "an auction that was open before brings what it shows", %{a: a, b: b} do
    item = put_item(a, :from_before)
    auction = list(a, item)

    Repo.update_all(from(x in MarketAuction, where: x.id == ^auction.auction_id),
      set: [random_seed: nil]
    )

    assert [%{random_circuit_data: shown}] = search(b, item, [])
    bid(b, item, auction, 5_000)
    back = take(b, inbox(b))
    assert back.random_seed == auction.auction_id
    assert stats(back) == shown
  end

  # -- the vendor, a trade, and the character itself ----------------------------------------

  test "sold to a vendor and bought back; the list shows the item", %{a: a} do
    {:ok, _} = Vendor.open(@vendor, 77)
    cid = a.character.id

    each_item(a, "buyback", fn item ->
      {:ok, model, _currency, [%{item: entry}]} =
        cid |> Inventory.load() |> Vendor.sell(%{location: 1, bag_index: item.slot}, 1)

      {:ok, _} = Inventory.commit(model)
      assert bag_items(a) == []

      shown = entry.stored |> Map.put(:item_id, entry.item_id) |> NetworkItem.state_fields()
      assert shown.random_circuit_data == stats(item)

      {:ok, model, _currency, _packets} =
        cid |> Inventory.load() |> Vendor.buyback(%{1 => credits(a)}, entry.unique_id)

      {:ok, _} = Inventory.commit(model)
      only_item(a)
    end)
  end

  test "a trade hands over the same item", %{a: a, b: b} do
    each_item(a, "trade", fn item ->
      {:ok, _} =
        Trades.execute(
          %{character_id: a.character.id, item_ids: [item.id], credits: 0},
          %{character_id: b.character.id, item_ids: [], credits: 0}
        )

      only_item(b)
    end)
  end

  test "moving it, wearing it and putting it into the bank leave it alone", %{a: a} do
    item = put_item(a, :from_before)

    for {container, slot} <- [{:bag, 9}, {:equipped, 16}, {:bank, 3}, {:bag, 2}] do
      {:ok, moved} =
        InventoryItem |> Repo.get!(item.id) |> DbInventory.move_item(container, 0, slot)

      assert moved.random_seed == nil
      assert_same(item, moved, "moved to #{container} #{slot}")
    end
  end
end
