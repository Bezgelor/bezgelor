defmodule BezgelorDb.TradesTest do
  use BezgelorDb.DataCase
  import Ecto.Query

  alias BezgelorDb.{Inventory, Repo, Trades, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem

  setup do
    {_, a} = account_with_character()
    {_, b} = account_with_character()
    {:ok, a: a, b: b}
  end

  defp put_item(character, slot, item_id, attrs \\ %{}) do
    {:ok, item} =
      %InventoryItem{}
      |> InventoryItem.changeset(
        Map.merge(
          %{character_id: character.id, item_id: item_id, container_type: :bag, slot: slot, quantity: 1},
          attrs
        )
      )
      |> Repo.insert()

    item
  end

  defp credits(character, amount) do
    {:ok, _} = Inventory.modify_currency(character.id, :gold, amount)
  end

  defp gold(character), do: Inventory.get_currency(character.id, :gold)
  defp item(id), do: Repo.get(InventoryItem, id)

  defp snapshot(characters) do
    ids = Enum.map(characters, & &1.id)

    items =
      Repo.all(
        from i in InventoryItem,
          where: i.character_id in ^ids,
          order_by: i.id,
          select: {i.id, i.character_id, i.container_type, i.slot, i.quantity}
      )

    {items, Enum.map(characters, &gold/1)}
  end

  test "items and credits change hands in place", %{a: a, b: b} do
    sword = put_item(a, 0, 100, %{durability: 77, enchant_id: 5})
    shield = put_item(a, 1, 101)
    potion = put_item(b, 0, 200, %{quantity: 3, max_stack: 20})
    credits(a, 1_000)
    credits(b, 50)

    assert {:ok, %{a: sa, b: sb}} =
             Trades.execute(
               %{character_id: a.id, item_ids: [sword.id, shield.id], credits: 400},
               %{character_id: b.id, item_ids: [potion.id], credits: 25}
             )

    # same rows, new owners, first free slots (b's slot 0 is taken by nothing now)
    assert %{character_id: bid, slot: 0, durability: 77, enchant_id: 5} = item(sword.id)
    assert bid == b.id
    assert %{character_id: ^bid, slot: 1} = item(shield.id)
    assert %{character_id: aid, slot: 0, quantity: 3} = item(potion.id)
    assert aid == a.id

    assert gold(a) == 1_000 - 400 + 25
    assert gold(b) == 50 - 25 + 400

    assert sa.balance == gold(a) and sb.balance == gold(b)
    assert Enum.map(sa.gave, & &1.id) == [sword.id, shield.id]
    assert [%{id: pid, slot: 0}] = sa.received
    assert pid == potion.id
    assert sa.credits_out == 400 and sa.credits_in == 25
  end

  test "a gift of credits only, or of one item only", %{a: a, b: b} do
    credits(a, 100)
    assert {:ok, _} = Trades.execute(%{character_id: a.id, credits: 100}, %{character_id: b.id})
    assert gold(a) == 0 and gold(b) == 100

    gem = put_item(a, 3, 300)
    assert {:ok, _} = Trades.execute(%{character_id: a.id, item_ids: [gem.id]}, %{character_id: b.id})
    assert item(gem.id).character_id == b.id
  end

  test "a full bag refuses the whole trade, credits included", %{a: a, b: b} do
    credits(a, 500)
    credits(b, 500)
    offered = put_item(a, 0, 100)

    capacity = Inventory.capacity(b.id, :bag)
    for slot <- 0..(capacity - 1), do: put_item(b, slot, 900 + slot)
    before = snapshot([a, b])

    assert {:error, {:inventory_full, bid}} =
             Trades.execute(
               %{character_id: a.id, item_ids: [offered.id], credits: 100},
               %{character_id: b.id, credits: 10}
             )

    assert bid == b.id
    assert snapshot([a, b]) == before
  end

  test "a swap works with two full bags: each side's own item frees its slot", %{a: a, b: b} do
    capacity = Inventory.capacity(a.id, :bag)
    for slot <- 0..(capacity - 1), do: put_item(a, slot, 100 + slot)
    for slot <- 0..(capacity - 1), do: put_item(b, slot, 500 + slot)
    mine = Repo.one(from i in InventoryItem, where: i.character_id == ^a.id and i.slot == 5)
    theirs = Repo.one(from i in InventoryItem, where: i.character_id == ^b.id and i.slot == 9)

    assert {:ok, _} =
             Trades.execute(
               %{character_id: a.id, item_ids: [mine.id]},
               %{character_id: b.id, item_ids: [theirs.id]}
             )

    assert %{character_id: bid, slot: 9} = item(mine.id)
    assert bid == b.id
    assert %{character_id: aid, slot: 5} = item(theirs.id)
    assert aid == a.id
  end

  test "an item the offerer no longer owns, or has equipped or banked, is refused", %{a: a, b: b} do
    credits(a, 100)
    gone = put_item(a, 0, 100)
    worn = put_item(a, 0, 101, %{container_type: :equipped})
    banked = put_item(a, 0, 102, %{container_type: :bank})
    stolen = put_item(b, 0, 103)

    for bad <- [worn, banked, stolen] do
      before = snapshot([a, b])

      assert {:error, {:item_missing, _, id}} =
               Trades.execute(
                 %{character_id: a.id, item_ids: [gone.id, bad.id], credits: 50},
                 %{character_id: b.id}
               )

      assert id == bad.id
      assert snapshot([a, b]) == before
    end

    # gone for good
    Repo.delete!(gone)

    assert {:error, {:item_missing, _, id}} =
             Trades.execute(%{character_id: a.id, item_ids: [gone.id]}, %{character_id: b.id})

    assert id == gone.id
  end

  test "the caller's rule can refuse an item, and nothing moves", %{a: a, b: b} do
    credits(a, 100)
    ok = put_item(a, 0, 100)
    bound = put_item(a, 1, 101, %{bound: true})
    before = snapshot([a, b])

    validate = fn
      %{bound: true} -> {:error, :soulbound}
      _ -> :ok
    end

    assert {:error, {:item_refused, _, id, :soulbound}} =
             Trades.execute(
               %{character_id: a.id, item_ids: [ok.id, bound.id], credits: 10},
               %{character_id: b.id},
               validate_item: validate
             )

    assert id == bound.id
    assert snapshot([a, b]) == before
  end

  test "credits spent since the offer overdraw nothing", %{a: a, b: b} do
    credits(a, 30)
    item = put_item(a, 0, 100)
    before = snapshot([a, b])

    assert {:error, {:insufficient_funds, aid}} =
             Trades.execute(
               %{character_id: a.id, item_ids: [item.id], credits: 31},
               %{character_id: b.id}
             )

    assert aid == a.id
    assert snapshot([a, b]) == before

    # the other side's shortfall too
    assert {:error, {:insufficient_funds, bid}} =
             Trades.execute(%{character_id: a.id}, %{character_id: b.id, credits: 1})

    assert bid == b.id
  end

  @tag :capture_log
  test "a player's queued writes that are not made in time refuse the trade", %{a: a, b: b} do
    credits(a, 500)
    offered = put_item(a, 0, 100)
    before = snapshot([a, b])
    settings = Application.get_env(:bezgelor_db, :write_behind, [])
    write = fn -> WriteBehind.enqueue(b.id, :held, fn -> :ok end) end
    :ok = write.()
    :ok = WriteBehind.flush(b.id)
    [{writer, _}] = Registry.lookup(WriteBehind.registry(), b.id)

    on_exit(fn ->
      Application.put_env(:bezgelor_db, :write_behind, settings)
      :sys.resume(writer)
      WriteBehind.flush(b.id)
    end)

    :ok = :sys.suspend(writer)
    :ok = write.()
    Application.put_env(:bezgelor_db, :write_behind, Keyword.put(settings, :flush_timeout, 50))

    assert {:error, :timeout} =
             Trades.execute(%{character_id: a.id, item_ids: [offered.id], credits: 100}, %{character_id: b.id})

    assert snapshot([a, b]) == before
  end

  test "degenerate offers", %{a: a, b: b} do
    item = put_item(a, 0, 100)
    assert {:error, :same_character} = Trades.execute(%{character_id: a.id}, %{character_id: a.id})
    assert {:error, :nothing_to_trade} = Trades.execute(%{character_id: a.id}, %{character_id: b.id})

    assert {:error, :duplicate_item} =
             Trades.execute(%{character_id: a.id, item_ids: [item.id, item.id]}, %{character_id: b.id})

    assert {:error, :duplicate_item} =
             Trades.execute(%{character_id: a.id, item_ids: [item.id]}, %{character_id: b.id, item_ids: [item.id]})
  end

  test "a bag item arriving raises nothing and keeps its stack count", %{a: a, b: b} do
    stack = put_item(a, 0, 100, %{quantity: 7, max_stack: 20})
    assert {:ok, _} = Trades.execute(%{character_id: a.id, item_ids: [stack.id]}, %{character_id: b.id})
    assert %{quantity: 7, max_stack: 20} = item(stack.id)
  end
end
