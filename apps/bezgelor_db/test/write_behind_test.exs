defmodule BezgelorDb.WriteBehindTest do
  @moduledoc """
  The per-character writer (`BezgelorDb.WriteBehind`, bez-7pn): order,
  coalescing, retries, dropped jobs, flush, the overlay, idle hand-over, and
  writes to the database; batches, asynchronous commit and the statistics
  (bez-jio).

  Every write runs in a transaction, so every test has the database. The
  sandbox is one connection shared by the test and the writers: while a gated
  job holds a batch's transaction open, the test makes no query of its own.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorDb.WriteBehind.Stats

  @moduletag :database

  setup do
    BezgelorDb.DataCase.checkout_sandbox(%{async: false})
    previous = Application.get_env(:bezgelor_db, :write_behind)
    Application.put_env(:bezgelor_db, :write_behind, base_backoff_ms: 10, max_backoff_ms: 20)

    on_exit(fn ->
      if previous,
        do: Application.put_env(:bezgelor_db, :write_behind, previous),
        else: Application.delete_env(:bezgelor_db, :write_behind)
    end)

    {:ok, cid: -System.unique_integer([:positive])}
  end

  defp writer(cid) do
    [{pid, _}] = Registry.lookup(WriteBehind.registry(), cid)
    pid
  end

  # A job that waits for `:go` before finishing (so the test controls when "the disk" answers).
  defp gated(test, name) do
    fn ->
      send(test, {:started, name})

      receive do
        {:go, ^name} -> send(test, {:done, name})
      end

      :ok
    end
  end

  # The same, waiting only the first time it runs (a failed batch runs its jobs again).
  defp gated_once(test, name) do
    runs = :counters.new(1, [])
    gate = gated(test, name)

    fn ->
      :counters.add(runs, 1, 1)
      if :counters.get(runs, 1) == 1, do: gate.(), else: :ok
    end
  end

  defp record(test, name), do: fn -> send(test, {:done, name}) end

  test "jobs of a character run one at a time, in order, and enqueue never waits", %{cid: cid} do
    test = self()
    started = System.monotonic_time(:millisecond)
    :ok = WriteBehind.enqueue(cid, :inventory, gated(test, :a))
    for name <- [:b, :c, :d], do: :ok = WriteBehind.enqueue(cid, :inventory, record(test, name))
    assert System.monotonic_time(:millisecond) - started < 100

    assert_receive {:started, :a}
    refute_receive {:done, _}, 50
    assert WriteBehind.pending(cid) == 4

    send(writer(cid), {:go, :a})
    for name <- [:a, :b, :c, :d], do: assert_receive({:done, ^name})
    assert :ok = WriteBehind.flush(cid)
    assert WriteBehind.pending(cid) == 0
  end

  test "flush waits for the queued jobs of the tags asked for, not for others", %{cid: cid} do
    test = self()
    :ok = WriteBehind.enqueue(cid, :character, gated(test, :xp))
    assert_receive {:started, :xp}

    # Nothing of tag :inventory is queued: no wait.
    assert :ok = WriteBehind.flush(cid, [:inventory], 100)

    flusher = Task.async(fn -> WriteBehind.flush(cid, [:character], 5_000) end)
    refute Task.yield(flusher, 100)
    send(writer(cid), {:go, :xp})
    assert :ok = Task.await(flusher)
  end

  test "nothing runs after a flush that was not made in time", %{cid: cid} do
    test = self()
    settings = Application.get_env(:bezgelor_db, :write_behind)
    other = cid - 1_000_000
    :ok = WriteBehind.enqueue(cid, :character, gated(test, :xp))
    assert_receive {:started, :xp}
    Application.put_env(:bezgelor_db, :write_behind, Keyword.put(settings, :flush_timeout, 50))
    run = fn -> send(test, :ran) end

    capture_log(fn ->
      assert {:error, :timeout} = WriteBehind.flush_many([other, cid])
      assert {:error, :timeout} = WriteBehind.after_flush([other, cid], run)
      assert {:error, :timeout} = WriteBehind.transaction(cid, run)
    end)

    refute_received :ran
    Application.put_env(:bezgelor_db, :write_behind, settings)
    send(writer(cid), {:go, :xp})
    assert :ran = WriteBehind.after_flush([other, cid], run)
    assert {:ok, :ran} = WriteBehind.transaction(cid, run)
  end

  test "a keyed job is skipped when a later one has its key and no keyless job is between", %{
    cid: cid
  } do
    test = self()
    :ok = WriteBehind.enqueue(cid, :character, gated(test, :hold))
    assert_receive {:started, :hold}

    after_fun = fn name -> fn result -> send(test, {:after, name, result}) end end

    :ok =
      WriteBehind.enqueue(cid, :character, record(test, :xp1),
        key: :experience,
        after: after_fun.(:xp1)
      )

    :ok = WriteBehind.enqueue(cid, :quests, record(test, :q1), key: {:quest, 1})

    :ok =
      WriteBehind.enqueue(cid, :character, record(test, :xp2),
        key: :experience,
        after: after_fun.(:xp2)
      )

    # A keyless job is a barrier: q1 before it is not superseded by q1' after it.
    :ok = WriteBehind.enqueue(cid, :quests, record(test, :complete))
    :ok = WriteBehind.enqueue(cid, :quests, record(test, :q1_again), key: {:quest, 1})

    send(writer(cid), {:go, :hold})
    :ok = WriteBehind.flush(cid)

    assert_received {:after, :xp1, :superseded}
    assert_received {:after, :xp2, :ok}
    done = for {:done, name} <- Process.info(self(), :messages) |> elem(1), do: name
    assert done == [:hold, :q1, :xp2, :complete, :q1_again]
  end

  test "a failed job is retried in place (logged); later jobs wait for it", %{cid: cid} do
    test = self()
    attempts = :counters.new(1, [])

    flaky = fn ->
      :counters.add(attempts, 1, 1)

      if :counters.get(attempts, 1) < 3,
        do: {:error, :disk_full},
        else: send(test, {:done, :flaky})
    end

    log =
      capture_log(fn ->
        :ok = WriteBehind.enqueue(cid, :currency, flaky, what: "flaky write")
        :ok = WriteBehind.enqueue(cid, :currency, record(test, :next))
        :ok = WriteBehind.flush(cid)
      end)

    assert :counters.get(attempts, 1) == 3
    assert_received {:done, :flaky}
    assert_received {:done, :next}
    assert log =~ "flaky write for character #{cid} failed (attempt 1/5)"
  end

  test "a job that keeps failing is dropped after its last attempt, logged as an error", %{
    cid: cid
  } do
    test = self()

    log =
      capture_log(fn ->
        :ok =
          WriteBehind.enqueue(cid, :inventory, fn -> raise "disk on fire" end,
            what: "doomed write",
            after: fn result -> send(test, {:after, result}) end
          )

        :ok = WriteBehind.enqueue(cid, :inventory, record(test, :survivor))
        :ok = WriteBehind.flush(cid)
      end)

    assert_received {:after, {:error, "disk on fire"}}
    assert_received {:done, :survivor}
    assert log =~ "doomed write for character #{cid} dropped after 5 attempts"
  end

  # The database gone for a while (a restart, a failover, no connection free in the pool) is not the
  # write's fault: it is not counted towards `max_attempts`, and the write is not dropped for it.
  describe "while the database cannot be reached" do
    defp unreachable(error, times, test, name) do
      tries = :counters.new(1, [])

      fn ->
        :counters.add(tries, 1, 1)
        if :counters.get(tries, 1) <= times, do: raise(error), else: send(test, {:done, name})
      end
    end

    defp no_connection do
      %DBConnection.ConnectionError{
        message: "connection not available and request was dropped from queue after 2000ms"
      }
    end

    defp shutting_down do
      %Postgrex.Error{
        postgres: %{
          code: :admin_shutdown,
          pg_code: "57P01",
          severity: "FATAL",
          message: "terminating connection due to administrator command"
        }
      }
    end

    test "a write waits until the database is back, the writes behind it too", %{cid: cid} do
      test = self()

      log =
        capture_log(fn ->
          :ok =
            WriteBehind.enqueue(cid, :currency, unreachable(no_connection(), 12, test, :credits),
              what: "credits",
              after: fn result -> send(test, {:after, result}) end
            )

          :ok = WriteBehind.enqueue(cid, :currency, record(test, :next))
          :ok = WriteBehind.flush(cid)
        end)

      assert_received {:done, :credits}
      assert_received {:after, :ok}
      assert_received {:done, :next}
      refute log =~ "dropped after"
      assert log =~ "the database cannot be reached"
    end

    test "PostgreSQL shutting down is the same", %{cid: cid} do
      test = self()

      log =
        capture_log(fn ->
          :ok =
            WriteBehind.enqueue(cid, :inventory, unreachable(shutting_down(), 8, test, :loot),
              what: "loot"
            )

          :ok = WriteBehind.flush(cid)
        end)

      assert_received {:done, :loot}
      refute log =~ "dropped after"
    end

    test "the waits are not attempts: a write that then fails by itself still has all five", %{
      cid: cid
    } do
      test = self()
      tries = :counters.new(1, [])

      job = fn ->
        :counters.add(tries, 1, 1)

        case :counters.get(tries, 1) do
          n when n <= 6 -> raise no_connection()
          n when n <= 10 -> {:error, :disk_full}
          _ -> send(test, {:done, :late})
        end
      end

      log =
        capture_log(fn ->
          :ok = WriteBehind.enqueue(cid, :currency, job, what: "late write")
          :ok = WriteBehind.flush(cid)
        end)

      assert_received {:done, :late}
      assert log =~ "late write for character #{cid} failed (attempt 4/5)"
      refute log =~ "dropped after"
    end

    test "a writer told to stop while it waits still writes when the database is back", %{
      cid: cid
    } do
      test = self()
      tries = :counters.new(1, [])

      job = fn ->
        :counters.add(tries, 1, 1)
        n = :counters.get(tries, 1)
        send(test, {:try, n})
        if n <= 9, do: raise(no_connection()), else: send(test, {:done, :at_shutdown})
      end

      capture_log(fn ->
        :ok = WriteBehind.enqueue(cid, :currency, job, what: "credits")
        assert_receive {:try, 2}, 1_000
        :ok = GenServer.stop(writer(cid), :shutdown, 5_000)
      end)

      assert_received {:done, :at_shutdown}
      assert WriteBehind.pending(cid) == 0
    end

    test "a writer told to stop gives up in time and logs how many writes are left", %{cid: cid} do
      Application.put_env(:bezgelor_db, :write_behind,
        base_backoff_ms: 10,
        max_backoff_ms: 20,
        stop_ms: 100
      )

      test = self()
      back = :atomics.new(1, [])

      job = fn ->
        if :atomics.get(back, 1) == 0, do: raise(no_connection()), else: send(test, {:done, :late})
      end

      log =
        capture_log(fn ->
          :ok = WriteBehind.enqueue(cid, :currency, job, what: "credits")
          :ok = WriteBehind.enqueue(cid, :currency, record(test, :next))
          :ok = GenServer.stop(writer(cid), :shutdown, 5_000)
        end)

      assert log =~ "2 writes for character #{cid} are not written"
      refute_received {:done, _}

      # They are still in the queue, for the next writer.
      :atomics.put(back, 1, 1)
      capture_log(fn -> :ok = WriteBehind.flush(cid) end)
      assert_received {:done, :late}
      assert_received {:done, :next}
    end

    test "a write that goes on after its own rollback is at fault: it is dropped, the next one runs",
         %{cid: cid} do
      test = self()
      rolled_back = %DBConnection.ConnectionError{message: "transaction rolling back"}

      log =
        capture_log(fn ->
          :ok =
            WriteBehind.enqueue(cid, :currency, fn -> raise rolled_back end,
              what: "faulty write",
              after: fn result -> send(test, {:after, result}) end
            )

          :ok = WriteBehind.enqueue(cid, :currency, record(test, :next))
          :ok = WriteBehind.flush(cid, :all, 5_000)
        end)

      assert_received {:after, {:error, "transaction rolling back"}}
      assert_received {:done, :next}
      assert log =~ "faulty write for character #{cid} dropped after 5 attempts"
    end

    test "with write-behind off the caller's callback gets the error's message, as before", %{
      cid: cid
    } do
      Application.put_env(:bezgelor_db, :write_behind, enabled: false)
      test = self()

      capture_log(fn ->
        :ok =
          WriteBehind.enqueue(cid, :currency, fn -> raise no_connection() end,
            after: fn result -> send(test, {:after, result}) end
          )
      end)

      assert_received {:after, {:error, "connection not available" <> _}}
    end
  end

  test "the overlay holds the told state until the last job that set it clears it", %{cid: cid} do
    assert :error = WriteBehind.overlay(cid, :inventory)
    t1 = WriteBehind.put_overlay(cid, :inventory, [:one])
    t2 = WriteBehind.put_overlay(cid, :inventory, [:one, :two])
    assert {:ok, [:one, :two]} = WriteBehind.overlay(cid, :inventory)

    # The first job's clear leaves the second's state.
    :ok = WriteBehind.clear_overlay(cid, :inventory, t1)
    assert {:ok, [:one, :two]} = WriteBehind.overlay(cid, :inventory)
    :ok = WriteBehind.clear_overlay(cid, :inventory, t2)
    assert :error = WriteBehind.overlay(cid, :inventory)
  end

  test "an idle writer stops; jobs queued after it went keep their order", %{cid: cid} do
    Application.put_env(:bezgelor_db, :write_behind, idle_ms: 30, base_backoff_ms: 10)
    test = self()
    :ok = WriteBehind.enqueue(cid, :quests, record(test, :first))
    assert_receive {:done, :first}
    first = writer(cid)
    ref = Process.monitor(first)
    assert_receive {:DOWN, ^ref, :process, ^first, :normal}, 1_000

    for name <- 1..20, do: :ok = WriteBehind.enqueue(cid, :quests, record(test, name))
    :ok = WriteBehind.flush(cid)
    done = for {:done, name} <- Process.info(self(), :messages) |> elem(1), do: name
    assert done == Enum.to_list(1..20)
  end

  test "with write-behind off a job runs in the caller", %{cid: cid} do
    Application.put_env(:bezgelor_db, :write_behind, enabled: false)
    me = self()
    :ok = WriteBehind.enqueue(cid, :character, fn -> send(me, {:ran_in, self()}) end)
    assert_received {:ran_in, ^me}
    assert WriteBehind.pending(cid) == 0
  end

  describe "with a character" do
    setup :character

    defp character(_ctx) do
      {_account, character} = BezgelorDb.DataCase.account_with_character()
      {:ok, character: character}
    end

    test "experience and credits land in order; the reads that need them wait", %{character: c} do
      for xp <- [100, 250, 400],
          do:
            :ok =
              WriteBehind.enqueue(
                c.id,
                :character,
                fn -> BezgelorDb.Characters.set_experience(c.id, xp, 2) end,
                key: :experience
              )

      assert {:ok, 25} = BezgelorDb.Inventory.add_currency_behind(c.id, :gold, 25)
      assert {:ok, 35} = BezgelorDb.Inventory.add_currency_behind(c.id, :gold, 10)
      # The total told while the gains are queued is the overlay's.
      assert {:ok, 35} = WriteBehind.overlay(c.id, {:currency, :gold})

      # Reads that return currency wait for the queued gains.
      assert BezgelorDb.Inventory.get_currency(c.id, :gold) == 35
      :ok = WriteBehind.flush(c.id)
      assert BezgelorDb.Characters.get_character(c.id).total_xp == 400
      assert :error = WriteBehind.overlay(c.id, {:currency, :gold})

      # Spending sees the queued gains (it flushes first).
      assert {:ok, _} = BezgelorDb.Inventory.add_currency_behind(c.id, :gold, 5)
      assert {:ok, %{gold: 0}} = BezgelorDb.Inventory.modify_currency(c.id, :gold, -40)
    end

    test "reserved item ids are inserted as given", %{character: c} do
      [id] = BezgelorDb.Inventory.reserve_item_ids(1)

      assert {:ok, [%{id: ^id}]} =
               BezgelorDb.Inventory.apply_changes([
                 {:insert, %{id: id, character_id: c.id, item_id: 1, slot: 0, quantity: 1}}
               ])

      assert [%{id: ^id}] = BezgelorDb.Inventory.get_items(c.id)
    end

    test "a batch is one transaction: a failed job rolls it back and its jobs run again one at a time",
         %{character: c} do
      test = self()
      runs = :counters.new(2, [])

      after_fun = fn name ->
        fn result -> send(test, {:after, name, result, Repo.in_transaction?()}) end
      end

      :ok = WriteBehind.enqueue(c.id, :currency, gated_once(test, :hold))
      assert_receive {:started, :hold}

      # +10 credits (not idempotent): written twice if the failed batch kept them.
      :ok =
        WriteBehind.enqueue(
          c.id,
          :currency,
          fn ->
            :counters.add(runs, 1, 1)
            BezgelorDb.Inventory.modify_currency(c.id, :gold, 10)
          end,
          after: after_fun.(:gold)
        )

      # Fails the first time only.
      :ok =
        WriteBehind.enqueue(
          c.id,
          :currency,
          fn ->
            :counters.add(runs, 2, 1)
            if :counters.get(runs, 2) == 1, do: {:error, :disk_hiccup}, else: :ok
          end,
          what: "hiccup",
          after: after_fun.(:hiccup)
        )

      log =
        capture_log(fn ->
          send(writer(c.id), {:go, :hold})
          :ok = WriteBehind.flush(c.id)
        end)

      assert log =~ "a batch of 3 writes for character #{c.id} failed, running them one at a time"
      # The credits ran in the batch and once more on their own; the batch's run was rolled back.
      assert :counters.get(runs, 1) == 2
      assert BezgelorDb.Inventory.get_currency(c.id, :gold) == 10
      # Each callback once, after its own commit.
      assert_received {:after, :gold, :ok, false}
      assert_received {:after, :hiccup, :ok, false}
      refute_received {:after, _, _, _}
    end

    test "a job that rolls back its own transaction fails the batch, and only it is dropped",
         %{character: c} do
      test = self()
      Application.put_env(:bezgelor_db, :write_behind, base_backoff_ms: 10, max_attempts: 2)

      :ok = WriteBehind.enqueue(c.id, :currency, gated_once(test, :hold))
      assert_receive {:started, :hold}

      :ok =
        WriteBehind.enqueue(c.id, :currency, fn ->
          BezgelorDb.Inventory.modify_currency(c.id, :gold, 7)
        end)

      # Rolls back its own transaction, then claims success.
      :ok =
        WriteBehind.enqueue(
          c.id,
          :currency,
          fn ->
            Repo.transaction(fn -> Repo.rollback(:refused) end)
            :ok
          end,
          what: "sneaky rollback",
          after: fn result -> send(test, {:after, result}) end
        )

      :ok =
        WriteBehind.enqueue(c.id, :currency, fn ->
          BezgelorDb.Inventory.modify_currency(c.id, :gold, 5)
        end)

      log =
        capture_log(fn ->
          send(writer(c.id), {:go, :hold})
          :ok = WriteBehind.flush(c.id)
        end)

      assert log =~ "sneaky rollback for character #{c.id} dropped after 2 attempts"
      assert_received {:after, {:error, _}}
      assert BezgelorDb.Inventory.get_currency(c.id, :gold) == 12
    end

    test "a batch ends when the lock group changes without reordering jobs", %{character: c} do
      test = self()
      Application.put_env(:bezgelor_db, :write_behind, batch_max_ms: 5_000)
      handler = {__MODULE__, :lock_group, c.id}
      cid = c.id

      :telemetry.attach(
        handler,
        [:bezgelor_db, :write_behind, :written],
        fn _, _, meta, _ ->
          if meta.character_id == cid, do: send(test, {:batch, meta.what, meta.batch_size})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      :ok = WriteBehind.enqueue(cid, :currency, gated(test, :hold), what: "first credit")
      assert_receive {:started, :hold}

      for {tag, what} <- [
            {:currency, "second credit"},
            {:inventory, "first stack"},
            {:inventory, "second stack"},
            {:currency, "third credit"},
            {:character, "position"},
            {:paths, "active path"},
            {:inventory, "third stack"}
          ] do
        :ok = WriteBehind.enqueue(cid, tag, fn -> :ok end, what: what)
      end

      send(writer(cid), {:go, :hold})
      :ok = WriteBehind.flush(cid)

      batches = for {:batch, what, n} <- Process.info(self(), :messages) |> elem(1), do: {what, n}

      assert batches == [
               {"first credit", 2},
               {"second credit", 2},
               {"first stack", 2},
               {"second stack", 2},
               {"third credit", 1},
               {"position", 2},
               {"active path", 2},
               {"third stack", 1}
             ]
    end

    test "a batch stops at batch_max_jobs", %{character: c} do
      test = self()
      Application.put_env(:bezgelor_db, :write_behind, batch_max_jobs: 3)
      handler = "write-behind-batch-#{c.id}"
      cid = c.id

      :telemetry.attach(
        handler,
        [:bezgelor_db, :write_behind, :written],
        fn _, _, meta, _ ->
          if meta.character_id == cid, do: send(test, {:batch, meta.batch_size})
        end,
        nil
      )

      on_exit(fn -> :telemetry.detach(handler) end)

      :ok = WriteBehind.enqueue(cid, :quests, gated(test, :hold))
      assert_receive {:started, :hold}
      for n <- 1..6, do: :ok = WriteBehind.enqueue(cid, :quests, record(test, n))
      send(writer(cid), {:go, :hold})
      :ok = WriteBehind.flush(cid)

      sizes = for {:batch, n} <- Process.info(self(), :messages) |> elem(1), do: n
      # The held job and the next two, three more, the last one.
      assert sizes == [3, 3, 3, 3, 3, 3, 1]
      assert WriteBehind.pending(cid) == 0
    end

    test "an overlay cleared from inside a job stays until the commit", %{character: c} do
      test = self()
      token = WriteBehind.put_overlay(c.id, :inventory, [:told])
      runs = :counters.new(1, [])

      :ok =
        WriteBehind.enqueue(c.id, :inventory, fn ->
          :ok = WriteBehind.clear_overlay(c.id, :inventory, token)
          send(test, {:inside, WriteBehind.overlay(c.id, :inventory)})
          :counters.add(runs, 1, 1)
          # The first run fails: its clear must not outlive the rollback.
          if :counters.get(runs, 1) == 1, do: {:error, :again}, else: :ok
        end)

      capture_log(fn -> :ok = WriteBehind.flush(c.id) end)

      assert :counters.get(runs, 1) >= 2
      assert_received {:inside, {:ok, [:told]}}
      assert_received {:inside, {:ok, [:told]}}
      refute_received {:inside, :error}
      assert :error = WriteBehind.overlay(c.id, :inventory)
    end
  end

  describe "asynchronous commit" do
    defp synchronous_commit, do: hd(hd(Repo.query!("SHOW synchronous_commit").rows))

    test "write-behind transactions commit asynchronously; other transactions do not", %{cid: cid} do
      test = self()
      # Checked first: in the test's sandbox a write-behind transaction is a
      # savepoint of the test's one transaction, and SET LOCAL lasts to its end.
      assert synchronous_commit() == "on"
      assert {:ok, "on"} = Repo.transaction(fn -> synchronous_commit() end)

      Application.put_env(:bezgelor_db, :write_behind, async_commit: false)

      :ok =
        WriteBehind.enqueue(cid, :character, fn -> send(test, {:sc, synchronous_commit()}) end)

      :ok = WriteBehind.flush(cid)
      assert_received {:sc, "on"}

      Application.delete_env(:bezgelor_db, :write_behind)
      other = cid - 1

      :ok =
        WriteBehind.enqueue(other, :character, fn -> send(test, {:sc, synchronous_commit()}) end)

      :ok = WriteBehind.flush(other)
      assert_received {:sc, "off"}
    end
  end

  describe "statistics" do
    setup do
      Stats.reset()
      :ok
    end

    test "queue depth, oldest job, lag, retries and drops", %{cid: cid} do
      test = self()
      other = cid - 1
      Application.put_env(:bezgelor_db, :write_behind, base_backoff_ms: 5, max_attempts: 2)

      :ok = WriteBehind.enqueue(cid, :inventory, gated(test, :hold))
      assert_receive {:started, :hold}
      for n <- 1..2, do: :ok = WriteBehind.enqueue(cid, :inventory, record(test, n))
      :ok = WriteBehind.enqueue(other, :quests, record(test, :other))
      Process.sleep(30)

      s = Stats.snapshot()
      assert s.queued == 4
      assert s.characters == 2
      assert s.oldest_ms >= 30
      assert [%{character_id: ^cid, jobs: 3}, %{character_id: ^other, jobs: 1}] = s.top

      send(writer(cid), {:go, :hold})
      :ok = WriteBehind.flush(cid)
      :ok = WriteBehind.flush(other)

      s = Stats.snapshot()
      assert %{queued: 0, characters: 0, oldest_ms: 0, top: []} = s
      assert s.written == 4
      assert s.lag.samples == 4
      assert s.lag.max_ms >= 30
      assert s.lag.p95_ms <= s.lag.max_ms

      flaky = :counters.new(1, [])

      capture_log(fn ->
        :ok =
          WriteBehind.enqueue(cid, :currency, fn ->
            :counters.add(flaky, 1, 1)
            if :counters.get(flaky, 1) <= 2, do: {:error, :busy}, else: :ok
          end)

        :ok = WriteBehind.flush(cid)

        :ok =
          WriteBehind.enqueue(cid, :inventory, fn -> {:error, :disk_on_fire} end,
            what: "doomed bag"
          )

        :ok = WriteBehind.flush(cid)
      end)

      s = Stats.snapshot()
      # The flaky job: a failed batch, one failed retry, then written. The doomed
      # one: a failed batch, a failed retry, then dropped after its second attempt.
      assert s.retried == 2
      assert s.dropped == 1
      assert s.written == 5

      assert [%{character_id: ^cid, what: "doomed bag", tag: :inventory, reason: ":disk_on_fire"}] =
               s.recent_drops

      assert %DateTime{} = hd(s.recent_drops).at
    end

    test "the lag window leaves out older writes" do
      Stats.handle_event(
        [:bezgelor_db, :write_behind, :written],
        %{lag_ms: 900, duration_ms: 1},
        %{},
        nil
      )

      assert %{samples: 1, max_ms: 900} = Stats.snapshot().lag
      Process.sleep(5)
      assert %{samples: 0, max_ms: 0, p95_ms: 0} = Stats.snapshot(window_ms: 1).lag
    end

    test "percentiles by nearest rank" do
      assert Stats.percentiles([]) == {0, 0}
      assert Stats.percentiles(Enum.to_list(1..100)) == {95, 100}
      assert Stats.percentiles([7]) == {7, 7}
    end
  end
end
