defmodule BezgelorWorld.WriteBehind.HandInDuringPaymentTest do
  @moduledoc """
  A quest hand-in is stored by the character's writer, a craft or a payment by the connection. When both take from one
  stack, the hand-in may have read the count before the other's commit: both must count, each once. With real commits,
  on two connections; the hand-in takes its items as `Zone.PlayerQuests.hand_in/5` has it done.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]

  alias BezgelorDb.{Repo, Tradeskills, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Crafting.Payment
  alias BezgelorWorld.Quest.ItemRewards
  alias BezgelorWorld.{Inventory, RealCommits}

  @moduletag :database
  @moduletag :capture_log
  @moduletag timeout: 120_000

  # Iron Chunk.
  @iron 81_821

  setup do
    :ok = RealCommits.setup()
    id = RealCommits.player().id
    {:ok, model} = Inventory.create(Inventory.load(id), @iron, 50, :loot)
    {:ok, _} = Inventory.commit(model, emit: false)
    {:ok, id: id}
  end

  defp pay(id, count) do
    Tradeskills.lock_character!(id)
    {:ok, _packets, _deltas} = Payment.take(id, [{@iron, count}], :path_reward)
  end

  # `kind`: a work order's items (`:hand_in_item`, which checks the stack) or a quest's (`:take_item`).
  defp hand_in(id, kind, count) do
    asked = self()

    work = fn ->
      Process.put(:quest_tx, true)
      Process.put(:quest_turn_in, true)

      try do
        {:ok, ItemRewards.handle(kind, id, @iron, count)}
      after
        Process.delete(:quest_tx)
        Process.delete(:quest_turn_in)
      end
    end

    :ok = WriteBehind.confirm(id, "a hand-in", work, &send(asked, {:stored, &1}))

    receive do
      {:stored, result} -> result
    after
      20_000 -> :no_answer
    end
  end

  for kind <- [:hand_in_item, :take_item] do
    test "a stack that is paid with while a hand-in takes from it (#{kind})", %{id: id} do
      assert {:ok, [_ | _]} =
               RealCommits.while_uncommitted(fn -> pay(id, 40) end, fn -> hand_in(id, unquote(kind), 5) end)

      :ok = WriteBehind.flush(id)
      left = from(i in InventoryItem, where: i.character_id == ^id and i.item_id == @iron, select: i.quantity)
      assert Repo.all(left) == [5]
      assert Inventory.item_count(Inventory.load(id), @iron) == 5
    end

    test "a stack that is bought for while a hand-in takes all of it (#{kind})", %{id: id} do
      buy = fn ->
        Tradeskills.lock_character!(id)
        {:ok, model} = Inventory.create(Inventory.load(id), @iron, 5, :vendor)
        {:ok, _packets} = Inventory.commit(model, emit: false)
      end

      assert {:ok, [_ | _]} = RealCommits.while_uncommitted(buy, fn -> hand_in(id, unquote(kind), 50) end)

      :ok = WriteBehind.flush(id)
      left = from(i in InventoryItem, where: i.character_id == ^id and i.item_id == @iron, select: i.quantity)
      assert Repo.all(left) == [5]
      assert Inventory.item_count(Inventory.load(id), @iron) == 5
    end
  end
end
