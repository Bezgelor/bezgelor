defmodule BezgelorWorld.WriteBehind.NoDuplicateTest do
  @moduledoc """
  The no-duplicate rule of write-behind (bez-jio): loot and credit gains are
  queued on the character's writer (`BezgelorDb.WriteBehind`) and reach the
  database later, so anything that moves value between characters or out of
  the game (a trade, mail, the auction house and the commodity exchange,
  vendors, salvage, crafting, plug payments, quest turn-ins, the guild bank and
  the guild registration fee) flushes the characters' queues before its own
  synchronous transaction. A crash of the node can then roll a player back (it
  loses what was still queued) but never leave an item or credits both with
  the giver and at the destination.

  Each test queues the value behind a slow write, so it exists only in the
  queue and the overlay when the path starts, runs the path on exactly that
  value, simulates a hard crash (`BezgelorDb.WriteBehind.Tables.forget/1`
  drops every queued job and overlay, as a killed node would) and checks the
  database: the value is in exactly one place. A flush inside the path's
  transaction (logged as "inside a transaction") must not happen: it waits for
  a writer that needs the rows the transaction holds. So that such a wait has
  something to wait for, a confirmed write that needs the character's row is
  queued as each transaction of the path opens (`no_flush_in_transaction/1`):
  another hand-in does the same in the game.

  The sandbox is one connection shared by every process, and a writer's job
  holds it while it runs: a job that just sleeps would make the loot's own
  queries and the path's first reads wait for it, and the writer would write
  the loot before the path's transaction opened. So while the slow write and
  the loot are queued the writer is suspended (`:sys.suspend/1`, a writer still
  busy elsewhere), and it resumes 300 ms after the loot is queued: the path
  starts with the loot queued behind the slow write.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 1, player: 2, credits: 1, bag_items: 1]
  import ExUnit.CaptureLog, only: [with_log: 2]

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Marketplace, as: MarketDb
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.{Characters, Guilds, Quests, Repo, WriteBehind}
  alias BezgelorDb.WriteBehind.Tables
  alias BezgelorProtocol.PacketWriter

  alias BezgelorWorld.{
    Crafting,
    Inventory,
    Mail,
    Marketplace,
    MailFixtures,
    Runecrafting,
    SupplySatchel,
    Tradeskills
  }

  alias BezgelorWorld.Crafting.Salvage
  alias BezgelorWorld.Guild.Bank
  alias BezgelorWorld.Guild.Manager, as: GuildManager
  alias BezgelorWorld.Guild.Permissions
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.SocialCase
  alias BezgelorWorld.Trade.Server, as: TradeServer
  alias BezgelorWorld.SupplySatchel.Moves
  alias BezgelorWorld.Zone.{PlayerPaths, PlayerQuests}

  alias BezgelorProtocol.Packets.World.{
    ServerAuctionBidResult,
    ServerAuctionPostResult,
    ServerCommodityOrderResult,
    ServerItemDelete,
    ServerMailResult,
    ServerP2PTradeInvite,
    ServerP2PTradeUpdateItem,
    ServerP2PTradeUpdateMoney
  }

  @moduletag :database

  # How long the slow write ahead of the loot takes (and the writer stays busy).
  @slow_ms 300

  # Item 175 does not stack; 50873 is a level 5 weapon; 15891 a commodity (stacks to 99);
  # 13179 Mazzu's first vendor item (525 credits, sells for 78); 5465 a salvageable
  # greatsword; 6066 stacks to 6; Technologist 2958: 2 Omni-Plasm (satchel) + 5 Yellowbell
  # -> 5 Yellowbell Serum. The items mailed, listed or banked carry no bind-on-pickup bit
  # (Item2 bind_flags 0x08): mail, the auction house and the guild bank refuse soulbound items.
  @single 175
  @weapon 50_873
  @commodity 15_891
  @vendor_item 13_179
  @sword 5465
  @guild_stack 6_066
  @omni_plasm 14_781
  @yellowbell 14_426
  @serum 14_978
  # Iron Chunk (TradeskillMaterial 165); a breastplate with rune slots and a Fire rune.
  @iron 81_821
  @iron_material 165
  @gear 1219
  @fire_rune 78_240
  # Cooking 1098: 2 Shellark Meat and 2 Stoutroot.
  @cooking 2
  @meal [{14_266, 4}, {15_482, 4}]

  setup tags do
    if tags[:social],
      do: SocialCase.start_db(),
      else: BezgelorDb.DataCase.checkout_sandbox(tags)

    :ok
  end

  # -- queueing behind a slow write, the crash --------------------------------------------

  # Run `loot` (it queues an item or credits for `cid`) behind a slow write: both
  # stay queued until the writer resumes, @slow_ms after the loot is queued.
  defp behind_slow_write(cid, loot) do
    Process.put(:looters, [cid | Process.get(:looters, [])])
    writer = writer(cid)
    :ok = :sys.suspend(writer)

    try do
      :ok =
        WriteBehind.enqueue(
          cid,
          :character,
          fn ->
            Process.sleep(@slow_ms)
            :ok
          end,
          what: "slow write"
        )

      result = loot.()
      assert WriteBehind.pending(cid) >= 2, "the loot is not queued behind the slow write"
      result
    after
      spawn(fn ->
        Process.sleep(@slow_ms)

        try do
          :sys.resume(writer)
        catch
          :exit, _ -> :ok
        end
      end)
    end
  end

  # The character's writer (started with a job that does nothing).
  defp writer(cid) do
    :ok = WriteBehind.enqueue(cid, :character, fn -> :ok end, what: "start the writer")
    :ok = WriteBehind.flush(cid)
    [{pid, _}] = Registry.lookup(WriteBehind.registry(), cid)
    pid
  end

  # Loot a new stack, written behind; its guid.
  defp loot_item(cid, item_id, count \\ 1) do
    {:ok, model} = Inventory.create(Inventory.load(cid), item_id, count, :loot)
    {:ok, [%{guid: guid}]} = Inventory.commit(model, write_behind: true, emit: false)
    guid
  end

  defp loot_credits(cid, amount) do
    {:ok, _total} = DbInventory.add_currency_behind(cid, :gold, amount)
    :ok
  end

  # Run the path; nothing flushes a queue inside its transaction, with a confirmed write of each looter
  # (`behind_slow_write/2`) queued the moment one opens.
  defp no_flush_in_transaction(fun) do
    test = self()
    ref = make_ref()
    looters = Process.get(:looters, [])

    queue = fn _event, _measurements, %{query: query}, _config ->
      if query == "begin" and not WriteBehind.writer?() do
        for cid <- looters, do: confirm_with_the_row(cid)
        send(test, {ref, :queued})
      end
    end

    :ok = :telemetry.attach(ref, [:bezgelor_db, :repo, :query], queue, nil)

    try do
      {result, log} = with_log([level: :warning], fun)
      refute log =~ "inside a transaction", log
      assert_received {^ref, :queued}, "no transaction of the path was seen"
      result
    after
      :telemetry.detach(ref)
    end
  end

  defp confirm_with_the_row(cid) do
    work = fn -> {BezgelorDb.Tradeskills.lock_character!(cid), nil} end
    :ok = WriteBehind.confirm(cid, "a hand-in", work, fn _written -> :ok end)
  end

  # A hard crash of the node: every queued write and overlay of these characters is gone.
  defp crash!(cids), do: Enum.each(cids, &Tables.forget/1)

  defp cid(p), do: p.character.id

  defp rows(cid), do: DbInventory.get_items(cid)

  defp count(cid, item_id),
    do:
      cid
      |> rows()
      |> Enum.filter(&(&1.item_id == item_id))
      |> Enum.map(& &1.quantity)
      |> Enum.sum()

  defp find(packets, module), do: Enum.find(packets, &match?(%^module{}, &1))

  # -- trade ------------------------------------------------------------------------------

  describe "a trade" do
    @guid_a 0x2000_00A1
    @guid_b 0x2000_00B2

    setup do
      a = player("Tradera", credits: 0)
      b = player("Traderb", credits: 0)
      test = self()

      conns =
        for _ <- 1..2 do
          {:ok, conn} = Agent.start_link(fn -> nil end)
          Process.unlink(conn)
          on_exit(fn -> Process.exit(conn, :kill) end)
          conn
        end

      [a_conn, b_conn] = conns

      probe = fn p, conn, position ->
        %{
          character_id: cid(p),
          name: p.character.name,
          faction: p.character.faction_id,
          level: 3,
          position: position,
          alive?: true,
          in_combat?: false,
          connection: conn
        }
      end

      {:ok, zone} =
        Agent.start_link(fn ->
          %{
            @guid_a => probe.(a, a_conn, {0.0, 0.0, 0.0}),
            @guid_b => probe.(b, b_conn, {3.0, 0.0, 0.0})
          }
        end)

      Events.subscribe([:trade_started, :trade_completed, :trade_refused])

      {:ok,
       a: a,
       b: b,
       a_conn: a_conn,
       zone: zone,
       deliver: fn pid, packet -> send(test, {:to, pid, packet}) end}
    end

    test "a looted item and looted credits change hands once, with loot queued on both sides at the commit",
         %{a: a, b: b} = t do
      {ca, cb} = {cid(a), cid(b)}
      item = tradable_item_id()
      guid = behind_slow_write(ca, fn -> loot_credits(ca, 500) && loot_item(ca, item) end)

      {:ok, pid} =
        TradeServer.start_link(%{
          trade_id: System.unique_integer([:positive]),
          initiator: %{
            character_id: ca,
            guid: @guid_a,
            name: a.character.name,
            connection: t.a_conn
          },
          target_guid: @guid_b,
          world: {1, 1},
          probe: fn guids -> Agent.get(t.zone, &Map.take(&1, guids)) end,
          deliver: t.deliver
        })

      assert_receive {:to, _, %ServerP2PTradeInvite{inviter_unit_id: @guid_a}}, 2_000
      TradeServer.request(cb, :accept_invite)
      assert_receive {:event, :trade_started, _}, 2_000

      TradeServer.request(ca, {:add_item, guid})
      TradeServer.request(ca, {:set_money, 300})
      assert_receive {:to, _, %ServerP2PTradeUpdateItem{item_guid: ^guid}}, 5_000
      assert_receive {:to, _, %ServerP2PTradeUpdateMoney{unit_id: @guid_a, credits: 300}}, 5_000

      # More loot arrives for both while they commit: B's takes a bag slot the trade may want.
      other = behind_slow_write(cb, fn -> loot_item(cb, item) end)
      behind_slow_write(ca, fn -> loot_credits(ca, 200) end)

      no_flush_in_transaction(fn ->
        TradeServer.request(ca, :commit)
        TradeServer.request(cb, :commit)
        assert_receive {:event, :trade_completed, _}, 10_000
      end)

      ref = Process.monitor(pid)
      assert_receive {:DOWN, ^ref, _, _, _}, 2_000
      crash!([ca, cb])

      assert Repo.get!(InventoryItem, guid).character_id == cb
      assert rows(ca) == []
      b_rows = rows(cb)
      assert Enum.sort(Enum.map(b_rows, & &1.id)) == Enum.sort([guid, other])

      assert b_rows
             |> Enum.map(&{&1.container_type, &1.bag_index, &1.slot})
             |> Enum.uniq()
             |> length() == 2

      assert credits(a) == 500 + 200 - 300
      assert credits(b) == 300
    end
  end

  defp tradable_item_id do
    BezgelorData.Store.list(:items)
    |> Enum.find(fn i ->
      Bitwise.band(i.bind_flags, 0x08) == 0 and not BezgelorWorld.Trade.Rules.quest_item?(i.id) and
        i.id > 1 and i.id < 200_000
    end)
    |> Map.fetch!(:id)
  end

  # -- mail -------------------------------------------------------------------------------

  defp send_req(to, extra) do
    Map.merge(
      %{
        name: to.character.name,
        realm: "",
        subject: "Loot",
        message: "For you",
        credits: 0,
        cash_on_delivery: 0,
        delivery_speed: 0,
        mailbox_unit_id: 99,
        item_guids: []
      },
      extra
    )
  end

  describe "mail" do
    test "a looted item attached to a mail is in the mail, not in the bags" do
      {s, r} = {player("Sender"), player("Receiver")}
      guid = behind_slow_write(cid(s), fn -> loot_item(cid(s), @single) end)

      packets =
        no_flush_in_transaction(fn ->
          Mail.send_mail(MailFixtures.ctx(s), send_req(r, %{item_guids: [guid]}))
        end)

      assert %ServerMailResult{result: :ok} = List.last(packets)
      crash!([cid(s), cid(r)])

      assert bag_items(s) == []
      assert bag_items(r) == []
      assert [mail] = BezgelorDb.Mail.list_inbox(cid(r))
      assert Enum.map(mail.attachments, &{&1.item_id, &1.quantity}) == [{@single, 1}]
    end

    test "looted credits sent by mail are in the mail, not in the purse" do
      {s, r} = {player("Sender", credits: 0), player("Receiver", credits: 0)}
      behind_slow_write(cid(s), fn -> loot_credits(cid(s), 5_000) end)

      packets =
        no_flush_in_transaction(fn ->
          Mail.send_mail(MailFixtures.ctx(s), send_req(r, %{credits: 4_000}))
        end)

      assert %ServerMailResult{result: :ok} = List.last(packets)
      crash!([cid(s), cid(r)])

      postage = BezgelorWorld.Mail.Rules.postage(:instant, [])
      assert [mail] = BezgelorDb.Mail.list_inbox(cid(r))
      assert mail.currency_amount == 4_000
      assert credits(s) + mail.currency_amount + postage == 5_000
      assert credits(r) == 0
    end
  end

  # -- the auction house and the commodity exchange -------------------------------------------

  defp mctx(p) do
    %{
      character_id: cid(p),
      character_name: p.character.name,
      account_id: p.account.id,
      access?: fn _kind -> true end
    }
  end

  describe "the marketplace" do
    test "a looted item listed at auction is in the auction, not in the bags" do
      s = player("Seller")
      guid = behind_slow_write(cid(s), fn -> loot_item(cid(s), @weapon) end)

      packets =
        no_flush_in_transaction(fn ->
          Marketplace.post_auction(mctx(s), %{item_guid: guid, min_bid: 100, buyout: 0})
        end)

      assert %ServerAuctionPostResult{result: :ok, auction: %{auction_id: id}} =
               find(packets, ServerAuctionPostResult)

      crash!([cid(s)])

      assert bag_items(s) == []
      seller = cid(s)

      assert [%{id: ^id, item_id: @weapon, quantity: 1, seller_id: ^seller}] =
               MarketDb.owned_auctions(seller)

      assert credits(s) == 100_000 - BezgelorWorld.Marketplace.Rules.listing_fee(@weapon, 1)
    end

    test "looted credits bid on an auction are held by the auction, not in the purse" do
      {s, b} = {player("Seller"), player("Bidder", credits: 0)}
      sword = MailFixtures.give(s, @weapon, 1, 1)

      %ServerAuctionPostResult{result: :ok, auction: %{auction_id: id}} =
        s
        |> mctx()
        |> Marketplace.post_auction(%{item_guid: sword.id, min_bid: 1_000, buyout: 0})
        |> find(ServerAuctionPostResult)

      behind_slow_write(cid(b), fn -> loot_credits(cid(b), 3_000) end)

      packets =
        no_flush_in_transaction(fn ->
          Marketplace.bid(mctx(b), %{auction_id: id, amount: 2_000})
        end)

      assert %ServerAuctionBidResult{result: :ok} = find(packets, ServerAuctionBidResult)
      crash!([cid(s), cid(b)])

      bidder = cid(b)

      assert %{status: :open, top_bidder_id: ^bidder, current_bid: 2_000} =
               MarketDb.get_auction(id)

      assert credits(b) + 2_000 == 3_000
    end

    test "a looted stack sold on the exchange is held by the order, not in the bags" do
      s = player("Seller")
      behind_slow_write(cid(s), fn -> loot_item(cid(s), @commodity, 30) end)

      packets =
        no_flush_in_transaction(fn ->
          Marketplace.place_order(mctx(s), %{
            order_id: 0,
            item_id: @commodity,
            quantity: 20,
            price_per_unit: 1_000,
            price: 20_000,
            buy?: false,
            force_immediate?: false,
            listed_at: 0,
            expires_at: 0
          })
        end)

      assert %ServerCommodityOrderResult{result: :ok} = find(packets, ServerCommodityOrderResult)
      crash!([cid(s)])

      assert [%{item_id: @commodity, quantity: 10}] = bag_items(s)
      assert MarketDb.holdings().items == %{@commodity => 20}
    end
  end

  # -- vendors ----------------------------------------------------------------------------

  # The player's state beside a unit of Mazzu (24491), whose shop is open in this process.
  defp at_vendor(p) do
    {_shop, state} =
      BezgelorWorld.VendorStand.open(%{session_data: %{character_id: cid(p)}}, 24_491)

    state
  end

  defp opcodes({:reply_multi_world_encrypted, packets, _state}),
    do: Enum.map(packets, &elem(&1, 0))

  describe "a vendor" do
    test "a looted item sold is paid for once and gone" do
      p = player("Vendorseller", credits: 0)
      state = at_vendor(p)
      behind_slow_write(cid(p), fn -> loot_item(cid(p), @vendor_item) end)

      # bag 1 slot 0, one item
      payload =
        PacketWriter.new()
        |> PacketWriter.write_bits(1, 9)
        |> PacketWriter.write_uint32(0)
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()

      reply =
        no_flush_in_transaction(fn ->
          BezgelorWorld.Handler.VendorSellHandler.handle(payload, state)
        end)

      assert :server_item_delete in opcodes(reply)
      crash!([cid(p)])

      assert count(cid(p), @vendor_item) == 0
      assert credits(p) == 78
    end

    test "an item bought with looted credits is paid once" do
      p = player("Vendorbuyer", credits: 0)
      state = at_vendor(p)
      behind_slow_write(cid(p), fn -> loot_credits(cid(p), 1_000) end)

      payload =
        PacketWriter.new()
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.write_uint32(1)
        |> PacketWriter.flush_bits()
        |> PacketWriter.to_binary()

      reply =
        no_flush_in_transaction(fn ->
          BezgelorWorld.Handler.VendorPurchaseHandler.handle(payload, state)
        end)

      assert :server_item_add in opcodes(reply)
      crash!([cid(p)])

      assert count(cid(p), @vendor_item) == 1
      assert credits(p) == 1_000 - 525
    end
  end

  # -- tradeskills ------------------------------------------------------------------------

  # A random source that replays a list.
  defp seq(values) do
    {:ok, pid} = Agent.start_link(fn -> values end)
    fn -> Agent.get_and_update(pid, fn [h | t] -> {h, t ++ [h]} end) end
  end

  describe "tradeskills" do
    test "a looted item salvaged is gone and its materials arrived once" do
      p = player("Salvager")
      c = %{id: cid(p), name: p.character.name}
      guid = behind_slow_write(c.id, fn -> loot_item(c.id, @sword) end)

      assert {:ok, _packets, [{81_821, 2}]} =
               no_flush_in_transaction(fn ->
                 Salvage.salvage(c, guid, rand: seq([0.9, 0.5, 0.9, 0.9, 0.99, 0.99]))
               end)

      crash!([c.id])

      assert count(c.id, @sword) == 0
      assert SupplySatchel.count(SupplySatchel.load(c.id), 81_821) == 2
    end

    test "looted materials crafted (bags and satchel) are consumed once and the output is there" do
      p = player("Crafter", level: 10)
      c = %{id: cid(p), name: p.character.name, level: 10}
      {:ok, _} = Tradeskills.learn(c, 16, 0)
      Tradeskills.enter_world(c.id, 50)

      behind_slow_write(c.id, fn ->
        loot_item(c.id, @yellowbell, 5)
        before = SupplySatchel.load(c.id)
        {now, _, 0} = SupplySatchel.add(before, @omni_plasm, 2)
        SupplySatchel.save(c.id, before, now, write_behind: true)
      end)

      ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}

      assert {:ok, _packets} =
               no_flush_in_transaction(fn ->
                 Crafting.auto_craft(ctx, %{schematic_id: 2958, station_unit_id: 1, count: 1})
               end)

      crash!([c.id])

      assert count(c.id, @yellowbell) == 0
      assert SupplySatchel.count(SupplySatchel.load(c.id), @omni_plasm) == 0
      assert count(c.id, @serum) == 5
    end

    test "looted materials cooked on the grid are taken once, as the craft starts" do
      p = player("Cook", level: 10)
      c = %{id: cid(p), name: p.character.name, level: 10}
      {:ok, _} = Tradeskills.learn(c, @cooking, 0)
      Tradeskills.enter_world(c.id, 50)
      {:ok, _} = Tradeskills.teach_schematic(c.id, 1098, :admin)

      behind_slow_write(c.id, fn ->
        for {item, n} <- @meal, do: loot_item(c.id, item, n)
      end)

      ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}

      assert {:ok, _packets} =
               no_flush_in_transaction(fn ->
                 Crafting.start(ctx, %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
               end)

      crash!([c.id])

      assert %{"paid" => true} = BezgelorDb.Tradeskills.crafting_state(c.id).current_craft
      for {item, _} <- @meal, do: assert(count(c.id, item) == 2)
    end

    test "a looted rune put in a slot leaves the bags once" do
      p = player("Runesmith")
      c = %{id: cid(p), name: p.character.name}

      {:ok, model} =
        Inventory.create(Inventory.load(c.id), @gear, 1, :admin,
          attrs: %{runes: %{"slots" => [4, 2], "installed" => [0, 0]}}
        )

      {:ok, _} = Inventory.commit(model)
      gear = Enum.find(rows(c.id), &(&1.item_id == @gear)).id
      behind_slow_write(c.id, fn -> loot_item(c.id, @fire_rune) end)

      assert {:ok, _packets, _} =
               no_flush_in_transaction(fn ->
                 Runecrafting.install(%{character: c, session: %{}}, %{
                   item_guid: gear,
                   rune_item_ids: [@fire_rune, 0]
                 })
               end)

      crash!([c.id])

      assert count(c.id, @fire_rune) == 0
      assert Enum.find(rows(c.id), &(&1.item_id == @gear)).runes["installed"] == [@fire_rune, 0]
    end
  end

  # -- the supply satchel -----------------------------------------------------------------

  describe "the supply satchel" do
    defp loot_iron(cid, count) do
      before = SupplySatchel.load(cid)
      {now, _, 0} = SupplySatchel.add(before, @iron, count)
      SupplySatchel.save(cid, before, now, write_behind: true)
    end

    defp iron(cid), do: {count(cid, @iron), SupplySatchel.count(SupplySatchel.load(cid), @iron)}

    test "a looted stack moved into it is in one place" do
      p = player("Stower")
      c = %{id: cid(p), name: p.character.name}
      guid = behind_slow_write(c.id, fn -> loot_item(c.id, @iron, 30) end)

      assert {:ok, _packets} =
               no_flush_in_transaction(fn -> Moves.to_satchel(c, %{item_guid: guid, amount: 20}) end)

      crash!([c.id])
      assert iron(c.id) == {10, 20}
    end

    test "looted material moved out of it is in one place" do
      p = player("Unpacker")
      c = %{id: cid(p), name: p.character.name}
      behind_slow_write(c.id, fn -> loot_iron(c.id, 30) end)

      assert {:ok, _packets} =
               no_flush_in_transaction(fn ->
                 Moves.from_satchel(c, %{material_id: @iron_material, amount: 20, location: 1, bag_index: 0})
               end)

      crash!([c.id])
      assert iron(c.id) == {20, 10}
    end

    test "looted material sold on the exchange from it is held by the order" do
      s = player("Seller")
      behind_slow_write(cid(s), fn -> loot_iron(cid(s), 30) end)

      packets =
        no_flush_in_transaction(fn ->
          Marketplace.place_order(mctx(s), %{
            order_id: 0,
            item_id: @iron,
            quantity: 20,
            price_per_unit: 1_000,
            price: 20_000,
            buy?: false,
            force_immediate?: false,
            listed_at: 0,
            expires_at: 0
          })
        end)

      assert %ServerCommodityOrderResult{result: :ok} = find(packets, ServerCommodityOrderResult)
      crash!([cid(s)])
      assert iron(cid(s)) == {0, 10}
      assert MarketDb.holdings().items == %{@iron => 20}
    end

    test "looted material paid for a path's build is paid once" do
      p = player("Builder")
      behind_slow_write(cid(p), fn -> loot_iron(cid(p), 30) end)

      assert {:ok, _info, _packets} =
               no_flush_in_transaction(fn ->
                 PlayerPaths.take_items(%{character: %{id: cid(p)}}, [{@iron, 20}])
               end)

      crash!([cid(p)])
      assert iron(cid(p)) == {0, 10}
    end
  end

  # -- quest turn-in ----------------------------------------------------------------------

  describe "a quest turn-in" do
    # "Reporting for Duty" (3480) turned in at Deadeye Brightland: 152 XP and 83 copper.
    @quest 3480
    @brightland 11_063

    setup do
      previous = Application.fetch_env(:bezgelor_world, :quest_store)
      Application.put_env(:bezgelor_world, :quest_store, DbStore)

      on_exit(fn ->
        case previous do
          {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
          :error -> Application.delete_env(:bezgelor_world, :quest_store)
        end
      end)

      :ok
    end

    test "with loot and credits queued, the loot and the reward each land once" do
      {_account, character} = BezgelorDb.DataCase.account_with_character()
      cid = character.id
      Characters.set_experience(cid, 1710, 3)

      DbStore.save_quest(cid, %{id: @quest, state: 2, flags: 2, objectives: [3, 1000], reset: nil})

      character = Characters.get_character(cid)
      gold = DbInventory.get_currency(cid, :gold)

      guid = behind_slow_write(cid, fn -> loot_credits(cid, 1_000) && loot_item(cid, @single) end)

      info = %{
        character: %{
          id: cid,
          level: character.level,
          total_xp: character.total_xp || 0,
          rest_bonus_xp: 0,
          race: character.race,
          class: character.class,
          faction_id: 167
        },
        quests: QuestLog.new(DbStore.load(cid)),
        guid: 1
      }

      {_info, out} =
        no_flush_in_transaction(fn ->
          PlayerQuests.complete(info, @quest, 0, false, %{visible_creatures: [@brightland]})
        end)

      assert out != []
      crash!([cid])

      assert Quests.has_completed?(cid, @quest)
      assert Characters.get_character(cid).total_xp == (character.total_xp || 0) + 152
      assert DbInventory.get_currency(cid, :gold) == gold + 1_000 + 83
      assert [%{id: ^guid, item_id: @single}] = rows(cid)
    end
  end

  # -- the guild bank ---------------------------------------------------------------------

  defp gctx(p), do: %{character_id: cid(p), character_name: p.character.name}

  describe "the guild bank" do
    setup do
      GuildManager.reload()
      leader = player("Leader", faction_id: 166, level: 20, credits: 0)

      {:ok, guild} =
        Guilds.create(%{
          type: 1,
          name: "Hoarders",
          leader_id: cid(leader),
          ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
          data: %{}
        })

      now = DateTime.utc_now()

      {:ok, _} =
        Guilds.apply_ops([
          {:perk, guild.id, 36, %{unlocked_at: now}},
          {:perk, guild.id, 3, %{unlocked_at: now}}
        ])

      {:ok, gid: guild.id, leader: leader}
    end

    test "a looted stack deposited is in the bank, not in the bags", %{gid: gid, leader: l} do
      guid = behind_slow_write(cid(l), fn -> loot_item(cid(l), @guild_stack, 5) end)

      packets =
        no_flush_in_transaction(fn ->
          Bank.deposit(gctx(l), gid, %{tab: 0, slot: 4, inventory_guid: guid, count: 0})
        end)

      assert [%ServerItemDelete{}] = packets
      crash!([cid(l)])

      assert bag_items(l) == []
      assert [%{slot: 4, quantity: 5, item_id: @guild_stack}] = Guilds.bank_items(gid, 0)
    end

    test "looted credits deposited are in the bank, not in the purse", %{gid: gid, leader: l} do
      behind_slow_write(cid(l), fn -> loot_credits(cid(l), 25_000) end)

      assert [%BezgelorProtocol.Packets.World.ServerCombatReward{new_value: 0}] =
               no_flush_in_transaction(fn -> Bank.money(gctx(l), gid, -25_000) end)

      crash!([cid(l)])

      assert credits(l) == 0
      assert Guilds.get(gid).data.money == 25_000
    end

    test "a withdrawal next to queued loot: both items once, in their own slots", %{
      gid: gid,
      leader: l
    } do
      {:ok, _} =
        Guilds.insert_bank_item(%{
          guild_id: gid,
          tab: 0,
          slot: 0,
          item_id: @single,
          quantity: 1,
          max_stack: 1
        })

      guid = behind_slow_write(cid(l), fn -> loot_item(cid(l), @single) end)

      packets =
        no_flush_in_transaction(fn ->
          Bank.withdraw(gctx(l), gid, %{tab: 0, slot: 0, count: 0})
        end)

      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{}, &1))
      crash!([cid(l)])

      assert Guilds.bank_items(gid, 0) == []
      bag = bag_items(l)
      assert length(bag) == 2 and Enum.all?(bag, &(&1.item_id == @single))
      assert guid in Enum.map(bag, & &1.id)
      assert bag |> Enum.map(& &1.slot) |> Enum.uniq() |> length() == 2
    end
  end

  # -- the guild registration fee ---------------------------------------------------------

  describe "registering a guild" do
    @describetag :social

    setup do
      GuildManager.reload()
      on_exit(fn -> GuildManager.reload() end)
      :ok
    end

    test "the fee paid with looted credits is taken once and the guild exists" do
      p = player("Founder", faction_id: 166, level: 20, credits: 0)
      pid = SocialCase.login(p.character, cid(p))
      GuildManager.login(p.character, pid)
      GuildManager.sync()

      behind_slow_write(cid(p), fn -> loot_credits(cid(p), 100_000) end)

      no_flush_in_transaction(fn ->
        GuildManager.register(cid(p), %{
          type: 1,
          name: "Looted Founders",
          master_title: "Boss",
          council_title: "Officer",
          member_title: "Grunt",
          standard: %{
            background: %{id: 4, ramps: [0, 0, 0]},
            foreground: %{id: 5, ramps: [0, 0, 0]},
            scan_lines: %{id: 6, ramps: [0, 0, 0]}
          },
          alternate_cost: false,
          fee: 100_000
        })

        GuildManager.sync()
      end)

      crash!([cid(p)])

      assert %{leader_id: leader} = Guilds.get_by_name(1, "Looted Founders")
      assert leader == cid(p)
      assert credits(p) == 0
    end
  end

  # -- a housing plug ---------------------------------------------------------------------

  defp enter_world(state) do
    {:reply_multi_world_encrypted, _packets, state} =
      BezgelorProtocol.Handler.WorldEntryHandler.handle(<<>>, state)

    _ = BezgelorWorld.Instances.Manager.call(:list)
    state
  end

  describe "a housing plug" do
    # Logging in puts the owner online: the social sandbox takes them offline before it stops.
    @describetag :social

    @open 625
    @mining_plot_info 167
    @mining_plot 2
    @mining_plug 25

    setup do
      alias BezgelorWorld.Zone.InstanceSupervisor

      {:ok, account} =
        BezgelorDb.Accounts.create_account(
          "plugdup#{System.unique_integer([:positive])}@test.com",
          "password123"
        )

      realm = BezgelorDb.DataCase.ensure_realm()

      {:ok, owner} =
        Characters.create_character(account.id, %{
          realm_id: realm.id,
          name: "Owner#{System.unique_integer([:positive])}",
          sex: 0,
          race: 1,
          class: 1,
          faction_id: 166,
          level: 14,
          world_id: @open,
          world_zone_id: 0,
          location_x: 10.0,
          location_y: 20.0,
          location_z: 30.0
        })

      env = [housing_build_ms: 40, housing_upkeep_seconds: 600]
      old = for {k, _} <- env, do: {k, Application.get_env(:bezgelor_world, k)}
      Enum.each(env, fn {k, v} -> Application.put_env(:bezgelor_world, k, v) end)

      on_exit(fn ->
        for {k, v} <- old,
            do:
              if(v == nil,
                do: Application.delete_env(:bezgelor_world, k),
                else: Application.put_env(:bezgelor_world, k, v)
              )

        for {world, id} <- [{@open, 1}] ++ Enum.map(BezgelorWorld.Instances.list(), & &1.key) do
          BezgelorWorld.Instances.force_reset({world, id})
          InstanceSupervisor.stop_instance(world, id)
        end
      end)

      state = %BezgelorProtocol.Connection{
        connection_type: :world,
        state: :authenticated,
        buffer: <<>>,
        session_data: %{account_id: account.id}
      }

      {:ok, owner: owner, state: state}
    end

    test "a plug paid with looted credits is paid once and placed", %{owner: owner, state: state} do
      alias BezgelorWorld.Zone.Instance

      Events.subscribe([:housing_plug_paid, :housing_refused])

      {:reply_multi_world_encrypted, [{:server_world_enter, _} | _], state} =
        BezgelorProtocol.Handler.CharacterSelectHandler.handle(<<owner.id::little-64>>, state)

      state = enter_world(state)
      {_packets, state} = BezgelorWorld.Housing.Commands.run(["home"], state)
      state = enter_world(state)
      key = state.session_data.zone_key
      rid = BezgelorWorld.Housing.residence_of(owner.id).id
      initial = DbInventory.money(owner.id)[1] || 0

      behind_slow_write(owner.id, fn -> loot_credits(owner.id, 15_000) end)

      no_flush_in_transaction(fn ->
        BezgelorWorld.Housing.zone_request(state.session_data, {
          :plug,
          %{
            residence: {1, rid},
            plot_info_id: @mining_plot_info,
            plug_item_id: @mining_plug,
            plug_facing: 2,
            operation: 1,
            contributions: List.duplicate([0, 0, 0, 0, 0], 5)
          }
        })

        _ =
          GenServer.call(
            Instance.via_tuple(elem(key, 0), elem(key, 1)),
            {:housing, :summary},
            10_000
          )

        assert_receive {:event, :housing_plug_paid,
                        %{plug_item_id: @mining_plug, credits: 10_000}},
                       5_000
      end)

      crash!([owner.id])

      assert %{plug_item_id: @mining_plug} =
               Repo.get_by(BezgelorDb.Schema.ResidencePlot,
                 residence_id: rid,
                 index: @mining_plot
               )

      assert (DbInventory.money(owner.id)[1] || 0) == initial + 15_000 - 10_000
    end
  end
end
