defmodule BezgelorWorld.Account.AccountLayerTest do
  @moduledoc """
  The account layer's rules over the database: currencies, entitlements, generic
  unlocks (dyes) and the account inventory.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountItems, Entitlements, GenericUnlocks, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Account.{Currencies, Items}
  alias BezgelorWorld.Account.Entitlements, as: AccountEntitlements
  alias BezgelorWorld.Account.Unlocks
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Handler.{AccountHandler, InventoryHandler}

  alias BezgelorProtocol.Packets.World.{
    ServerAccountCurrencyGrant,
    ServerAccountEntitlement,
    ServerAccountItemAdd,
    ServerAccountItemRemove,
    ServerAccountOperationResult,
    ServerEntitlement,
    ServerGenericUnlockAccount,
    ServerGenericError,
    ServerGenericUnlockResult,
    ServerItemDelete,
    ServerItemStackCountUpdate,
    ServerPendingAccountItemAdd,
    ServerPendingAccountItemRemove,
    ServerRewardPropertySet
  }

  setup do
    {account, character} = account_with_character()
    ctx = %{account_id: account.id, character_id: character.id, character: character}
    {:ok, account: account, character: character, ctx: ctx}
  end

  describe "currencies" do
    test "a grant returns the new balance in the packet", %{account: account} do
      assert {:ok, 25, [%ServerAccountCurrencyGrant{type: 9, new_amount: 25}]} =
               Currencies.grant(account.id, 9, 25, "test")

      assert {:ok, 30, [%ServerAccountCurrencyGrant{new_amount: 30}]} = Currencies.grant(account.id, 9, 5, "test")
    end

    test "a spend takes tokens and is refused without enough", %{account: account} do
      {:ok, _, _} = Currencies.grant(account.id, 9, 10, "test")
      assert {:ok, 4, [%ServerAccountCurrencyGrant{new_amount: 4}]} = Currencies.spend(account.id, 9, 6, "test")
      assert {:error, :insufficient_funds} = Currencies.spend(account.id, 9, 5, "test")
      assert Currencies.balances(account.id) == %{9 => 4}
    end

    test "currencies of the client's table only", %{account: account} do
      assert {:error, :unknown_currency} = Currencies.grant(account.id, 10, 1, "test")
      assert {:error, :unknown_currency} = Currencies.grant(account.id, 99, 1, "test")
      assert Currencies.valid?(13)
    end

    test "the login packets: the list and the grants of non-zero balances", %{account: account} do
      {:ok, _, _} = Currencies.grant(account.id, 6, 40, "test")
      {:ok, _, _} = Currencies.grant(account.id, 9, 2, "test")
      {:ok, _, _} = Currencies.set(account.id, 7, 0, "test")

      assert %{currencies: list} = Currencies.list_packet(account.id)
      assert Enum.map(list, &{&1.type, &1.amount}) == [{6, 40}, {7, 0}, {9, 2}]

      assert [%{type: 6, new_amount: 40}, %{type: 9, new_amount: 2}] = Currencies.initial_packets(account.id)
    end

    test "every one of the 17 currencies is defined" do
      assert length(Currencies.definitions()) == 17
    end
  end

  describe "entitlements" do
    test "an account entitlement is stored and sent as ServerAccountEntitlement", %{ctx: ctx, account: account} do
      assert {:ok, 100, [%ServerAccountEntitlement{entitlement_id: 36, count: 100}]} =
               AccountEntitlements.add(ctx, 36, 100)

      assert Entitlements.list_account(account.id) == %{36 => 100}
    end

    test "a character entitlement is sent as ServerEntitlement and moves the reward properties", %{ctx: ctx, character: character} do
      assert {:ok, 2, [%ServerEntitlement{entitlement: 3, count: 2}, %ServerRewardPropertySet{properties: props}]} =
               AccountEntitlements.add(ctx, 3, 2)

      assert Entitlements.list_character(character.id) == %{3 => 2}
      # CostumeSlots: 4 + 2
      assert [%{id: 11, value: 6}] = props
    end

    test "counts stay between 0 and the table's maximum", %{ctx: ctx} do
      assert {:error, :over_max} = AccountEntitlements.add(ctx, 3, 9)
      assert {:error, :below_zero} = AccountEntitlements.add(ctx, 3, -1)
      assert {:error, :unknown} = AccountEntitlements.add(ctx, 9999, 1)
      assert {:ok, 8, _} = AccountEntitlements.add(ctx, 3, 8)
      assert {:error, :over_max} = AccountEntitlements.add(ctx, 3, 1)
      assert {:ok, 7, _} = AccountEntitlements.add(ctx, 3, -1)
    end

    test "a disabled entitlement can't change", %{ctx: ctx} do
      # Entitlement 10 (BaseCharacterProgressionCaps) is character scope and disabled (flags 3).
      assert {:error, :disabled} = AccountEntitlements.add(ctx, 10, 1)
    end

    test "a character entitlement needs a character", %{account: account} do
      assert {:error, :no_character} = AccountEntitlements.add(%{account_id: account.id}, 3, 1)
    end

    test "set replaces the count", %{ctx: ctx} do
      {:ok, 5, _} = AccountEntitlements.set(ctx, 36, 5)
      {:ok, 2, _} = AccountEntitlements.set(ctx, 36, 2)
      assert AccountEntitlements.count(ctx, 36) == 2
    end

    test "scope follows the table's flag", %{} do
      assert AccountEntitlements.scope(3) == :character
      assert AccountEntitlements.scope(36) == :account
      assert AccountEntitlements.scope(9999) == :error
    end
  end

  describe "generic unlocks (dyes)" do
    test "unlocking an entry sends it and a granted result", %{account: account} do
      assert {:ok, [%ServerGenericUnlockAccount{entry_id: 1}, %ServerGenericUnlockResult{result: :granted}]} =
               Unlocks.unlock(account.id, 1)

      assert GenericUnlocks.list(account.id) == [1]
    end

    test "again is AlreadyUnlocked, an unknown entry Invalid", %{account: account} do
      Unlocks.unlock(account.id, 1)
      assert {:already, [%ServerGenericUnlockResult{result: :already_unlocked}]} = Unlocks.unlock(account.id, 1)
      assert {:invalid, [%ServerGenericUnlockResult{result: :invalid}]} = Unlocks.unlock(account.id, 9999)
    end

    test "a dye item's set unlocks its entry", %{account: account} do
      # item 29004 unlocks GenericUnlockSet 101 -> entry 101 -> ramp 2
      set = BezgelorData.Store.item_generic_unlock_set(29004)
      assert {:ok, [%ServerGenericUnlockAccount{entry_id: 101}, %{result: :granted}]} = Unlocks.unlock_set(account.id, set)
      assert {:already, _} = Unlocks.unlock_set(account.id, set)
      assert Unlocks.dye_unlocked?(account.id, 2)
    end

    # Using a dye item from the bags (ClientItemGenericUnlock) unlocked the dye and used the item up, then
    # the reply raised FunctionClauseError in NetworkItem.reason(:consumed) while it was written, so the
    # connection closed (Discord report 1579287232316178503, production reports 1648 and 1650).
    test "a dye item used from the bags is used up and every reply packet is written", %{ctx: ctx, account: account} do
      item = bag_item(ctx.character_id, 29004, 1)
      {packets, effects} = AccountHandler.use_dye_item(ctx, %{location: 1, bag_index: item.index})

      assert effects == [:items_changed]
      assert [%ServerGenericUnlockAccount{entry_id: 101}, %ServerGenericUnlockResult{result: :granted} | used] = packets
      assert [%ServerItemDelete{guid: guid, reason: :generic_unlock}] = used
      assert guid == item.id
      assert {:reply_multi_world_encrypted, encoded, %{}} = InventoryHandler.reply(packets, %{})
      assert length(encoded) == 3
      assert Inventory.get_item(Inventory.load(ctx.character_id), 1, item.index) == nil
      assert GenericUnlocks.list(account.id) == [101]
    end

    test "a dye item from a stack takes one and the stack count update is written", %{ctx: ctx} do
      # item 92340 is a dye that stacks to 99
      item = bag_item(ctx.character_id, 92340, 2)
      assert item.quantity == 2
      {packets, [:items_changed]} = AccountHandler.use_dye_item(ctx, %{location: 1, bag_index: item.index})

      assert [%{stack_count: 1, reason: :generic_unlock}] =
               Enum.filter(packets, &match?(%ServerItemStackCountUpdate{}, &1))

      assert {:reply_multi_world_encrypted, _encoded, %{}} = InventoryHandler.reply(packets, %{})
    end

    test "a dye the account knows leaves the item in the bags", %{ctx: ctx, account: account} do
      Unlocks.unlock(account.id, 101)
      item = bag_item(ctx.character_id, 29004, 1)

      assert {[%ServerGenericUnlockResult{result: :already_unlocked}], []} =
               AccountHandler.use_dye_item(ctx, %{location: 1, bag_index: item.index})

      assert Inventory.get_item(Inventory.load(ctx.character_id), 1, item.index).id == item.id
      assert Repo.get(InventoryItem, item.id)
    end

    test "the dye and its item are saved together", %{ctx: ctx, account: account} do
      item = bag_item(ctx.character_id, 29004, 1)
      Bezgelor.Events.TestHelpers.subscribe([:dye_unlocked])
      account_id = account.id
      test = self()
      id = make_ref()

      # The item is gone when the use is saved.
      :telemetry.attach(
        id,
        [:bezgelor_db, :repo, :query],
        fn _, _, %{query: query}, _ ->
          if self() == test and query =~ ~s(FROM "inventory_items") do
            :telemetry.detach(id)
            Repo.delete!(Repo.get!(InventoryItem, item.id))
            send(test, :gone)
          end
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(id) end)

      {packets, effects} = AccountHandler.use_dye_item(ctx, %{location: 1, bag_index: item.index})
      assert_received :gone
      assert GenericUnlocks.list(account_id) == []
      assert {packets, effects} == {[], []}
      refute_received {:event, :dye_unlocked, %{account_id: ^account_id}}

      other = bag_item(ctx.character_id, 29004, 1)

      assert {[%ServerGenericUnlockAccount{entry_id: 101} | _], [:items_changed]} =
               AccountHandler.use_dye_item(ctx, %{location: 1, bag_index: other.index})

      assert_received {:event, :dye_unlocked, %{account_id: ^account_id, dye_id: 101}}
    end

    test "known ramps are the unlocked entries' ramps (learnable ones only)", %{account: account} do
      Unlocks.unlock(account.id, 1)
      Unlocks.unlock(account.id, 3)
      assert Unlocks.known_ramp_ids(account.id) == MapSet.new([7, 45])
      assert Unlocks.dye_unlocked?(account.id, 7)
      refute Unlocks.dye_unlocked?(account.id, 8)
      # ramp 0 is 'no dye'
      assert Unlocks.dye_unlocked?(account.id, 0)
    end

    test "unlock_all unlocks the 251 dyes", %{account: account} do
      packets = Unlocks.unlock_all(account.id)
      assert length(packets) == 251
      assert Unlocks.unlock_all(account.id) == []
    end

    test "the ramp's entry", %{} do
      assert Unlocks.entry_for_ramp(7) == 1
      assert Unlocks.entry_for_ramp(1) == nil
    end
  end

  describe "account items: take" do
    test "an item goes to the bags and the row is removed", %{ctx: ctx, account: account} do
      # AccountItem 27 grants an Item2
      %{item2Id: item_id} = elem(BezgelorData.Store.get_account_item(27), 1)
      {:ok, row} = AccountItems.add(account.id, 27)

      {packets, effects} = Items.take(ctx, row.id)

      assert [%ServerAccountItemRemove{id: id} | rest] = packets
      assert id == row.id
      assert List.last(rest) == %ServerAccountOperationResult{operation: 3, result: 0}
      assert Enum.any?(rest, &(&1.__struct__ == BezgelorProtocol.Packets.World.ServerItemAdd))
      assert effects == [:items_changed, {:redeemed, item_id}]
      assert AccountItems.list(account.id) == []
      assert Inventory.item_count(Inventory.load(ctx.character_id), item_id) == 1
    end

    test "a currency item grants the currency", %{ctx: ctx, account: account} do
      # AccountItem 85: 1 Omnibits (currency 6)
      {:ok, row} = AccountItems.add(account.id, 85)
      {packets, _} = Items.take(ctx, row.id)

      assert Enum.any?(packets, &match?(%ServerAccountCurrencyGrant{type: 6, new_amount: 1}, &1))
      assert Currencies.balances(account.id) == %{6 => 1}
    end

    test "an entitlement item adds to the entitlement", %{ctx: ctx, account: account} do
      # AccountItem 3: entitlement 2 x1 (account scope)
      {:ok, row} = AccountItems.add(account.id, 3)
      {packets, _} = Items.take(ctx, row.id)

      assert Enum.any?(packets, &match?(%ServerAccountEntitlement{entitlement_id: 2, count: 1}, &1))
      assert Entitlements.list_account(account.id) == %{2 => 1}
    end

    test "an entitlement at its maximum refuses and keeps the item", %{ctx: ctx, account: account} do
      # AccountItem 6: entitlement 4 x1 for the account (the row's scope), whose maximum is 1
      :ok = BezgelorDb.Entitlements.set_account(account.id, 4, 1)
      {:ok, row} = AccountItems.add(account.id, 6)

      assert {[%ServerAccountOperationResult{operation: 3, result: 14}], []} = Items.take(ctx, row.id)
      assert length(AccountItems.list(account.id)) == 1
    end

    test "an item whose entitlement is disabled is refused and kept", %{
      ctx: ctx,
      account: account
    } do
      # AccountItem 26: entitlement 10 x1, which Entitlement.tbl disables (flags 3).
      {:ok, row} = AccountItems.add(account.id, 26)

      assert {[%ServerAccountOperationResult{operation: 3, result: 1}], []} =
               Items.take(ctx, row.id)

      assert Enum.map(AccountItems.list(account.id), & &1.id) == [row.id]
      assert Entitlements.list_account(account.id) == %{}
    end

    test "another account's row or an unknown row is InvalidAccountItem", %{ctx: ctx} do
      other = create_account("other")
      {:ok, row} = AccountItems.add(other.id, 27)
      assert {[%ServerAccountOperationResult{operation: 3, result: 8}], []} = Items.take(ctx, row.id)
      assert {[%ServerAccountOperationResult{operation: 3, result: 8}], []} = Items.take(ctx, 99_999_999)
    end

    test "a row bound to another character can't be taken", %{ctx: ctx, account: account} do
      other_char = create_character!(account.id)
      {:ok, row} = AccountItems.add(account.id, 85, character_id: other_char.id)
      assert {[%ServerAccountOperationResult{result: 8}], []} = Items.take(ctx, row.id)
      assert length(AccountItems.list(account.id)) == 1
    end

    test "taking twice grants once", %{ctx: ctx, account: account} do
      {:ok, row} = AccountItems.add(account.id, 85)
      Items.take(ctx, row.id)
      assert {[%ServerAccountOperationResult{result: 8}], []} = Items.take(ctx, row.id)
      assert Currencies.balances(account.id) == %{6 => 1}
    end

    test "a prerequisite the server can evaluate is enforced; others are trusted to the client", %{ctx: ctx, account: account} do
      refute Items.evaluable?(39004)
      # AccountItem 2117's prerequisite 37733 is a Spell4Base-known check
      assert Items.evaluable?(37733)

      {:ok, row} = AccountItems.add(account.id, 88)
      {packets, _} = Items.take(ctx, row.id)
      assert List.last(packets) == %ServerAccountOperationResult{operation: 3, result: 0}
    end

    test "a full bag keeps the item and sends the client's inventory-full error", %{ctx: ctx, account: account} do
      model = Inventory.load(ctx.character_id)

      model =
        Enum.reduce(1..16, model, fn _, m ->
          case Inventory.add(m, 1131, 1) do
            {:ok, m} -> m
            {:error, _} -> m
          end
        end)

      {:ok, _} = Inventory.commit(model)
      {:ok, row} = AccountItems.add(account.id, 27)

      # GenericError ItemInventoryFull (0x1B), not the generic AccountOperationResult
      assert {[%ServerGenericError{error: 0x1B}], []} = Items.take(ctx, row.id)
      assert [%{id: id}] = AccountItems.list(account.id)
      assert id == row.id
    end

    test "an item whose bag slot was filled meanwhile goes to the next one", %{ctx: ctx, account: account} do
      cid = ctx.character_id
      BezgelorDb.WriteBehind.open_session(cid)
      on_exit(fn -> BezgelorDb.WriteBehind.close_session(cid) end)
      # The server holds the bags as empty; another writer fills the first slot.
      assert Inventory.items(Inventory.load(cid)) == []
      Repo.insert!(%InventoryItem{character_id: cid, item_id: 1131, slot: 0})
      {:ok, row} = AccountItems.add(account.id, 27)
      watch_gains(row)

      assert {packets, [:items_changed, {:redeemed, 17_193}]} = Items.take(ctx, row.id)
      assert %ServerAccountOperationResult{operation: 3, result: 0} = List.last(packets)
      assert AccountItems.list(account.id) == []

      stored = for i <- BezgelorDb.Inventory.get_items(cid), do: {i.slot, i.item_id}
      assert Enum.sort(stored) == [{0, 1131}, {1, 17_193}]
      assert Enum.sort(Enum.map(Inventory.items(Inventory.load(cid)), & &1.item_id)) == [1131, 17_193]

      # One gain on the event stream, as an account item.
      assert_received {[:bezgelor, :item, :acquired], %{item_id: 17_193, amount: 1, source: :account_item}}
      assert_received {[:bezgelor, :account, :item_taken], %{account_item_id: 27}}
      refute_received {[:bezgelor | _], _}
    end

    @tag :capture_log
    test "an item the database does not store is refused and kept", %{ctx: ctx, account: account} do
      refuse_writes!("inventory_items", "character_id", ctx.character_id)
      {:ok, row} = AccountItems.add(account.id, 27)

      assert_refused_and_kept(ctx, row)
      assert BezgelorDb.Inventory.get_items(ctx.character_id) == []

      # Once the database stores again, the same row can be taken.
      Repo.query!("DROP TRIGGER test_refuse_write ON inventory_items")
      assert {[%ServerAccountItemRemove{} | _], [:items_changed, _]} = Items.take(ctx, row.id)
      assert [%{item_id: 17_193}] = BezgelorDb.Inventory.get_items(ctx.character_id)
      assert AccountItems.list(account.id) == []
    end

    @tag :capture_log
    test "an entitlement the database does not store is refused and its item kept", %{ctx: ctx, account: account} do
      refuse_writes!("account_entitlements", "account_id", account.id)
      {:ok, row} = AccountItems.add(account.id, 3)

      assert_refused_and_kept(ctx, row)
      assert Entitlements.list_account(account.id) == %{}
    end

    @tag :capture_log
    test "a currency at its maximum refuses and keeps the item", %{ctx: ctx, account: account} do
      max = 9_223_372_036_854_775_807
      {:ok, ^max} = BezgelorDb.AccountCurrencies.set(account.id, 6, max, "test")
      {:ok, row} = AccountItems.add(account.id, 85)

      assert_refused_and_kept(ctx, row)
      assert Currencies.balances(account.id) == %{6 => max}
    end
  end

  describe "account items: pending, grants and the lists" do
    test "claiming moves a pending item to the account inventory", %{ctx: ctx, account: account} do
      {:ok, _} = AccountItems.add_pending(account.id, 27, transaction_id: "tx-1")

      assert {[
                %ServerPendingAccountItemRemove{transaction_id: "tx-1", redeemed: true},
                %ServerAccountItemAdd{item: %{account_item_id: 27}},
                %ServerAccountOperationResult{operation: 1, result: 0}
              ], []} = Items.claim(ctx, "tx-1")

      assert AccountItems.pending(account.id) == []
      assert length(AccountItems.list(account.id)) == 1
    end

    test "claiming an unknown or claimed item is AlreadyClaimed", %{ctx: ctx} do
      assert {[%ServerAccountOperationResult{operation: 1, result: 13}], []} = Items.claim(ctx, "nope")
    end

    test "grant and grant_pending send the add packets and check the table", %{account: account} do
      assert {:ok, [%ServerAccountItemAdd{item: %{account_item_id: 27}}]} = Items.grant(account.id, 27)
      assert {:ok, [%ServerPendingAccountItemAdd{item: %{account_item_id: 27}}]} = Items.grant_pending(account.id, 27)
      assert {:error, :unknown_item} = Items.grant(account.id, 9_999_999)
    end

    test "the login packets list the inventory, and the pending items when there are some", %{account: account} do
      assert [%{items: []}] = Items.initial_packets(account.id)
      {:ok, _} = Items.grant(account.id, 27)
      {:ok, _} = Items.grant_pending(account.id, 85)

      assert [%{items: [%{account_item_id: 27}]}, %{items: [%{account_item_id: 85}]}] =
               Items.initial_packets(account.id)
    end

    test "gifts and returns are refused", %{} do
      assert [%ServerAccountOperationResult{operation: 4, result: 16}] = Items.refuse_gift()
      assert [%ServerAccountOperationResult{operation: 2, result: 19}] = Items.refuse_return()
    end
  end

  # GenericFail, no effect, the same row still in the account inventory, and no gain on the event stream.
  defp assert_refused_and_kept(ctx, row) do
    watch_gains(row)

    assert {[%ServerAccountOperationResult{operation: 3, result: 1}], []} = Items.take(ctx, row.id)
    assert Enum.map(AccountItems.list(ctx.account_id), & &1.id) == [row.id]
    refute_received {[:bezgelor | _], _}
  end

  # The take, and the items and currencies it gives, as `{event, metadata}` messages.
  defp watch_gains(row) do
    test = self()
    name = "account-item-gains-#{row.id}"

    events = [
      [:bezgelor, :account, :item_taken],
      Bezgelor.Events.Taxonomy.telemetry_event(:item_acquired),
      Bezgelor.Events.Taxonomy.telemetry_event(:currency_changed)
    ]

    :telemetry.attach_many(name, events, fn event, _, meta, _ -> send(test, {event, meta}) end, nil)
    on_exit(fn -> :telemetry.detach(name) end)
  end

  # Every insert and update of `table` for this `id` fails in the database.
  defp refuse_writes!(table, column, id) do
    Repo.query!("""
    CREATE OR REPLACE FUNCTION test_refuse_write() RETURNS trigger AS $$
    BEGIN RAISE EXCEPTION 'refused by the test'; END $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER test_refuse_write BEFORE INSERT OR UPDATE ON #{table}
    FOR EACH ROW WHEN (NEW.#{column} = #{id}) EXECUTE FUNCTION test_refuse_write()
    """)
  end

  # A stack of `count` of an item put in the character's bags and committed; the item as loaded.
  defp bag_item(character_id, item_id, count) do
    {:ok, model} = character_id |> Inventory.load() |> Inventory.create(item_id, count)
    {:ok, _packets} = Inventory.commit(model)
    [item] = Enum.filter(Inventory.items(Inventory.load(character_id)), &(&1.item_id == item_id))
    item
  end
end
