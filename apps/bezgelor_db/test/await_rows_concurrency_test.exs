defmodule BezgelorDb.AwaitRowsConcurrencyTest do
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1, create_character!: 2, delete_account!: 1]

  alias BezgelorDb.{Characters, Inventory, Repo}
  alias BezgelorDb.Schema.InventoryItem
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 5_000

  setup do
    # Each of the processes has a connection of its own.
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("await_rows")
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_account!(account.id) end) end)
    character = create_character!(account.id, %{level: 10})
    {:ok, _} = Inventory.modify_currency(character.id, :gold, 500)
    %{id: character.id, items: for(slot <- 0..1, do: item!(character.id, slot))}
  end

  defp item!(id, slot),
    do: Repo.insert!(%InventoryItem{character_id: id, item_id: 81_346, slot: slot})

  defp move!(item, slot), do: Repo.update!(Ecto.Changeset.change(item, slot: slot))

  defp elsewhere(work) do
    Task.async(fn ->
      :ok = Sandbox.checkout(Repo, sandbox: false)
      work.()
    end)
  end

  # A transaction that has done `work` and is not over until `finish/1`.
  defp open(work) do
    test = self()

    task =
      elsewhere(fn ->
        Repo.transaction(fn ->
          work.()
          send(test, {:open, self()})

          receive do
            :finish -> :ok
          after
            2 * @wait -> :late
          end
        end)
      end)

    pid = task.pid
    assert_receive {:open, ^pid}, @wait
    task
  end

  defp finish(task) do
    send(task.pid, :finish)
    assert {:ok, :ok} = Task.await(task)
  end

  test "nothing is at work: no wait", %{id: id} do
    assert :ok = Characters.await_rows(id, @wait)
  end

  for kind <- [:changed, :taken, :added] do
    test "an item that is being #{kind}: refused at the limit, and it goes on once that is stored",
         %{id: id, items: [item, _]} do
      task =
        open(fn ->
          case unquote(kind) do
            :changed -> move!(item, 7)
            :taken -> Repo.delete!(item)
            :added -> item!(id, 9)
          end
        end)

      assert {:error, :timeout} = Characters.await_rows(id, 100)
      waiting = elsewhere(fn -> Characters.await_rows(id, @wait) end)
      refute Task.yield(waiting, 200)
      finish(task)
      assert :ok = Task.await(waiting)
    end
  end

  test "one that waits keeps no other writer waiting", %{id: id, items: [first, second]} do
    task = open(fn -> move!(first, 7) end)
    waiting = elsewhere(fn -> Characters.await_rows(id, 2 * @wait) end)
    refute Task.yield(waiting, 200)

    # (longer than this for a row is an error)
    Repo.query!("SET lock_timeout = 1000")
    item!(id, 9)
    move!(second, 8)
    Repo.query!("RESET lock_timeout")

    refute Task.yield(waiting, 0)
    finish(task)
    assert :ok = Task.await(waiting, 2 * @wait)
  end
end
