defmodule BezgelorWorld.Quest.CreatureItemDropsTest do
  @moduledoc """
  The Humanoid Skull (item 6200) that the Bloodfeast Head Pikes of the Bloodfire Blood Ritual
  (PublicEvent 96, issue 1052) ask the player to carry. Nothing named a dropper, so no player
  could use a pike. The Deadwind and Shadeleaf humanoids of Deradune drop it, as an archived
  Jabbithole page records (`priv/data/designed_item_drops.json`, docs/design/designed-values.md,
  "Creature item drops"). The pikes take an Animal Skull (6167) as well, which the event's text names
  beside it: the animals of Deradune drop that one, by design.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.Repo
  alias BezgelorWorld.{Faction, Inventory}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @skull 6_200
  # Deadwind Jackal, Deadwind Caster, Shadeleaf Mystic.
  @droppers [23_450, 23_456, 9_636]
  @animal_skull 6_167
  # Zomclaw Scavenger, Ungala Shocker, Coarsehair Bull, Gnarlfoot Climber: what lives round Bloodfire Village.
  @animals [9_579, 9_603, 9_620, 9_570]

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

  test "a kill of a dropper sometimes gives one skull, about as often as the page records" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)

    for id <- @droppers do
      got = kills(info(character), id, 400)
      assert got > 100 and got < 260, "creature #{id} dropped a skull #{got} times in 400 kills"
    end

    assert PlayerQuests.quest_drops(info(character), 11_061) == []
  end

  test "the animals round Bloodfire Village drop the Animal Skull, one while the player holds none" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)

    skulls = fn id, n ->
      Enum.count(1..n, fn _ ->
        {@animal_skull, 1} in PlayerQuests.quest_drops(info(character), id)
      end)
    end

    for id <- @animals do
      assert [%{item_id: @animal_skull}] = Store.creature_item_drops(id)
      got = skulls.(id, 400)
      assert got > 100 and got < 260, "creature #{id} dropped a skull #{got} times in 400 kills"
    end

    put_item(character, @animal_skull)
    assert skulls.(hd(@animals), 100) == 0
  end

  test "every animal that drops the Animal Skull is one that both sides can fight" do
    droppers =
      for %{id: id} <- Store.list(:creatures),
          Enum.any?(Store.creature_item_drops(id), &(&1.item_id == @animal_skull)),
          do: id

    assert length(droppers) == 41

    for id <- droppers, {side, faction} <- [Dominion: 166, Exile: 167] do
      {:ok, creature} = Store.get_creature_full(id)
      player = %{type: :player, faction: faction, reputation: %{}}

      assert Faction.units_hostile?(player, %{creature_id: id, faction: creature.factionId}),
             "no #{side} player can attack #{id}"
    end
  end

  test "a player who holds a skull gets no second one" do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)
    put_item(character, @skull)

    assert kills(info(character), 23_450, 100) == 0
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
