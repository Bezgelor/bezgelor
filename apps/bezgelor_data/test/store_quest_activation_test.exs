defmodule BezgelorData.StoreQuestActivationTest do
  @moduledoc """
  The quest-gated items nothing else supplies (`Store.quest_activation_items/1`): an
  Item2 row whose `quest2IdActivationRequired` names a quest, whose ItemSpecial casts
  a spell when it is used, and which no table gives the player any other way. The rule
  is a design (docs/design/designed-values.md, Quests).
  """
  use ExUnit.Case

  alias BezgelorData.Store

  test "the item nothing supplies is given for its quest (12444 for 4743)" do
    # Q4743 "Fiery Vengeance" asks to burn the Cartel's Slaver Shacks, which have no
    # activation of their own; the incendiary grenade it names in its text is the only
    # way to do it, and nothing in the tables hands it out.
    assert Store.item_quest_activation_required(12_444) == 4743
    assert %{spell4IdOnActivate: spell} = Store.get_item_special(12_444)
    assert spell > 0

    assert Store.quest_activation_items(4743) == [12_444]
  end

  test "an item the quest itself pushes on accept is not supplied (4268 is pushed by 2018)" do
    assert Store.item_quest_activation_required(4268) == 2018
    assert %{spell4IdOnActivate: spell} = Store.get_item_special(4268)
    assert spell > 0

    assert Store.quest_activation_items(2018) == []
  end

  test "an item the quest's CollectItem objective asks for is not supplied (6252 for 3252)" do
    assert Store.item_quest_activation_required(6252) == 3252
    assert %{spell4IdOnActivate: spell} = Store.get_item_special(6252)
    assert spell > 0

    assert Store.quest_activation_items(3252) == []
  end

  test "an item with no use spell is not supplied" do
    # 4504 needs quest 2137 active, but it has no ItemSpecial: nothing is cast on use.
    assert Store.item_quest_activation_required(4504) == 2137
    assert Store.get_item_special(4504) == nil
    assert Store.quest_activation_items(2137) == []
  end

  test "a quest with no such item has none" do
    assert Store.quest_activation_items(3480) == []
    assert Store.quest_activation_items(0) == []
  end

  test "the items that start a quest, also when the quest does not name them (12648 for 4968)" do
    # "A Heart of Stone" has no `preq_item`; "Frozen Trophy" (3895) has one.
    assert {:ok, %{preq_item: 0}} = Store.get_quest(4968)
    assert Store.quest_started_by(4968) == [12_648]
    assert Store.quest_started_by(3895) == [7099]
    # 6013 has two: the deed and the poster.
    assert Store.quest_started_by(6013) == [15_092, 17_201]
    assert Store.quest_started_by(0) == []
  end
end
