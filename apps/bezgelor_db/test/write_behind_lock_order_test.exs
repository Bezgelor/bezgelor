defmodule BezgelorDb.WriteBehindLockOrderTest do
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1, create_character!: 2, delete_account!: 1]

  import ExUnit.CaptureLog

  alias BezgelorDb.{Characters, Inventory, Paths, Repo, Tradeskills, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 5_000

  setup do
    # Commit fixtures and give each actor its own PostgreSQL connection.
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("write_behind_locks")
    previous = Application.get_env(:bezgelor_db, :write_behind)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_db, :write_behind, previous),
        else: Application.delete_env(:bezgelor_db, :write_behind)

      Sandbox.unboxed_run(Repo, fn -> delete_account!(account.id) end)
    end)

    Application.put_env(:bezgelor_db, :write_behind, batch_max_ms: 2 * @wait)
    %{character: create_character!(account.id, %{level: 10})}
  end

  test "a queued credit commits before the writer waits on the character row", %{character: c} do
    assert {:ok, %{gold: 100}} = Inventory.modify_currency(c.id, :gold, 100)

    assert_releases_first_lock(
      c.id,
      :currency,
      fn -> assert {:ok, 125} = Inventory.add_currency_behind(c.id, :gold, 25) end,
      :character,
      fn -> Characters.set_experience(c.id, 400, 10) end,
      fn ->
        Repo.query!(
          "SELECT id FROM character_currencies WHERE character_id = $1 FOR NO KEY UPDATE NOWAIT",
          [c.id],
          mode: :savepoint
        )
      end
    )

    assert Inventory.get_currency(c.id, :gold) == 125
    assert Characters.get_character(c.id).total_xp == 400
  end

  test "a queued stack merge commits before the writer waits on an active path update",
       %{character: c} do
    stack =
      Repo.insert!(%InventoryItem{
        character_id: c.id,
        item_id: 1,
        slot: 0,
        quantity: 1,
        max_stack: 99
      })

    assert_releases_first_lock(
      c.id,
      :inventory,
      fn ->
        :ok =
          WriteBehind.enqueue(c.id, :inventory, fn ->
            Inventory.apply_changes([{:quantity, stack, 2}])
          end)
      end,
      :paths,
      fn -> Paths.set_active_path(c.id, 3) end,
      fn ->
        Repo.query!(
          "SELECT id FROM inventory_items WHERE id = $1 FOR NO KEY UPDATE NOWAIT",
          [stack.id],
          mode: :savepoint
        )
      end
    )

    assert Repo.get!(InventoryItem, stack.id).quantity == 2
    assert Characters.get_character(c.id).active_path == 3
  end

  # A craft holds the character row and then takes from the slots.
  test "a queued material commits before the writer waits on the character row", %{character: c} do
    :ok = Tradeskills.put_satchel(c.id, %{14_426 => 3})

    assert_releases_first_lock(
      c.id,
      :satchel,
      fn ->
        :ok =
          WriteBehind.enqueue(c.id, :satchel, fn ->
            Tradeskills.change_satchel(c.id, %{14_426 => 2})
          end)
      end,
      :character,
      fn -> Characters.set_experience(c.id, 400, 10) end,
      fn ->
        Repo.query!(
          "SELECT amount FROM character_supply_satchel WHERE character_id = $1 FOR NO KEY UPDATE NOWAIT",
          [c.id],
          mode: :savepoint
        )
      end
    )

    assert %{14_426 => 5} = Tradeskills.stored_satchel(c.id)
    assert Characters.get_character(c.id).total_xp == 400
  end

  test "changes of the same items take their rows in one order, whatever order they come in", %{character: c} do
    [low, high] =
      for slot <- [1, 2] do
        Repo.insert!(%InventoryItem{character_id: c.id, item_id: 1, slot: slot, quantity: 1, max_stack: 99})
      end

    test = self()

    holder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(fn ->
          lock_item!(low)
          send(test, {:holds, backend_pid()})

          receive do
            :take_the_other -> lock_item!(high)
          after
            @wait * 2 -> Repo.rollback(:holder_timeout)
          end
        end)
      end)

    assert_receive {:holds, holding}, @wait

    writer =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        send(test, {:writes, backend_pid()})
        Inventory.apply_changes([{:quantity, high, 3}, {:quantity, low, 2}])
      end)

    assert_receive {:writes, writing}, @wait
    assert wait_for_lock(writing, holding, System.monotonic_time(:millisecond) + @wait)

    send(holder.pid, :take_the_other)
    assert {:ok, %{num_rows: 1}} = Task.await(holder, @wait)
    assert {:ok, _} = Task.await(writer, @wait)
    assert Repo.get!(InventoryItem, low.id).quantity == 2
    assert Repo.get!(InventoryItem, high.id).quantity == 3
  end

  defp lock_item!(%{id: id}),
    do: Repo.query!("SELECT id FROM inventory_items WHERE id = $1 FOR NO KEY UPDATE NOWAIT", [id])

  describe "a request PostgreSQL ends for its locks" do
    test "is refused at once, with nothing written", %{character: c} do
      test = self()

      pay = fn ->
        {:ok, _} = Inventory.modify_currency(c.id, :gold, 100)
        send(test, :tried)
        deadlock!()
      end

      log =
        capture_log(fn -> assert {:error, :timeout} = WriteBehind.transaction(c.id, pay) end)

      assert log =~ "refused"
      assert_received :tried
      refute_received :tried
      assert Inventory.get_currency(c.id, :gold) == 0
    end

    test "inside an open transaction the error is the caller's", %{character: c} do
      test = self()

      inner = fn ->
        send(test, :tried)
        deadlock!()
      end

      assert_raise Postgrex.Error, fn ->
        Repo.transaction(fn -> WriteBehind.after_flush(c.id, inner) end)
      end

      assert_received :tried
      refute_received :tried
    end

    test "another error is raised as before", %{character: c} do
      test = self()

      wrong = fn ->
        send(test, :tried)
        Repo.query!("SELECT 1 / 0")
      end

      assert_raise Postgrex.Error, fn -> WriteBehind.transaction(c.id, wrong) end
      assert_received :tried
      refute_received :tried
    end
  end

  defp deadlock!,
    do: Repo.query!("DO $$ BEGIN RAISE EXCEPTION 'waited in a circle' USING ERRCODE = 'deadlock_detected'; END $$")

  # Both are of the wallet's lock group, so the writer puts them in one batch. The renown job must not
  # take the character row there: the foreground write below holds it, and takes the wallet next.
  test "queued gold and renown in one batch wait for nobody who holds the character row", %{
    character: c
  } do
    assert {:ok, %{gold: 100}} = Inventory.modify_currency(c.id, :gold, 100)

    {holder, _backend} =
      hold_character(c.id, fn ->
        Repo.query!(
          "SELECT gold, renown FROM character_currencies WHERE character_id = $1 FOR NO KEY UPDATE NOWAIT",
          [c.id],
          mode: :savepoint
        )
      end)

    {owner, writer, _backend} = gated_writer(c.id, :currency)

    try do
      assert {:ok, 125} = Inventory.add_currency_behind(c.id, :gold, 25)

      :ok =
        WriteBehind.enqueue(c.id, :currency, fn ->
          with {:ok, 60, 60} <- Inventory.add_renown(c.id, 60, ~D[2026-12-27]), do: :ok
        end)

      send(writer, :write_batch)
      assert :ok = WriteBehind.flush(c.id, :all, @wait)

      send(holder.pid, :try_first_lock)
      assert {:ok, %{rows: [[125, 60]]}} = Task.await(holder, @wait)
    after
      send(writer, :write_batch)
      send(holder.pid, :try_first_lock)
      send(owner.pid, :release_owner)
      Task.await(owner, @wait)
    end
  end

  defp assert_releases_first_lock(
         cid,
         first_tag,
         enqueue_first,
         second_tag,
         second_job,
         lock_first
       ) do
    {holder, holder_backend} = hold_character(cid, lock_first)
    {owner, writer, writer_backend} = gated_writer(cid, first_tag)

    try do
      enqueue_first.()
      :ok = WriteBehind.enqueue(cid, second_tag, second_job)
      send(writer, :write_batch)

      assert writer_backend != holder_backend

      assert wait_for_lock(
               writer_backend,
               holder_backend,
               System.monotonic_time(:millisecond) + @wait
             )

      # The writer is blocked on the character row. The foreground transaction
      # must be able to take the wallet or stack without waiting back on it.
      send(holder.pid, :try_first_lock)
      assert {:ok, %{num_rows: 1}} = Task.await(holder, @wait)
    after
      send(writer, :write_batch)
      send(holder.pid, :try_first_lock)

      try do
        assert :ok = WriteBehind.flush(cid, :all, @wait)
      after
        send(owner.pid, :release_owner)
        Task.await(owner, @wait)
      end
    end
  end

  # A foreground transaction that holds the character row until it is told to run `lock_first`.
  defp hold_character(cid, lock_first) do
    test = self()

    holder =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        Repo.transaction(fn ->
          :ok = Characters.lock_for_write(cid)
          send(test, {:character_locked, backend_pid()})

          receive do
            :try_first_lock ->
              try do
                lock_first.()
              rescue
                error in Postgrex.Error -> Repo.rollback(error.postgres.code)
              end
          after
            @wait * 2 -> Repo.rollback(:holder_timeout)
          end
        end)
      end)

    assert_receive {:character_locked, holder_backend}, @wait
    {holder, holder_backend}
  end

  # The character's writer, held in a first job of `tag` until it is sent `:write_batch`.
  defp gated_writer(cid, tag) do
    test = self()

    # The writer inherits this checkout, which is distinct from those of the
    # test and the foreground transaction. Keep the owner until the flush.
    owner =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)

        :ok =
          WriteBehind.enqueue(cid, tag, fn ->
            send(test, {:writer_gated, self(), backend_pid()})

            receive do
              :write_batch -> :ok
            after
              @wait -> {:error, :writer_gate_timeout}
            end
          end)

        receive do
          :release_owner -> :ok
        after
          @wait * 3 -> flunk("the writer's checkout was not released")
        end
      end)

    assert_receive {:writer_gated, writer, writer_backend}, @wait
    {owner, writer, writer_backend}
  end

  defp backend_pid, do: Repo.query!("SELECT pg_backend_pid()").rows |> hd() |> hd()

  defp wait_for_lock(waiting, blocking, deadline) do
    locked? =
      Repo.query!("SELECT $2::int = ANY(pg_blocking_pids($1::int))", [waiting, blocking]).rows ==
        [[true]]

    cond do
      locked? ->
        true

      System.monotonic_time(:millisecond) >= deadline ->
        false

      true ->
        Process.sleep(10)
        wait_for_lock(waiting, blocking, deadline)
    end
  end
end
