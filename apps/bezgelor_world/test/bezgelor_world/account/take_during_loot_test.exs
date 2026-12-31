defmodule BezgelorWorld.Account.TakeDuringLootTest do
  @moduledoc """
  An item taken from the account inventory while something else fills the same character's bags:
  both items are in the bags, and the account item is gone only then.

  Real concurrency, on separate database connections (the sandbox is in auto mode for this module;
  the rows are committed, then deleted).
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{AccountItems, Characters, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Schema.{Account, Character, InventoryItem, Realm}
  alias BezgelorProtocol.Packets.World.ServerAccountOperationResult
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Inventory

  @moduletag :database
  @moduletag timeout: 120_000

  # AccountItem 27 gives this Item2.
  @account_item 27
  @given 17_193
  @looted 12_631

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in Realm, select: r.id))
    %{character: character, account: account} = BezgelorWorld.MailFixtures.player("Taker")
    id = character.id
    WriteBehind.open_session(id)

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
      WriteBehind.flush(id)
      WriteBehind.close_session(id)
      Repo.delete_all(from(c in Character, where: c.id == ^id))
      Repo.delete_all(from(a in Account, where: a.id == ^account.id))
      Repo.delete_all(from(r in Realm, where: r.id not in ^realms_before))
      Ecto.Adapters.SQL.Sandbox.mode(Repo, :manual)
    end)

    {:ok, id: id, ctx: %{account_id: account.id, character_id: id, character: character}}
  end

  defp count(id, item_id), do: Inventory.item_count(Inventory.load(id), item_id)

  # What the zone does for a kill: experience, credits, an item for a new slot.
  defp kill(id) do
    WriteBehind.enqueue(id, :character, fn -> Characters.set_experience(id, 500, 10) end,
      what: "experience"
    )

    {:ok, _} = DbInventory.add_currency_behind(id, :gold, 25)
    {:ok, _} = Inventory.add_loot(id, @looted, 1, :loot)
  end

  test "loot that comes after the bags were read", %{id: id, ctx: ctx} do
    {:ok, row} = AccountItems.add(ctx.account_id, @account_item)

    # Another connection holds the account item's row: the take has read the bags and waits.
    holder =
      hold(fn ->
        Repo.query!("SELECT 1 FROM account_items WHERE id = $1 FOR UPDATE", [row.id])
      end)

    take = Task.async(fn -> Items.take(ctx, row.id) end)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    kill = Task.async(fn -> kill(id) end)
    # Until the kill is queued, or its loot waits for the take.
    queued = Task.yield(kill, 300)
    send(holder.pid, :release)

    assert {:ok, :ok} = Task.await(holder)
    {packets, effects} = Task.await(take, 30_000)
    queued || Task.await(kill, 30_000)
    :ok = WriteBehind.flush(id)

    assert {count(id, @given), count(id, @looted), AccountItems.list(ctx.account_id)} ==
             {1, 1, []}

    assert List.last(packets) == %ServerAccountOperationResult{operation: 3, result: 0}
    assert effects == [:items_changed, {:redeemed, @given}]
    assert %{total_xp: 500} = Characters.get_character(id)
  end

  test "an item that another exchange of the character has not committed yet", %{id: id, ctx: ctx} do
    {:ok, row} = AccountItems.add(ctx.account_id, @account_item)

    # A trade or a mail on another connection: the character's row, then the first bag slot.
    holder =
      hold(fn ->
        :ok = Characters.lock_for_write(id)
        Repo.insert!(%InventoryItem{character_id: id, item_id: @looted, slot: 0})
        DbInventory.items_changed([id])
      end)

    take = Task.async(fn -> Items.take(ctx, row.id) end)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    send(holder.pid, :release)

    assert {:ok, :ok} = Task.await(holder)
    assert {_packets, [:items_changed, {:redeemed, @given}]} = Task.await(take, 30_000)

    assert {count(id, @given), count(id, @looted), AccountItems.list(ctx.account_id)} ==
             {1, 1, []}
  end

  test "a take and a kill at the same time, forty times", %{id: id, ctx: ctx} do
    for round <- 1..40 do
      Repo.delete_all(from(i in InventoryItem, where: i.character_id == ^id))
      DbInventory.items_changed([id])
      Inventory.load(id)
      {:ok, row} = AccountItems.add(ctx.account_id, @account_item)

      take = Task.async(fn -> Items.take(ctx, row.id) end)
      Process.sleep(rem(round, 4))
      kill(id)
      Task.await(take, 30_000)
      :ok = WriteBehind.flush(id)

      assert {round, count(id, @given), count(id, @looted), AccountItems.list(ctx.account_id)} ==
               {round, 1, 1, []}
    end
  end

  # Runs `fun` in a transaction on another connection, which stays open until it gets `:release`.
  defp hold(fun) do
    test = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          fun.()
          send(test, :held)
          receive(do: (:release -> :ok))
        end)
      end)

    assert_receive :held, 10_000
    holder
  end

  defp await_lock_wait(deadline) do
    %{rows: [[n]]} =
      Repo.query!(
        "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      n > 0 ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("the take never waited for the account item")

      true ->
        Process.sleep(10) && await_lock_wait(deadline)
    end
  end
end
