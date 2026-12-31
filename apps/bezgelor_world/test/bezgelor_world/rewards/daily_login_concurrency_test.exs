defmodule BezgelorWorld.Rewards.DailyLoginConcurrencyTest do
  @moduledoc """
  A daily login claim while something else fills the same character's bags, and one whose process
  ends before its rewards are stored: every day is in the bags or still waiting.

  Real concurrency, on separate database connections (the sandbox is in auto mode for this module;
  the rows are committed, then deleted).
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{AccountItems, Characters, DailyLogins, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Schema.{Account, Character, InventoryItem, Realm}
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Rewards.DailyLogin

  @moduletag :database
  @moduletag timeout: 120_000

  # Day 1 gives this Item2.
  @reward 83_615
  @looted 12_631

  setup do
    Ecto.Adapters.SQL.Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in Realm, select: r.id))
    %{character: character, account: account} = BezgelorWorld.MailFixtures.player("Daily")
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

  test "a claim and a kill's loot at the same time, forty times", %{id: id, ctx: ctx} do
    for round <- 1..40 do
      first_day_waiting(ctx)
      claim = Task.async(fn -> DailyLogin.claim(ctx) end)
      Process.sleep(rem(round, 4))
      kill(id)
      Task.await(claim, 30_000)
      :ok = WriteBehind.flush(id)

      assert {round, where_is_it(ctx), count(id, @looted)} == {round, :bags, 1}
    end
  end

  test "a kill that is queued but not written yet", %{id: id, ctx: ctx} do
    first_day_waiting(ctx)
    WriteBehind.enqueue(id, :inventory, fn -> Process.sleep(200) end, what: "a slow write")
    kill(id)
    assert WriteBehind.pending(id) == 3

    # The kill's experience needs the character's row, which the claim locks: it is written first.
    {us, _} = :timer.tc(fn -> DailyLogin.claim(ctx) end)
    assert us < 5_000_000
    :ok = WriteBehind.flush(id)
    DbInventory.items_changed([id])
    assert {where_is_it(ctx), count(id, @looted)} == {:bags, 1}
  end

  test "an item another exchange of the character has not committed yet", %{id: id, ctx: ctx} do
    first_day_waiting(ctx)

    # A trade or a mail on another connection: the character's row, then the first bag slot.
    holder =
      hold(fn ->
        :ok = Characters.lock_for_write(id)
        Repo.insert!(%InventoryItem{character_id: id, item_id: @looted, slot: 0})
        DbInventory.items_changed([id])
      end)

    claim = Task.async(fn -> DailyLogin.claim(ctx) end)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    release(holder)
    Task.await(claim, 30_000)

    assert {where_is_it(ctx), count(id, @looted)} == {:bags, 1}
  end

  test "a claim whose process ends before the reward is stored leaves the day waiting",
       %{id: id, ctx: ctx} do
    first_day_waiting(ctx)

    # The item refers to its character, so its insert waits for a row that may be deleted.
    holder =
      hold(fn -> Repo.query!("SELECT 1 FROM characters WHERE id = $1 FOR UPDATE", [id]) end)

    {:ok, claim} = Task.start(fn -> DailyLogin.claim(ctx) end)
    await_lock_wait(System.monotonic_time(:millisecond) + 10_000)
    ref = Process.monitor(claim)
    Process.exit(claim, :kill)
    assert_receive {:DOWN, ^ref, _, _, :killed}, 5_000
    release(holder)

    assert where_is_it(ctx) == :waiting
    DailyLogin.claim(ctx)
    assert where_is_it(ctx) == :bags
  end

  # What the zone does for a kill: experience, and an item for a new slot.
  defp kill(id) do
    WriteBehind.enqueue(id, :character, fn -> Characters.set_experience(id, 500, 10) end,
      what: "experience"
    )

    {:ok, _} = Inventory.add_loot(id, @looted, 1, :loot)
  end

  defp first_day_waiting(ctx) do
    Repo.delete_all(from(i in InventoryItem, where: i.character_id == ^ctx.character_id))
    DbInventory.items_changed([ctx.character_id])
    Inventory.load(ctx.character_id)

    DailyLogins.set(ctx.account_id, %{
      total_days: 1,
      claimed_through: 0,
      last_login_on: Date.utc_today()
    })
  end

  # Where day 1's reward is; `:lost` when it is claimed and nowhere.
  defp where_is_it(ctx) do
    waiting = DailyLogin.available(DailyLogins.get(ctx.account_id))

    case {waiting, count(ctx.character_id, @reward), length(AccountItems.list(ctx.account_id))} do
      {1, 0, 0} -> :waiting
      {0, 1, 0} -> :bags
      {0, 0, 1} -> :account_inventory
      {0, 0, 0} -> :lost
      more -> more
    end
  end

  defp count(id, item_id), do: Inventory.item_count(Inventory.load(id), item_id)

  # Runs `fun` in a transaction on another connection, which stays open until `release/1`.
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

  defp release(holder) do
    send(holder.pid, :release)
    assert {:ok, :ok} = Task.await(holder)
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
        flunk("the claim never waited for the row")

      true ->
        Process.sleep(10) && await_lock_wait(deadline)
    end
  end
end
