defmodule BezgelorWorld.Tradeskills.UnknownWorkOrdersTest do
  @moduledoc """
  Work orders with objective type 31 whose set of items the client's tables do not show are refused
  (GitHub issue 743; the twenty are listed in `work_order_sets_test.exs`). One already in a log can be
  abandoned. Orders with a set, and type 38 orders, are offered.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Quest.{Info, QuestLog, Relations}
  alias BezgelorWorld.Tradeskills.WorkOrders
  alias BezgelorWorld.Why.QuestRefusal

  # "Titanium on My Mind": one objective of type 31, set 282
  @unknown 6216
  # "Work Order: Novice Training Armor": set 381
  @known 10_146
  # "Medishot Madness": ObtainSchematic (38)
  @obtain 6097

  defp ctx(quest_id) do
    {:ok, entry} = BezgelorData.Store.get_quest(quest_id)
    faction = if entry.questPlayerFactionEnum == 1, do: 166, else: 167
    visible = MapSet.new(Relations.givers(quest_id))

    %{visible_creatures: visible, level: 50, race: 1, class: 1, faction: faction, meets_prerequisite: fn _ -> true end, item: nil, now: ~U[2026-12-05 12:00:00Z]}
  end

  test "an order whose set is unknown is refused, and says why" do
    assert {:error, :work_order_unknown} = QuestLog.accept(QuestLog.new(), @unknown, ctx(@unknown))
    assert QuestRefusal.text(:accept, :work_order_unknown, @unknown, %{}) =~ "work order"
  end

  test "an order whose set is known is offered" do
    assert {:ok, _, _} = QuestLog.accept(QuestLog.new(), @known, ctx(@known))
  end

  test "a type 38 order is offered as before" do
    assert {:ok, _, _} = QuestLog.accept(QuestLog.new(), @obtain, ctx(@obtain))
  end

  test "an order already in the log can be abandoned" do
    log = QuestLog.new([%{id: @unknown, state: 1, flags: 0, objectives: [0], reset: nil}])
    assert {:ok, log, _} = QuestLog.abandon(log, @unknown)
    assert QuestLog.quest_state(log, @unknown) == nil
  end

  test "every hidden order can be abandoned" do
    for q <- BezgelorData.Store.list(:quests), {:ok, info} <- [Info.get(q.id)], not WorkOrders.offered?(info) do
      refute Info.cannot_abandon?(info), "quest #{q.id}"
    end
  end
end
