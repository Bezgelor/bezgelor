defmodule BezgelorWorld.WriteBehind.WritesNotMadeTest do
  @moduledoc """
  A change that waits for the character's queued writes, and does not get them made in time, is refused: the stored rows
  are older than what the player was told (`BezgelorDb.WriteBehind.after_flush/2`). The player gets an answer, and
  nothing is taken or given.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Quests, WriteBehind}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Crafting
  alias BezgelorWorld.Guild.{Bank, Result}
  alias BezgelorWorld.Handler.{InventoryHandler, TradeskillHandler}
  alias BezgelorWorld.Housing.PlugPayment
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.Tradeskills.Admin
  alias BezgelorWorld.Zone.{PlayerPaths, PlayerQuests}
  alias BezgelorWorld.{HeldWrites, Inventory, ItemUse, Mail, MailFixtures, Marketplace}
  alias BezgelorWorld.{Services, SupplySatchel, Tradeskills}

  alias BezgelorProtocol.Packets.World.{
    ServerAuctionBidResult,
    ServerAuctionPostResult,
    ServerCommodityOrderResult,
    ServerMailResult,
    ServerMailTakeAttachment
  }

  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorProtocol.Packets.World.Tradeskills.ServerTradeskillSigilResult

  @moduletag :capture_log

  # As in NoDuplicateTest: a weapon, a commodity, a salvageable sword, Iron Chunk (a material), what schematic 2958
  # takes.
  @weapon 50_873
  # Major Potion of Vision: stacks to 99.
  @commodity 11_531
  @sword 5465
  @iron 81_821
  @omni_plasm 14_781
  @yellowbell 14_426
  @amp_power_upgrade 41_261

  setup do
    p = MailFixtures.player("Waiting", level: 10, credits: 5_000_000)
    {:ok, p: p, id: p.character.id, c: %{id: p.character.id, name: p.character.name, level: 10}}
  end

  # What the character has: items, credits, the satchel.
  defp has(p) do
    items = for i <- MailFixtures.bag_items(p), do: {i.id, i.item_id, i.quantity}
    {Enum.sort(items), MailFixtures.credits(p), SupplySatchel.load(p.character.id)}
  end

  defp writes?(%module{} = packet), do: match?({:ok, _}, module.write(packet, PacketWriter.new()))

  test "the marketplace answers with a database failure", %{p: p, id: id} do
    weapon = MailFixtures.give(p, @weapon, 1, 1)
    MailFixtures.give(p, @commodity, 30, 99)
    before = has(p)
    HeldWrites.hold(id)

    ctx = %{character_id: id, character_name: p.character.name, account_id: p.account.id, access?: fn _ -> true end}

    order = %{
      order_id: 0,
      item_id: @commodity,
      quantity: 20,
      price_per_unit: 1_000,
      price: 20_000,
      buy?: false,
      force_immediate?: false,
      listed_at: 0,
      expires_at: 0
    }

    assert [%ServerCommodityOrderResult{result: :db_failure} = sold] = Marketplace.place_order(ctx, order)
    assert [%ServerCommodityOrderResult{result: :db_failure}] = Marketplace.place_order(ctx, %{order | buy?: true})

    assert [%ServerAuctionPostResult{result: :db_failure} = listed] =
             Marketplace.post_auction(ctx, %{item_guid: weapon.id, min_bid: 100, buyout: 0})

    assert [%ServerAuctionBidResult{result: :db_failure} = bid] =
             Marketplace.bid(ctx, %{item_id: @weapon, auction_id: 1, amount: 100})

    assert Enum.all?([sold, listed, bid], &writes?/1)
    assert has(p) == before
    assert BezgelorDb.Marketplace.owned_auctions(id) == []
    assert BezgelorDb.Marketplace.owned_orders(id) == []
  end

  test "mail is not sent, and nothing is taken from one", %{p: p, id: id} do
    to = MailFixtures.player("Receiver")
    item = MailFixtures.give(p, @weapon, 1, 1)
    before = has(p)
    HeldWrites.hold(id)

    letter = %{
      name: to.character.name,
      realm: "",
      subject: "Hello",
      message: "For you",
      credits: 0,
      cash_on_delivery: 0,
      delivery_speed: 0,
      mailbox_unit_id: 99,
      item_guids: [item.id]
    }

    ctx = MailFixtures.ctx(p)
    assert [%ServerMailResult{result: :mail_failed_to_create} = sent] = Mail.send_mail(ctx, letter)
    assert writes?(sent)

    assert [%ServerMailResult{result: :mail_failed_to_create}] =
             Mail.take_cash(ctx, %{mail_id: 1, mailbox_unit_id: 99})

    assert [%ServerMailTakeAttachment{result: :mail_failed_to_create}] =
             Mail.take_attachment(ctx, %{mail_id: 1, index: 0, mailbox_unit_id: 99})

    assert has(p) == before
    assert BezgelorDb.Mail.list_inbox(to.character.id) == []
  end

  test "a craft, a salvage, a rune and a satchel move are refused", %{p: p, id: id, c: c} do
    {:ok, _} = Tradeskills.learn(c, 16, 0)
    Tradeskills.enter_world(id, 50)
    MailFixtures.give(p, @yellowbell, 5, 99)
    MailFixtures.give(p, @omni_plasm, 2, 99)
    sword = MailFixtures.give(p, @sword, 1, 1)
    iron = MailFixtures.give(p, @iron, 30, 250)
    before = has(p)
    HeldWrites.hold(id)

    ctx = %{character: c, session: %{}, station_check: fn _, _, _ -> true end}
    assert {:error, :timeout} = Crafting.auto_craft(ctx, %{schematic_id: 2958, station_unit_id: 1, count: 1})

    assert {:ok, [%ServerTradeskillSigilResult{result: 6}]} =
             TradeskillHandler.run(ctx, :client_crafting_rune_install, %{item_guid: sword.id, rune_item_ids: [0]})

    # The client has no code for the other two: a line in the chat.
    state = %{session_data: %{character: c, entity_guid: 1}}
    move = message([{iron.id, 64}, {20, 32}])
    # location, bag index, item
    salvage = message([{1, 9}, {sword.slot, 32}, {sword.id, 64}])

    for {opcode, payload} <- [client_item_move_to_supply_satchel: move, client_item_use_loot_bag: salvage] do
      assert {:reply_multi_world_encrypted, [{:server_chat, _}], ^state} =
               TradeskillHandler.handle(opcode, payload, state)
    end

    assert has(p) == before
  end

  defp message(fields) do
    fields
    |> Enum.reduce(PacketWriter.new(), fn {value, bits}, writer -> PacketWriter.write_bits(writer, value, bits) end)
    |> PacketWriter.flush_bits()
    |> PacketWriter.to_binary()
  end

  test "the other payments are refused", %{p: p, id: id} do
    MailFixtures.give(p, @iron, 30, 250)
    before = has(p)
    test = self()
    HeldWrites.hold(id)

    failed = Result.code(:unable_to_process)
    ctx = %{character_id: id, character_name: p.character.name}
    assert [%P.Result{result: ^failed}] = Bank.money(ctx, 1, -100)
    assert {:error, :timeout} = Services.buy_bank_slot(id)
    assert Services.bank_state(id).bought == 0
    assert {:error, :timeout} = PlayerPaths.take_items(%{character: %{id: id}}, [{@iron, 20}])
    assert {:error, :timeout} = Admin.set_satchel(id, @iron, 7)

    plug = %{money: %{1 => 100}, items: %{}}
    assert {:error, :timeout} = PlugPayment.charge(id, plug, fn -> send(test, :built) && :ok end)
    refute_received :built

    # A repair, as `ServicesHandler` runs it.
    repair = fn model, _money -> {:ok, model, [{1, -100}], []} end

    assert {:reply_multi_world_encrypted, [{:server_chat, _}], _state} =
             InventoryHandler.run(%{session_data: %{character_id: id}}, "ClientRepairItems", repair)

    assert has(p) == before
  end

  test "an item is not used up, and has no effect", %{p: p, id: id} do
    item = MailFixtures.give(p, @amp_power_upgrade, 2, 99)
    before = has(p)
    release = HeldWrites.hold(id)
    test = self()
    effect = fn -> send(test, :effect) && :ok end

    assert ItemUse.consume_with(%{character_id: id, guid: item.id}, effect) == {:error, :timeout}
    refute_received :effect
    assert has(p) == before

    release.()
    assert {:ok, _} = ItemUse.consume_with(%{character_id: id, guid: item.id}, effect)
    assert_received :effect
  end

  test "a move in the bags is refused, and answered", %{p: p, id: id} do
    item = MailFixtures.give(p, @iron, 5, 99)
    before = has(p)
    release = HeldWrites.hold(id)
    # A move waits only for what is queued for the bags.
    {:ok, _packets} = Inventory.add_loot(id, @commodity, 3, :loot)

    move = fn ->
      InventoryHandler.run(%{session_data: %{character_id: id}}, "ClientItemMove", fn model ->
        {:ok, Inventory.move(model, Inventory.get_item_by_guid(model, item.id), {1, 7})}
      end)
    end

    assert {:reply_multi_world_encrypted, [{:server_chat, _}], _} = move.()
    assert has(p) == before
    assert [%{item_id: @iron, slot: 0}] = MailFixtures.bag_items(p)

    release.()
    move.()
    assert %{@iron => 7} = Map.new(MailFixtures.bag_items(p), &{&1.item_id, &1.slot})
  end

  test "a move of an item that is gone by then is answered with an item error", %{p: p, id: id} do
    item = MailFixtures.give(p, @iron, 5, 99)

    answer =
      InventoryHandler.run(%{session_data: %{character_id: id}}, "ClientItemMove", fn model ->
        BezgelorDb.Repo.delete!(item)
        {:ok, Inventory.move(model, Inventory.get_item_by_guid(model, item.id), {1, 7})}
      end)

    assert {:reply_multi_world_encrypted, [{:server_item_error, _}], _} = answer
    assert MailFixtures.bag_items(p) == []
  end

  test "bags read without what still waits are not kept in memory", %{id: id} do
    WriteBehind.open_session(id)
    on_exit(fn -> WriteBehind.close_session(id) end)
    Inventory.load(id)
    release = HeldWrites.hold(id)

    {:ok, _packets} = Inventory.add_loot(id, @iron, 5, :loot)
    # As after a write that came from elsewhere.
    WriteBehind.invalidate(id, :inventory)
    assert Inventory.item_count(Inventory.load(id), @iron) == 0

    release.()
    assert Inventory.item_count(Inventory.load(id), @iron) == 5
  end

  # "Reporting for Duty" (3480), handed in at Deadeye Brightland (11063).
  test "a hand-in is undone, and can be made again", %{id: id} do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, store} -> Application.put_env(:bezgelor_world, :quest_store, store)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    DbStore.save_quest(id, %{id: 3480, state: 2, flags: 2, objectives: [3, 1000], reset: nil})
    c = Characters.get_character(id)

    info = %{
      character: %{
        id: id,
        level: c.level,
        total_xp: c.total_xp || 0,
        rest_bonus_xp: 0,
        race: c.race,
        class: c.class,
        faction_id: 167
      },
      quests: QuestLog.new(DbStore.load(id)),
      guid: 1
    }

    hand_in = fn -> PlayerQuests.complete(info, 3480, 0, false, %{visible_creatures: [11_063]}) end
    release = HeldWrites.hold(id)

    assert {_info, [{:player, :server_chat, _}]} = hand_in.()
    refute Quests.has_completed?(id, 3480)

    release.()
    hand_in.()
    assert Quests.has_completed?(id, 3480)
  end
end
