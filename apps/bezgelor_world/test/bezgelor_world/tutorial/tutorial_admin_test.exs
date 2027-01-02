defmodule BezgelorWorld.Tutorial.AdminTest do
  @moduledoc "The admin portal's \"Skip tutorial\" on a stored character (`BezgelorWorld.Tutorial.Admin.skip/1`)."
  use BezgelorDb.DataCase

  alias BezgelorDb.{Inventory, Quests}
  alias BezgelorWorld.Tutorial.Admin

  @voyages [10_528, 10_530]
  @rucksack 80_875
  @second_rucksack 80_876

  defp voyage_done?(character),
    do: Enum.any?(Quests.get_history(character.id), &(&1.quest_id in @voyages))

  test "the skipped last quest still hands out its rucksack, once" do
    {_account, character} = account_with_character()

    assert {:ok, %{completed: completed}} = Admin.skip(character.id)
    assert completed > 0
    assert voyage_done?(character)
    assert Inventory.count_item(character.id, @rucksack) == 1

    assert {:ok, %{completed: 0}} = Admin.skip(character.id)
    assert Inventory.count_item(character.id, @rucksack) == 1
  end

  test "a character that has a rucksack gets no other" do
    {_account, character} = account_with_character()
    {:ok, _} = Inventory.add_item(character.id, @second_rucksack, 1)

    assert {:ok, _} = Admin.skip(character.id)
    assert voyage_done?(character)
    assert Inventory.count_item(character.id, @rucksack) == 0
  end
end
