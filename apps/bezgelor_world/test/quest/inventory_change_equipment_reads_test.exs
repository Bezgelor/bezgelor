defmodule BezgelorWorld.Quest.InventoryChangeEquipmentReadsTest do
  @moduledoc """
  A looted item runs the zone's quest steps for it (`{:items_changed, ids}`). For a player whose
  worn items have no imbuement, those steps read no equipment and so never wait for the loot's own
  queued write; and every way of changing what is worn is seen by the next one.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, WriteBehind}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  # Xenobite Tooth weapon and its imbuement quest; 175 is a plain item.
  @imbuable 12654
  @quest 9258
  @plain 175
  @slot 16
  @slow_ms 400

  setup do
    {_account, character} = account_with_character(%{world_id: 426})
    character = %{character | level: 8}
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, character: character, info: %{character: character, quests: QuestLog.new()}}
  end

  # The zone's `{:items_changed, ids}` steps (Zone.Instance `quest_event/3`).
  defp looted(info) do
    {info, out} = PlayerQuests.items_changed(info, [@plain])
    {info, equipped} = PlayerQuests.equipment_changed(info)
    {info, imbued} = PlayerQuests.imbuements_changed(info)
    {info, out ++ equipped ++ imbued}
  end

  # The write every equip ends in (`BezgelorWorld.Inventory.commit/2`).
  defp wear(character, item_id) do
    attrs = %{character_id: character.id, item_id: item_id, container_type: :equipped, bag_index: 0, slot: @slot, quantity: 1, max_stack: 1}
    {:ok, [item]} = Inventory.apply_changes([{:insert, attrs}])
    item
  end

  defp quest_state(info), do: QuestLog.quest_state(PlayerQuests.quest_log(info), @quest)

  test "loot with nothing imbuable worn reads no equipment", %{character: character, info: info} do
    wear(character, @plain)
    {info, _} = looted(info)

    {_, queries} = count_queries(fn -> Enum.reduce(1..10, info, fn _, info -> elem(looted(info), 0) end) end)

    assert Map.get(queries, "inventory_items", 0) == 0
  end

  test "loot reads no equipment while the imbuement is under way, nor when it is done", %{character: character, info: info} do
    # A shield of "Waste Not, Want Not" (9281), its only imbuement.
    item = wear(character, 40_299)
    {info, _} = looted(info)
    assert QuestLog.quest_state(PlayerQuests.quest_log(info), 9281) == QuestLog.state(:accepted)
    ten = fn info -> Enum.reduce(1..10, info, fn _, info -> elem(looted(info), 0) end) end

    {_, queries} = count_queries(fn -> ten.(info) end)
    assert Map.get(queries, "inventory_items", 0) == 0

    {:ok, _} = Inventory.set_imbuement_progress(item.id, 1)
    fresh = %{info | quests: QuestLog.new()}
    {fresh, _} = looted(fresh)
    assert QuestLog.quest_state(PlayerQuests.quest_log(fresh), 9281) == nil

    {_, queries} = count_queries(fn -> ten.(fresh) end)
    assert Map.get(queries, "inventory_items", 0) == 0
  end

  test "loot does not wait for the queued write of the loot", %{character: character, info: info} do
    wear(character, @plain)
    {info, _} = looted(info)
    test = self()

    WriteBehind.enqueue(character.id, :inventory, fn ->
      send(test, :writing)
      Process.sleep(@slow_ms)
      :ok
    end)

    assert_receive :writing, 2_000
    {us, _} = :timer.tc(fn -> looted(info) end)
    WriteBehind.flush(character.id)

    assert us < div(@slow_ms, 2) * 1000
  end

  test "equipping and taking off are seen by the next change", %{character: character, info: info} do
    {info, _} = looted(info)
    assert quest_state(info) == nil

    # apply_changes (every inventory commit): an insert
    item = wear(character, @imbuable)
    {worn, _} = looted(info)
    assert quest_state(worn) == QuestLog.state(:accepted)

    # a move out of the equipment and back (apply_changes: place)
    {:ok, _} = Inventory.apply_changes([{:place, item, :bag, 5}])
    {off, _} = looted(info)
    assert quest_state(off) == nil

    {:ok, _} = Inventory.apply_changes([{:place, Inventory.get_item(character.id, item.id), :equipped, @slot}])
    {on, _} = looted(info)
    assert quest_state(on) == QuestLog.state(:accepted)

    # move_item
    {:ok, item} = Inventory.move_item(Inventory.get_item(character.id, item.id), :bag, 0, 3)
    {off, _} = looted(info)
    assert quest_state(off) == nil

    {:ok, item} = Inventory.move_item(item, :equipped, 0, @slot)
    {on, _} = looted(info)
    assert quest_state(on) == QuestLog.state(:accepted)

    # remove_item_at
    {:ok, _} = Inventory.remove_item_at(character.id, :equipped, 0, item.slot)
    {gone, _} = looted(info)
    assert quest_state(gone) == nil

    # apply_changes: a delete
    row = wear(character, @imbuable)
    {on, _} = looted(info)
    assert quest_state(on) == QuestLog.state(:accepted)

    {:ok, _} = Inventory.apply_changes([{:delete, row}])
    {gone, _} = looted(info)
    assert quest_state(gone) == nil
  end

  test "a commit of the inventory model that equips is seen", %{character: character, info: info} do
    {info, _} = looted(info)
    {:ok, [_]} = Inventory.add_item(character.id, @imbuable, 1)

    model = BezgelorWorld.Inventory.load(character.id)
    [item] = BezgelorWorld.Inventory.items(model)
    model = BezgelorWorld.Inventory.move(model, item, {0, @slot})
    {:ok, _} = BezgelorWorld.Inventory.commit(model)

    {info, _} = looted(info)
    assert quest_state(info) == QuestLog.state(:accepted)
  end

  test "the items it skips are items the old read gave no quest for" do
    ids = for row <- BezgelorData.Store.list(:item_imbuement_links), do: row.id
    skipped = Enum.reject(ids, &BezgelorWorld.Imbuements.offered?/1)

    assert ids != []
    assert length(skipped) < length(ids)

    for item_id <- [@plain | skipped], progress <- 0..15 do
      assert BezgelorWorld.Imbuements.wanted([%{item_id: item_id, imbuement_progress: progress, durability: 100}]) == %{}
    end
  end

  # Queries the calling process runs inside `fun`, counted by table.
  defp count_queries(fun) do
    test = self()
    handler = "queries-#{inspect(make_ref())}"

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _event, _measurements, meta, _ -> if self() == test, do: send(test, {handler, meta.source}) end,
      nil
    )

    result =
      try do
        fun.()
      after
        :telemetry.detach(handler)
      end

    {result, drain(handler, %{})}
  end

  defp drain(handler, counts) do
    receive do
      {^handler, source} -> drain(handler, Map.update(counts, source, 1, &(&1 + 1)))
    after
      0 -> counts
    end
  end
end
