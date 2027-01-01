defmodule BezgelorDb.WriteBehindReceiptsTest do
  @moduledoc """
  A write is stored once, whatever becomes of its answer (`BezgelorDb.WriteBehind.Receipts`), and a confirmed write
  (`BezgelorDb.WriteBehind.confirm/4`) answers with what came of it. A lost answer is played here by a receipt that
  is there already; `BezgelorWorld.Zone.PendingSaveTest` cuts real connections.
  """
  use ExUnit.Case, async: false

  import ExUnit.CaptureLog

  alias BezgelorDb.{Repo, WriteBehind}
  alias BezgelorDb.WriteBehind.{Receipts, Tables}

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

  defp tell(name) do
    test = self()

    fn ->
      send(test, {:ran, name})
      :ok
    end
  end

  defp confirm(cid, work) do
    test = self()
    WriteBehind.confirm(cid, "a payment", work, &send(test, {:answer, &1}))
  end

  # Queued while the writer is held, so the test can put the receipt of an earlier try first.
  defp queued(cid, fun) do
    :ok = WriteBehind.enqueue(cid, :inventory, fn -> :ok end)
    :ok = WriteBehind.flush(cid)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), cid)
    :sys.suspend(writer)
    fun.()
    {seq, _job} = Tables.first_job(cid)
    {writer, seq}
  end

  describe "the receipt" do
    test "covers the jobs up to its number, of this run of the server only", %{cid: cid} do
      refute Receipts.written?(cid, 5)
      :ok = Receipts.write(cid, 5)
      assert Receipts.written?(cid, 5)
      assert Receipts.written?(cid, 4)
      refute Receipts.written?(cid, 6)
      refute Receipts.written?(cid - 1, 5)

      Repo.query!("UPDATE write_receipts SET run = 'another' WHERE writer_id = $1", [cid])
      refute Receipts.written?(cid, 5)
      :ok = Receipts.write(cid, 3)
      refute Receipts.written?(cid, 5)
    end

    test "is one row for a character, however much is written", %{cid: cid} do
      for n <- 1..120, do: :ok = WriteBehind.enqueue(cid, :inventory, tell(n))
      :ok = WriteBehind.flush(cid)
      for n <- 1..120, do: assert_received({:ran, ^n})

      assert %{rows: [[1]]} =
               Repo.query!("SELECT count(*) FROM write_receipts WHERE writer_id = $1", [cid])
    end

    test "a job it covers does not run again after a new writer starts, and the ones behind it do",
         %{cid: cid} do
      {writer, seq} =
        queued(cid, fn ->
          :ok = WriteBehind.enqueue(cid, :currency, tell(:first))
          :ok = WriteBehind.enqueue(cid, :currency, tell(:second))
        end)

      # The first one was committed; its writer ended before it knew.
      :ok = Receipts.write(cid, seq)
      ref = Process.monitor(writer)

      log =
        capture_log(fn ->
          Process.exit(writer, :kill)
          assert_receive {:DOWN, ^ref, _, _, _}
          :ok = WriteBehind.resume(cid)
          :ok = WriteBehind.flush(cid)
        end)

      assert log =~ "written by an earlier try"
      refute_received {:ran, :first}
      assert_received {:ran, :second}
      assert WriteBehind.pending(cid) == 0
    end

    test "a job that fails and is written at a later try runs until then, and not after", %{
      cid: cid
    } do
      runs = :counters.new(1, [])

      job = fn ->
        :counters.add(runs, 1, 1)
        if :counters.get(runs, 1) < 4, do: {:error, :not_yet}, else: :ok
      end

      capture_log(fn ->
        :ok = WriteBehind.enqueue(cid, :currency, job)
        :ok = WriteBehind.enqueue(cid, :currency, tell(:behind))
        :ok = WriteBehind.flush(cid)
      end)

      assert :counters.get(runs, 1) == 4
      assert_received {:ran, :behind}
      refute_received {:ran, :behind}
    end
  end

  describe "a confirmed write" do
    test "answers with its result, in its turn", %{cid: cid} do
      :ok = WriteBehind.enqueue(cid, :inventory, tell(:before))
      it = tell(:it)
      :ok = confirm(cid, fn -> it.() && {:ok, %{gold: 5}} end)
      :ok = WriteBehind.enqueue(cid, :inventory, tell(:after))
      assert WriteBehind.confirming?(cid)
      # Every flush waits for it, whatever it asks for.
      :ok = WriteBehind.flush(cid, [:paths])
      assert_received {:answer, {:ok, %{gold: 5}}}
      refute WriteBehind.confirming?(cid)
      :ok = WriteBehind.flush(cid)

      assert {:messages, [{:ran, :before}, {:ran, :it}, {:ran, :after}]} =
               Process.info(self(), :messages)
    end

    test "one that fails every time answers once, with the reason, and leaves nothing", %{
      cid: cid
    } do
      runs = :counters.new(1, [])

      capture_log(fn ->
        :ok =
          confirm(cid, fn ->
            :counters.add(runs, 1, 1)
            :ok = Receipts.owe(cid, "half", %{})
            {:error, :refused}
          end)

        assert_receive {:answer, {:error, :refused}}, 2_000
        :ok = WriteBehind.flush(cid)
      end)

      refute_received {:answer, _}
      assert :counters.get(runs, 1) == 5
      assert Receipts.owed(cid) == []
      assert WriteBehind.pending(cid) == 0
    end

    test "one that raises is a failure too", %{cid: cid} do
      capture_log(fn ->
        :ok = confirm(cid, fn -> raise "broken" end)
        assert_receive {:answer, {:error, "broken"}}, 2_000
      end)
    end
  end

  test "resume/1 starts no writer for a character without queued writes", %{cid: cid} do
    :ok = WriteBehind.resume(cid)
    assert Registry.lookup(WriteBehind.registry(), cid) == []
  end

  describe "what is owed" do
    test "stays until it is settled, and is settled once", %{cid: cid} do
      assert Receipts.owed(cid) == []
      :ok = Receipts.owe(cid, "a", %{"n" => 1})
      :ok = Receipts.owe(cid, "b", %{"n" => 2})
      # The writer's own row, written over by its next transaction.
      :ok = Receipts.write(cid, 9)
      assert Receipts.owed(cid) == [{"a", %{"n" => 1}}, {"b", %{"n" => 2}}]

      assert Receipts.settle(cid, "a", fn -> :given end) == {:ok, :given}
      assert Receipts.settle(cid, "a", fn -> flunk("given twice") end) == {:error, :settled}
      assert Receipts.settle(cid - 1, "b", fn -> flunk("another's") end) == {:error, :settled}
      assert Receipts.owed(cid) == [{"b", %{"n" => 2}}]
    end

    test "is still owed when carrying it out failed", %{cid: cid} do
      :ok = Receipts.owe(cid, "a", %{"n" => 1})
      assert_raise RuntimeError, fn -> Receipts.settle(cid, "a", fn -> raise "no" end) end
      assert Receipts.owed(cid) == [{"a", %{"n" => 1}}]
    end
  end
end
