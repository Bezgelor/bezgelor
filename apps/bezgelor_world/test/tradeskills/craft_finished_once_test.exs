defmodule BezgelorWorld.Tradeskills.CraftFinishedOnceTest do
  @moduledoc """
  A craft paid for at its start (`Crafting.start/2`) makes its item once, whatever comes at the same moment and
  wherever the process that finishes it ends. Real concurrency: every process has its own connection (the sandbox is in
  auto mode for this module; the rows are committed, then deleted).
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias Bezgelor.Events.TestHelpers, as: Events
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorDb.Schema.{Account, Character, InventoryItem}
  alias BezgelorDb.Tradeskills, as: Stored
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{Crafting, Inventory, Tradeskills}
  alias BezgelorData.Tradeskills, as: Data
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag timeout: 120_000

  # Cooking 1098: 2 Shellark Meat and 2 Stoutroot make 3 of item 18520.
  @cooking 2
  @schematic 1098
  @meat 14_266
  @root 15_482
  @dish 18_520
  # A tier 1 cooking additive.
  @additive 17_194
  @wait 10_000

  setup do
    Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in BezgelorDb.Schema.Realm, select: r.id))
    p = BezgelorWorld.MailFixtures.player("Cook")
    id = p.character.id

    on_exit(fn ->
      Sandbox.mode(Repo, :auto)
      WriteBehind.flush(id)
      Repo.delete_all(from(c in Character, where: c.id == ^id))
      Repo.delete_all(from(a in Account, where: a.id == ^p.account.id))
      Repo.delete_all(from(r in BezgelorDb.Schema.Realm, where: r.id not in ^realms_before))
      Sandbox.mode(Repo, :manual)
    end)

    Tradeskills.enter_world(id, 50)
    {:ok, _} = Tradeskills.teach_schematic(id, @schematic, :admin)
    for item <- [@meat, @root], do: give(id, item, 4)

    ctx = %{
      character: %{id: id, name: p.character.name, level: 10},
      session: %{},
      station_check: fn _, _, _ -> true end
    }

    {:ok, id: id, ctx: ctx}
  end

  defp give(id, item_id, count) do
    {:ok, model} = id |> Inventory.load() |> Inventory.create(item_id, count, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp bank(id, item_id, count) do
    {:ok, model} = id |> Inventory.load() |> Inventory.create(item_id, count, :admin, location: 2)
    {:ok, _} = Inventory.commit(model)
  end

  defp stored(id, item),
    do: Enum.sum(for(i <- Db.get_items(id), i.item_id == item, do: i.quantity))

  defp running(id), do: Stored.crafting_state(id).current_craft
  defp xp(id), do: Enum.find(Tradeskills.list(id), &(&1.tradeskill_id == @cooking)).xp

  defp start(ctx),
    do: Crafting.start(ctx, %{schematic_id: @schematic, station_unit_id: 1, catalyst_item_id: 0})

  defp finish(ctx),
    do: Crafting.complete(ctx, :grid, %{schematic_id: @schematic, station_unit_id: 1})

  # The character's row held by somebody else, so that everything started now has read what it reads before the lock.
  defp held(id, fun) do
    test = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          Stored.lock_character!(id)
          send(test, :held)
          assert_receive :let_go, 30_000
        end)
      end)

    assert_receive :held, @wait
    tasks = fun.()
    send(holder.pid, :let_go)
    Task.await(holder, @wait)
    Task.await_many(tasks, @wait)
  end

  defp waiting(count, deadline \\ System.monotonic_time(:millisecond) + @wait) do
    %{rows: rows} =
      Repo.query!(
        "SELECT pid FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      length(rows) >= count ->
        :ok

      System.monotonic_time(:millisecond) > deadline ->
        flunk("#{length(rows)} of #{count} wait for a lock")

      true ->
        Process.sleep(20) && waiting(count, deadline)
    end
  end

  test "two finishes at the same moment make the item once", %{id: id, ctx: ctx} do
    Events.subscribe([:craft_completed])
    {:ok, _} = start(ctx)

    results =
      held(id, fn ->
        tasks = for _ <- 1..2, do: Task.async(fn -> finish(ctx) end)
        waiting(2)
        tasks
      end)

    assert [{:error, :no_craft}, {:ok, packets}] = Enum.sort_by(results, &elem(&1, 0))
    assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true, item_id: @dish}, &1))
    assert {stored(id, @dish), stored(id, @meat), stored(id, @root)} == {3, 2, 2}
    assert running(id) == nil

    # The other one's window gets its finish, without a craft to go on with.
    assert [%P.ServerCraftingFinish{pass: false}] =
             Crafting.refused_completion(id, @schematic, :no_craft)

    # One craft's experience, one event.
    assert xp(id) == BezgelorWorld.Tradeskills.Rules.craft_xp(Data.schematic(@schematic), :pass)
    assert_received {:event, :craft_completed, %{character_id: ^id}}
    refute_received {:event, :craft_completed, %{character_id: ^id}}
  end

  test "the stored craft goes together with the item it makes", %{
    id: id,
    ctx: ctx
  } do
    {:ok, _} = start(ctx)
    test = self()
    handler = "craft-cut-#{id}"

    # Its first query outside a transaction after the item was written: what was not saved with the item is lost.
    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _, _, %{query: query}, _ ->
        if Process.get(:cut_me) do
          if query =~ ~s(INSERT INTO "inventory_items"), do: Process.put(:stored, true)
          if Process.get(:stored) && !Repo.in_transaction?(), do: Process.exit(self(), :kill)
        end
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach(handler) end)

    {pid, ref} =
      spawn_monitor(fn ->
        Process.put(:cut_me, true)
        send(test, {:done, finish(ctx)})
      end)

    assert_receive {:DOWN, ^ref, :process, ^pid, :killed}, @wait
    refute_received {:done, _}
    assert stored(id, @dish) == 3
    WriteBehind.invalidate(id, :inventory)

    assert {:error, :no_craft} = finish(ctx)
    assert {stored(id, @dish), running(id)} == {3, nil}
  end

  test "a refused finish keeps the craft", %{id: id, ctx: ctx} do
    {:ok, _} = start(ctx)
    paid = running(id)
    assert %{"paid" => true} = paid
    # The bags full: the 16 slots hold the two stacks of materials and 14 more.
    for _ <- 1..14, do: give(id, 1, 1)
    assert {:error, :item_inventory_full} = finish(ctx)
    assert running(id) == paid

    assert %P.ServerCraftingCurrentCraft{schematic_id: @schematic} =
             List.last(Crafting.refused_completion(id, @schematic, :item_inventory_full))
  end

  test "an additive that comes as the craft is finished does not bring it back", %{
    id: id,
    ctx: ctx
  } do
    {:ok, _} = start(ctx)

    [finished, added] =
      held(id, fn ->
        first = Task.async(fn -> finish(ctx) end)
        waiting(1)
        second = Task.async(fn -> Crafting.add_additive(ctx, %{additive_item_id: @additive}) end)
        waiting(2)
        [first, second]
      end)

    assert {:ok, _} = finished
    assert added == {:error, :no_craft}
    assert running(id) == nil
    assert {:error, :no_craft} = finish(ctx)
    assert stored(id, @dish) == 3
  end

  test "two starts at the same moment take the materials of one craft", %{id: id, ctx: ctx} do
    results =
      held(id, fn ->
        tasks = for _ <- 1..2, do: Task.async(fn -> start(ctx) end)
        waiting(2)
        tasks
      end)

    assert [{:error, :craft_in_progress}, {:ok, _}] = Enum.sort_by(results, &elem(&1, 0))
    assert {stored(id, @meat), stored(id, @root)} == {2, 2}
    assert %{"paid" => true} = running(id)
  end

  # An auto-craft: 2 of 78093 and 1 of 78096 make 1 of 78250.
  @work_order 3_526
  @sign 78_093
  @flux 78_096
  @rune 78_250

  test "two work orders at the same moment do not pay with the same materials of the bank", %{
    id: id,
    ctx: ctx
  } do
    bank(id, @sign, 2)
    bank(id, @flux, 1)
    ctx = put_in(ctx.character.level, 50)
    order = %{spellcast_id: 1, station_unit_id: 1, schematic_id: @work_order, count: 1}

    results =
      held(id, fn ->
        tasks = for _ <- 1..2, do: Task.async(fn -> Crafting.auto_craft(ctx, order) end)
        waiting(2)
        tasks
      end)

    assert [{:error, :missing_materials}, {:ok, _}] = Enum.sort_by(results, &elem(&1, 0))
    assert {stored(id, @sign), stored(id, @flux), stored(id, @rune)} == {0, 0, 1}
  end

  # The stack is held by somebody else as the craft comes to take from it, and is a smaller one when they let go.
  test "materials that leave the bank after the craft looked are not paid with, and nothing is taken",
       %{id: id, ctx: ctx} do
    bank(id, @sign, 2)
    bank(id, @flux, 1)
    ctx = put_in(ctx.character.level, 50)
    order = %{spellcast_id: 1, station_unit_id: 1, schematic_id: @work_order, count: 1}
    row = from(i in InventoryItem, where: i.character_id == ^id and i.item_id == @sign)
    test = self()

    holder =
      Task.async(fn ->
        Repo.transaction(fn ->
          [_] = Repo.all(from(i in row, lock: "FOR UPDATE"))
          send(test, :held)
          assert_receive :let_go, 30_000
          Repo.update_all(row, set: [quantity: 1])
        end)
      end)

    assert_receive :held, @wait
    craft = Task.async(fn -> Crafting.auto_craft(ctx, order) end)
    waiting(1)
    send(holder.pid, :let_go)
    assert {:ok, {1, _}} = Task.await(holder, @wait)

    assert {:error, :stale_stack} = Task.await(craft, @wait)
    assert {stored(id, @sign), stored(id, @flux), stored(id, @rune)} == {1, 1, 0}

    assert [%P.ServerCraftingFinish{pass: false}, %ServerChat{text: "Your items changed" <> _}] =
             Crafting.refused_auto_craft(@work_order, :stale_stack)
  end
end
