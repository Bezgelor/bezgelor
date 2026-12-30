defmodule BezgelorWorld.Spell.ProgressionItemConcurrencyTest do
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1, create_character!: 2]

  alias BezgelorDb.{Achievements, ActionSets, Inventory, Repo, WriteBehind}
  alias BezgelorDb.Schema.{CharacterCurrency, InventoryItem}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Ability.Persistence

  alias BezgelorWorld.Handler.{
    InventoryHandler,
    ItemMoveHandler,
    ItemSplitHandler,
    VendorPurchaseHandler
  }

  alias BezgelorWorld.Inventory, as: WorldInventory
  alias BezgelorWorld.{TestHelpers, Vendor}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database

  # GenericError ItemUnknownItem
  @unknown_item 28
  @amp_power_upgrade 41_261
  @renowned_amp_power_upgrade 62_613
  @renowned_amp_completion 5997
  @merchant_gigax 55_030
  @wait 10_000

  setup tags do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    previous = Application.get_env(:bezgelor_world, :ability_store, :db)
    Application.put_env(:bezgelor_world, :ability_store, :db)
    account = create_account("progression_stack")

    on_exit(fn ->
      Application.put_env(:bezgelor_world, :ability_store, previous)
      Sandbox.unboxed_run(Repo, fn -> Repo.delete!(account) end)
    end)

    character = create_character!(account.id, %{level: 50})

    item =
      Repo.insert!(%InventoryItem{
        character_id: character.id,
        item_id: Map.get(tags, :upgrade_item, @amp_power_upgrade),
        slot: 0,
        quantity: 2,
        max_stack: 99
      })

    %{character: character, item: item}
  end

  @tag upgrade_item: @renowned_amp_power_upgrade
  test "a stale split cannot restore a spent one-time progression item or change its grant",
       %{character: %{id: id}, item: item} do
    before_grant = ActionSets.new_state()
    granted = %{before_grant | bonus_power: 1}
    session = %{session_data: %{character_id: id}}
    test = self()

    use = %{
      character_id: id,
      guid: item.id,
      completion_gate: %{id: @renowned_amp_completion, ids: [@renowned_amp_completion]}
    }

    assert {:ok, %{renown: 200_001}} = Inventory.modify_currency(id, :renown, 200_001)
    refute Achievements.get(id, @renowned_amp_completion)

    # Pause the real item, build and achievement transaction before commit.
    {progression, progression_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert {:ok, _receipt} = Persistence.edit_with_item(id, before_grant, granted, use)

          send(test, :progression_saved)
          await_commit()
        end)
      end)

    assert_receive :progression_saved, @wait

    {split, split_pid} =
      worker(fn -> ItemSplitHandler.handle(split_packet(item.id), session) end)

    # The old handler read two items, then blocked writing a source count of
    # one. The correction must not insert a destination from that stale read.
    wait_for_lock(split_pid, progression_pid)

    send(progression.pid, :commit)
    assert {:ok, :ok} = Task.await(progression, @wait)
    assert_refused(Task.await(split, @wait), session)

    assert [%{id: source, quantity: 1}] = upgrade_stacks(id, @renowned_amp_power_upgrade)
    assert source == item.id
    assert ActionSets.load(id) == granted

    assert %{date_completed: %DateTime{}, data0: 1} =
             Achievements.get(id, @renowned_amp_completion)

    assert Inventory.get_currency(id, :renown) == 200_001
  end

  test "if the split saves first, the progression grant spends the remaining source item",
       %{character: %{id: id}, item: item} do
    before_grant = ActionSets.new_state()
    granted = %{before_grant | bonus_power: 1}
    session = %{session_data: %{character_id: id}}
    test = self()

    {split, split_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert {:reply_multi_world_encrypted, packets, ^session} =
                   ItemSplitHandler.handle(split_packet(item.id), session)

          assert Enum.map(packets, &elem(&1, 0)) == [
                   :server_item_add,
                   :server_item_stack_count_update
                 ]

          send(test, :split_saved)
          await_commit()
        end)
      end)

    assert_receive :split_saved, @wait

    {progression, progression_pid} =
      worker(fn ->
        Persistence.edit_with_item(id, before_grant, granted, %{character_id: id, guid: item.id})
      end)

    wait_for_lock(progression_pid, split_pid)
    send(split.pid, :commit)

    assert {:ok, :ok} = Task.await(split, @wait)
    assert {:ok, _receipt} = Task.await(progression, @wait)
    assert [%{slot: 1, quantity: 1}] = upgrade_stacks(id)
    assert ActionSets.load(id) == granted
  end

  test "a merge cannot restore an item spent from its destination by a concurrent grant", context do
    assert_stale_merge_refused(context, :destination)
  end

  test "a merge cannot transfer an item spent from its source by a concurrent grant", context do
    assert_stale_merge_refused(context, :source)
  end

  test "buying an upgrade waits for a concurrent progression spend without restoring the item",
       %{character: %{id: id}, item: item} do
    before_grant = ActionSets.new_state()
    granted = %{before_grant | bonus_power: 1}
    {unit, session} =
      BezgelorWorld.VendorStand.stand(%{session_data: %{character_id: id}}, @merchant_gigax)
    test = self()
    {currency, _balance} = fund_gigax_purchase!(id)

    {progression, progression_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert {:ok, _receipt} =
                   Persistence.edit_with_item(id, before_grant, granted, %{character_id: id, guid: item.id})

          send(test, :progression_saved)
          await_commit()
        end)
      end)

    assert_receive :progression_saved, @wait

    {purchase, purchase_pid} = worker(fn -> purchase_upgrade(session, unit) end)

    wait_for_lock(purchase_pid, progression_pid)
    send(progression.pid, :commit)

    assert {:ok, :ok} = Task.await(progression, @wait)
    assert {:reply_multi_world_encrypted, packets, ^session} = Task.await(purchase, @wait)

    assert Enum.map(packets, &elem(&1, 0)) == [
             :server_combat_reward,
             :server_item_stack_count_update
           ]

    item_id = item.id
    assert [%{id: ^item_id, quantity: 2}] = upgrade_stacks(id)
    assert Inventory.get_currency(id, currency) == 1
    assert ActionSets.load(id) == granted
  end

  test "a concurrent merge invalidates a stale purchase without charging the wallet",
       %{character: %{id: id}, item: destination} do
    Repo.insert!(%InventoryItem{
      character_id: id,
      item_id: @amp_power_upgrade,
      slot: 1,
      quantity: 1,
      max_stack: 99
    })

    {currency, balance} = fund_gigax_purchase!(id)
    {unit, session} =
      BezgelorWorld.VendorStand.stand(%{session_data: %{character_id: id}}, @merchant_gigax)
    test = self()

    {merge, merge_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert {:reply_multi_world_encrypted, packets, ^session} =
                   ItemMoveHandler.handle(move_packet(1, 0), session)

          assert Enum.map(packets, &elem(&1, 0)) == [
                   :server_item_stack_count_update,
                   :server_item_delete
                 ]

          send(test, :merge_saved)
          await_commit()
        end)
      end)

    assert_receive :merge_saved, @wait
    {purchase, purchase_pid} = worker(fn -> purchase_upgrade(session, unit) end)

    # The merge locks the stack, but not the character. The purchase can
    # plan from the old count and must refuse once its guard sees the merge.
    wait_for_lock(purchase_pid, merge_pid)
    send(merge.pid, :commit)

    assert {:ok, :ok} = Task.await(merge, @wait)
    assert_refused(Task.await(purchase, @wait), session)

    destination_id = destination.id
    assert [%{id: ^destination_id, quantity: 3}] = upgrade_stacks(id)
    assert Inventory.get_currency(id, currency) == balance
  end

  test "loot received during a partial vendor sale keeps both the award and the credit", %{
    character: %{id: id}
  } do
    junk_id = 7437

    stack =
      Repo.insert!(%InventoryItem{
        character_id: id,
        item_id: junk_id,
        slot: 1,
        quantity: 5,
        max_stack: 100
      })

    {unit, session} =
      BezgelorWorld.VendorStand.stand(%{session_data: %{character_id: id}}, @merchant_gigax)
    test = self()
    assert :ok = WriteBehind.open_session(id)
    assert {:session, _, _} = Inventory.load_items(id)

    {sale, _} =
      worker(fn ->
        assert {:ok, _} = Vendor.open(@merchant_gigax, unit)

        InventoryHandler.run_vendor(session, "ClientSellItemToVendor", fn model ->
          {:ok, _, [{1, price}], _} = sale = Vendor.sell(model, %{location: 1, bag_index: 1}, 1)
          send(test, {:sale_planned, price})
          await_commit()
          sale
        end)
      end)

    assert_receive {:sale_planned, price}, @wait
    assert price > 0

    {loot, _} = worker(fn -> WorldInventory.add_loot(id, junk_id, 1, :loot) end)
    # Give the loot an opportunity to plan against the old stack while the sale is paused.
    loot_result = Task.yield(loot, 250)
    send(sale.pid, :commit)

    assert {:reply_multi_world_encrypted, _packets, ^session} = Task.await(sale, @wait)
    assert {:ok, [_]} = if(loot_result, do: elem(loot_result, 1), else: Task.await(loot, @wait))
    assert :ok = WriteBehind.flush(id)
    assert Repo.get!(InventoryItem, stack.id).quantity == 5
    assert Inventory.money(id)[1] == price
  end

  # A change planned from a stack that has moved on is refused, and the player is told so (ServerItemError).
  defp assert_refused(answer, session) do
    assert {:reply_multi_world_encrypted, [server_item_error: error], ^session} = answer
    assert <<0::little-64, @unknown_item::little-32>> = error
  end

  defp fund_gigax_purchase!(id) do
    [{currency_id, price}] =
      Enum.filter(Vendor.buy_price(@amp_power_upgrade), fn {type, amount} ->
        type != 0 and amount > 0
      end)

    currency = Inventory.currency_field(currency_id)
    assert currency in CharacterCurrency.currency_fields()
    assert Vendor.buy_stack_count(@amp_power_upgrade) == 1

    balance = price + 1
    assert {:ok, %{^currency => ^balance}} = Inventory.modify_currency(id, currency, balance)

    {currency, balance}
  end

  defp purchase_upgrade(session, unit) do
    assert {:ok, %{items: stock}} = Vendor.open(@merchant_gigax, unit)
    assert %{index: index} = Enum.find(stock, &(&1.item_id == @amp_power_upgrade))

    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(index)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.to_binary()

    VendorPurchaseHandler.handle(packet, session)
  end

  defp assert_stale_merge_refused(%{character: %{id: id}, item: destination}, spent_stack) do
    # The source is inserted after the destination so the guarded lookup sees
    # the changed row in each position of its ID lock order across the tests.
    if spent_stack == :source do
      destination |> InventoryItem.stack_changeset(%{quantity: 1}) |> Repo.update!()
    end

    source =
      Repo.insert!(%InventoryItem{
        character_id: id,
        item_id: @amp_power_upgrade,
        slot: 1,
        quantity: if(spent_stack == :source, do: 2, else: 1),
        max_stack: 99
      })

    assert destination.id < source.id
    spent = if spent_stack == :source, do: source, else: destination
    before_grant = ActionSets.new_state()
    granted = %{before_grant | bonus_power: 1}
    session = %{session_data: %{character_id: id}}
    packet = move_packet(1, 0)
    test = self()

    {progression, progression_pid} =
      worker(fn ->
        Repo.transaction(fn ->
          assert {:ok, _receipt} =
                   Persistence.edit_with_item(id, before_grant, granted, %{character_id: id, guid: spent.id})

          send(test, :progression_saved)
          await_commit()
        end)
      end)

    assert_receive :progression_saved, @wait
    {merge, merge_pid} = worker(fn -> ItemMoveHandler.handle(packet, session) end)

    # The move read the old counts before it reached the locked stack. The
    # grant commits while it waits, invalidating the planned merge.
    wait_for_lock(merge_pid, progression_pid)
    send(progression.pid, :commit)

    assert {:ok, :ok} = Task.await(progression, @wait)
    assert_refused(Task.await(merge, @wait), session)

    assert Enum.map(upgrade_stacks(id), &{&1.id, &1.quantity}) == [
             {destination.id, 1},
             {source.id, 1}
           ]

    assert ActionSets.load(id) == granted

    # A fresh merge of the remaining stacks succeeds without changing the total.
    assert {:reply_multi_world_encrypted, packets, ^session} =
             ItemMoveHandler.handle(packet, session)

    assert Enum.map(packets, &elem(&1, 0)) == [
             :server_item_stack_count_update,
             :server_item_delete
           ]

    assert [%{slot: 0, quantity: 2}] = upgrade_stacks(id)
    assert ActionSets.load(id) == granted
  end

  defp upgrade_stacks(id, item_id \\ @amp_power_upgrade) do
    id |> Inventory.get_items() |> Enum.filter(&(&1.item_id == item_id))
  end

  defp split_packet(source) do
    PacketWriter.new()
    |> PacketWriter.write_uint64(source)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.write_uint32(1)
    |> PacketWriter.to_binary()
  end

  defp move_packet(from_slot, to_slot) do
    PacketWriter.new()
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(from_slot)
    |> PacketWriter.write_bits(1, 9)
    |> PacketWriter.write_uint32(to_slot)
    |> PacketWriter.to_binary()
  end

  defp worker(fun) do
    test = self()

    task =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(test, {:backend, self(), backend})
        fun.()
      end)

    pid = task.pid
    assert_receive {:backend, ^pid, backend}, @wait
    {task, backend}
  end

  defp wait_for_lock(waiting, blocking) do
    assert waiting != blocking

    TestHelpers.wait_until(fn ->
      Repo.query!("SELECT $2::int = ANY(pg_blocking_pids($1::int))", [waiting, blocking]).rows ==
        [[true]]
    end, @wait)
  end

  defp await_commit do
    receive do
      :commit -> :ok
    after
      @wait -> flunk("transaction was not released")
    end
  end
end
