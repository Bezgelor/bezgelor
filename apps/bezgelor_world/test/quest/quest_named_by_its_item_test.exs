defmodule BezgelorWorld.Quest.QuestNamedByItsItemTest do
  @moduledoc """
  Four quests that nobody could take (#233). No creature gives them, and their Quest2 row has no `preq_item`: only the
  item names the quest (Item2 `quest2IdActivation`). An archived page has each item among the drops of one named creature:

    * "A Heart of Stone" (4968): Stonefist's Heart (12648) from Stonefist (19167) in Algoroc;
    * "The Core of Stonemore" (4988): Stonemore's Core (12758) from Stonemore (19377) in Algoroc;
    * "Topple the Colossus" (8958, Exile, and 8959, Dominion): the ribs (29667, 30396) of Hagus (20416) and Traggis (23391)
      in Whitevale. The bounty boards give the same bounty as 5160 and 5453, and each half shuts the other out
      (Quest2 `questIdExclusionPreq0`).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  @exile 167
  @dominion 166

  # {quest, item, dropper, receiver, faction}
  @quests [
    {4968, 12_648, 19_167, 20_341, @exile},
    {4988, 12_758, 19_377, 18_010, @exile},
    {8958, 29_667, 20_416, 20_418, @exile},
    {8959, 30_396, 23_391, 22_464, @dominion}
  ]

  # {the bounty from the board, the half its trophy starts, item, dropper, faction}
  @bounties [
    {5160, 8958, 29_667, 20_416, @exile},
    {5453, 8959, 30_396, 23_391, @dominion},
    # Two whose Quest2 row does have the `preq_item`: The Wallbreaker and The Gatecrusher.
    {7677, 7678, 21_417, 39_644, @dominion},
    {8133, 8134, 29_202, 58_620, @exile}
  ]

  defp player(faction, quests \\ []) do
    character = create_character!(create_account().id)
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    %{
      character: %{id: character.id, level: 25, race: 1, class: 1, faction_id: faction},
      quests: QuestLog.new(for {id, state} <- quests, do: quest(id, state))
    }
  end

  defp quest(id, state) do
    {:ok, info} = Info.get(id)

    %{
      id: id,
      state: state,
      flags: 0,
      objectives: Enum.map(info.objectives, fn _ -> 0 end),
      reset: nil
    }
  end

  defp held(player, item_id),
    do: Inventory.item_count(Inventory.load(player.character.id), item_id)

  defp slot(player, item_id) do
    bags = Inventory.load(player.character.id).bags[1]
    Enum.find_value(bags.items, fn {index, item} -> if item.item_id == item_id, do: index end)
  end

  defp kill(player, creature_id) do
    {player, _out} = PlayerQuests.creature_killed(player, creature_id)
    player
  end

  test "the item is the only way in, and the creatures stand in the world" do
    {:ok, spawns, _designed} = Creatures.world_spawn_defs(51)
    standing = MapSet.new(spawns, & &1.creature_id)

    for {quest_id, item_id, dropper, receiver, _faction} <- @quests do
      {:ok, info} = Info.get(quest_id)
      assert Relations.givers(quest_id) == []
      assert Info.field(info, :preq_item) == 0
      assert Info.starter_items(info) == [{item_id, 1}]
      assert Store.quest_starter_drops(dropper) == [{quest_id, item_id}]
      assert receiver in Relations.receivers(quest_id)
      assert dropper in standing, "#{dropper} stands nowhere"
      assert receiver in standing, "#{receiver} stands nowhere"
    end
  end

  test "an item is no starter of a quest somebody gives, or of a task on the map" do
    # The Loftite Railgun 6937 names 3769, which 35865 gives; the Head of Rotterloam 16132 names the task 6525.
    for {quest_id, item_id} <- [{3769, 6937}, {6525, 16_132}] do
      assert Store.quest_started_by(quest_id) == [item_id]
      {:ok, info} = Info.get(quest_id)
      assert Info.starter_items(info) == []
    end
  end

  for {quest_id, item_id, dropper, receiver, faction} <- @quests do
    test "quest #{quest_id} can be played from the kill to its end" do
      {quest_id, item_id, dropper, receiver, faction} =
        {unquote(quest_id), unquote(item_id), unquote(dropper), unquote(receiver),
         unquote(faction)}

      player = player(faction)

      # One item, however often the creature dies.
      player = player |> kill(dropper) |> kill(dropper)
      assert held(player, item_id) == 1

      # Used from its slot in the bags, with nobody near, as the client sends it.
      {player, _out} = PlayerQuests.accept(player, quest_id, 1, %{}, slot(player, item_id))
      assert QuestLog.quest_state(player.quests, quest_id) == QuestLog.state(:achieved)
      player = kill(player, dropper)
      assert held(player, item_id) == 1

      {player, _out} =
        PlayerQuests.complete(player, quest_id, 0, false, %{visible_creatures: [receiver]})

      assert QuestLog.quest_state(player.quests, quest_id) == QuestLog.state(:completed)
      assert held(player, item_id) == 0

      # Done: no second item.
      player = kill(player, dropper)
      assert held(player, item_id) == 0
    end

    test "the other faction gets no item of quest #{quest_id}" do
      other = if unquote(faction) == @exile, do: @dominion, else: @exile
      assert PlayerQuests.quest_drops(player(other), unquote(dropper)) == []
    end
  end

  for {bounty, trophy_quest, item_id, dropper, faction} <- @bounties do
    test "no trophy of #{trophy_quest} while its other half #{bounty} is taken or done" do
      {bounty, trophy_quest, item_id} = {unquote(bounty), unquote(trophy_quest), unquote(item_id)}
      {:ok, info} = Info.get(trophy_quest)
      assert bounty in Info.exclusions(info)

      {dropper, faction} = {unquote(dropper), unquote(faction)}
      assert {item_id, 1} in PlayerQuests.quest_drops(player(faction), dropper)

      for state <- [:accepted, :achieved, :completed] do
        player = player(faction, [{bounty, QuestLog.state(state)}])
        refute {item_id, 1} in PlayerQuests.quest_drops(player, dropper)
      end
    end
  end

  test "the kill the board's bounty asks for gives no rib" do
    player = kill(player(@exile, [{5160, QuestLog.state(:accepted)}]), 20_416)
    assert QuestLog.quest_state(player.quests, 5160) == QuestLog.state(:achieved)
    assert held(player, 29_667) == 0
  end
end
