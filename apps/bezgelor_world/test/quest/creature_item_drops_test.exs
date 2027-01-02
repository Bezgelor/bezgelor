defmodule BezgelorWorld.Quest.CreatureItemDropsTest do
  @moduledoc """
  The skulls the Draken Pikes of the Bloodfire Blood Ritual (PublicEvent 96, issues 1052 and 3735) ask the player to
  carry: the Humanoid Skull (item 6200) and the Animal Skull (6167). No client table names a dropper; the creatures of
  Deradune the Jabbithole archive saw dropping them do (`priv/data/designed_item_drops.json`,
  docs/design/designed-values.md, "Creature item drops").
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.Repo
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @skull 6_200
  @animal_skull 6_167
  # Deadwind Jackal, Deadwind Caster, Shadeleaf Mystic.
  @droppers [23_450, 23_456, 9_636]

  defp info(character), do: %{character: %{id: character.id, level: 3}, quests: QuestLog.new([])}

  defp put_item(character, item_id) do
    {:ok, _} =
      %BezgelorDb.Schema.InventoryItem{}
      |> BezgelorDb.Schema.InventoryItem.changeset(%{
        character_id: character.id,
        item_id: item_id,
        container_type: :bag,
        bag_index: 0,
        slot: 0,
        quantity: 1,
        max_stack: 1
      })
      |> Repo.insert()

    :ok
  end

  # A creature can drop other things too (the Shadeleaf Mystic carries a quest's starter item).
  defp kills(info, creature_id, n),
    do: Enum.count(1..n, fn _ -> {@skull, 1} in PlayerQuests.quest_drops(info, creature_id) end)

  test "the data names the Deradune humanoids that drop the Humanoid Skull, with the page's share" do
    for id <- @droppers do
      assert [%{item_id: @skull, chance: chance}] = Store.creature_item_drops(id)
      assert chance > 0.3 and chance < 0.6
    end

    # A creature no entry names drops none.
    assert Store.creature_item_drops(11_061) == []
  end

  test "the beasts of Deradune drop the Animal Skull" do
    # Swifthart Elder and Calf (seen in the recording), Coastal Hookjaw, Gnarlfoot Climber, Whitepaw Pouncer.
    for id <- [9_613, 9_614, 9_608, 9_570, 9_592] do
      assert [%{item_id: @animal_skull, chance: chance}] = Store.creature_item_drops(id)
      assert chance > 0.3 and chance < 0.6
    end
  end

  test "a kill of a dropper sometimes gives one skull, about as often as the page records" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)

    for id <- @droppers do
      got = kills(info(character), id, 400)
      assert got > 100 and got < 260, "creature #{id} dropped a skull #{got} times in 400 kills"
    end

    assert PlayerQuests.quest_drops(info(character), 11_061) == []
  end

  test "a player who holds a skull gets more: each one placed is used up" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)
    put_item(character, @skull)

    assert kills(info(character), 23_450, 100) > 10
  end

  test "a kill puts the skull in the bags" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)
    info = info(character)

    {info, _packets} =
      Enum.find_value(1..100, fn _ ->
        {_, packets} = result = PlayerQuests.creature_killed(info, 23_450)
        Enum.any?(packets, &match?({:player, :server_item_add, _}, &1)) && result
      end) || flunk("100 kills dropped no skull")

    assert is_map(info)
    assert Inventory.item_count(Inventory.load(character.id), @skull) == 1
  end
end
