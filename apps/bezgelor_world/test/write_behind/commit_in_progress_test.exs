defmodule BezgelorWorld.WriteBehind.CommitInProgressTest do
  @moduledoc """
  A transaction can still be on its way to the disk when the server has given up on it. The next try waits for its end
  (`BezgelorDb.WriteBehind.Receipts.written?/2`) and does not make the write a second time. With real commits, on two
  connections.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Inventory, Repo, WriteBehind}
  alias BezgelorDb.Schema.CharacterCurrency
  alias BezgelorDb.WriteBehind.{Receipts, Tables}
  alias BezgelorWorld.RealCommits

  @moduletag :database
  @moduletag :capture_log

  setup do
    :ok = RealCommits.setup()
    {:ok, c: RealCommits.player(gold: 100)}
  end

  # The row alone: `Characters.add_currency/3` would wait for the queue, and so for this very payment.
  defp pay(cid) do
    {1, _} = Repo.update_all(from(c in CharacterCurrency, where: c.character_id == ^cid), inc: [gold: 50])
    :ok
  end

  # The first try's transaction: it has paid and written its receipt, and is not committed yet.
  defp first_try(cid, seq) do
    test = self()

    Task.async(fn ->
      Repo.transaction(fn ->
        pay(cid)
        :ok = Receipts.write(cid, seq)
        send(test, :paid)

        receive do
          :commit -> :ok
          :fail -> Repo.rollback(:lost)
        end
      end)
    end)
  end

  # A payment of 50 is queued, and its writer is gone after the first try.
  defp queued_payment(cid) do
    test = self()
    :ok = WriteBehind.enqueue(cid, :inventory, fn -> :ok end)
    :ok = WriteBehind.flush(cid)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), cid)
    :sys.suspend(writer)

    :ok =
      WriteBehind.enqueue(cid, :currency, fn ->
        send(test, :paid_again)
        pay(cid)
      end)

    {seq, _job} = Tables.first_job(cid)
    first = first_try(cid, seq)
    assert_receive :paid, 5_000
    down = Process.monitor(writer)
    Process.exit(writer, :kill)
    assert_receive {:DOWN, ^down, _, _, _}
    :ok = WriteBehind.resume(cid)
    first
  end

  defp gold(cid) do
    :ok = WriteBehind.flush(cid)
    Inventory.get_currency(cid, :gold)
  end

  test "the next try waits for it, and finds the write made", %{c: c} do
    first = queued_payment(c.id)
    refute_receive :paid_again, 500
    send(first.pid, :commit)
    assert {:ok, :ok} = Task.await(first)
    assert gold(c.id) == 150
    refute_received :paid_again
  end

  test "one that fails in the end is made again", %{c: c} do
    first = queued_payment(c.id)
    refute_receive :paid_again, 500
    send(first.pid, :fail)
    assert {:error, :lost} = Task.await(first)
    assert gold(c.id) == 150
    assert_received :paid_again
  end
end
