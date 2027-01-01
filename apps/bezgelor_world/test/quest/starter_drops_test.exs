defmodule BezgelorWorld.Quest.StarterDropsTest do
  @moduledoc """
  Quests started by an item with no quest giver: the creature drops the item, and holding it
  lets the player accept (`tools/quest_starter_drops.py`, docs/design/designed-values.md,
  "Quest starter drops").

    * 7620 (item 20848 "Soul Stone") is attested: the archived Gloomstone the Stranded page
      lists the item among its drops, mapped to creature 37343.
    * 6630 (item 17621) is derived: its text names creature 30321 as the thing the stinger came
      from.
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.Repo
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Info, MemoryStore, QuestLog}

  @quest 7620
  @item 20_848
  @dropper 37_343
  @derived_quest 6630
  @derived_item 17_621
  @derived_dropper 30_321

  test "the data names the dropper of a starter item, for an attested and a derived entry" do
    assert Store.quest_starter_drops(@dropper) == [{@quest, @item}]
    assert Store.quest_starter_drops(@derived_dropper) == [{@derived_quest, @derived_item}]
    # A creature no entry names drops no starter item.
    assert Store.quest_starter_drops(11061) == []

    {:ok, info} = Info.get(@quest)
    assert Info.starter_items(info) == [{@item, 1}]
  end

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

  defp info(character, quests \\ []) do
    %{character: %{id: character.id, level: 3}, quests: QuestLog.new(quests)}
  end

  describe "quest_drops/2" do
    test "the dropper's kill gives the starter item once, while the quest is not taken" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      info = info(character)

      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info, @dropper) == [{@item, 1}]
      # Kills never make more than the one the quest starts from.
      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info, @dropper) == [{@item, 1}]
      assert {_info, packets} = BezgelorWorld.Zone.PlayerQuests.creature_killed(info, @dropper)
      # The ServerItemAdd tells the client; the item is in the bags now.
      assert Enum.any?(packets, &match?({:player, :server_item_add, _}, &1))
      assert Inventory.item_count(Inventory.load(character.id), @item) == 1
    end

    test "holding the item drops nothing more" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      put_item(character, @item)

      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info(character), @dropper) == []
    end

    test "a quest already in the log drops nothing more" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      # Accepted (1), Achieved (2) and Completed (3) all count: the quest is taken.
      for state <- [1, 2, 3] do
        quests = [%{id: @quest, state: state, flags: 0, objectives: [], reset: nil}]

        assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info(character, quests), @dropper) ==
                 []
      end
    end

    test "a character who can never take the quest gets no starter item" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      # 7620 is an Exile quest with no class or race condition: a Dominion character never takes it.
      base = info(character)
      who = %{id: character.id, level: 3, race: 1, class: 1}
      dominion = %{base | character: Map.put(who, :faction_id, 166)}
      exile = %{base | character: Map.put(who, :faction_id, 167)}

      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(dominion, @dropper) == []
      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(exile, @dropper) == [{@item, 1}]
    end

    # #2350: {creature, the bounty from the board, the quest the trophy starts, the trophy}.
    for {creature, bounty, quest, item} <- [
          {52_400, 9041, 9042, 32_926},
          {26_099, 5937, 5939, 14_770},
          {25_302, 5765, 7026, 18_063}
        ] do
      test "the kill that bounty #{bounty} asks for does not drop the trophy of its twin #{quest}" do
        {creature, bounty, quest, item} =
          {unquote(creature), unquote(bounty), unquote(quest), unquote(item)}

        assert {quest, item} in Store.quest_starter_drops(creature)
        {:ok, info_q} = Info.get(quest)
        # 0 Exile, 1 Dominion, 2 both.
        faction = if Info.field(info_q, :questPlayerFactionEnum) == 1, do: 166, else: 167
        character = create_character!(create_account().id)
        MemoryStore.reset(character.id)
        on_exit(fn -> MemoryStore.reset(character.id) end)

        # Nobody has taken the bounty: the trophy drops and starts the other half.
        without = %{info(character) | character: %{id: character.id, level: 30, faction_id: faction}}
        assert {item, 1} in BezgelorWorld.Zone.PlayerQuests.quest_drops(without, creature)

        {:ok, bounty_q} = Info.get(bounty)
        {:ok, log, _events} = QuestLog.add(QuestLog.new(), bounty_q)
        on_bounty = %{without | quests: log}
        assert QuestLog.quest_state(log, bounty) == QuestLog.state(:accepted)
        {after_kill, _out} = BezgelorWorld.Zone.PlayerQuests.creature_killed(on_bounty, creature)

        assert QuestLog.quest_state(after_kill.quests, bounty) == QuestLog.state(:achieved)
        assert Inventory.item_count(Inventory.load(character.id), item) == 0
      end
    end

    # GitHub #4491: the client refuses the item until the quests before it are done.
    for {faction, dropper, quest, item, previous} <- [
          {167, 43_564, 7880, 35_256, [7868, 7870]},
          {166, 38_170, 7881, 35_257, [7869, 7871]}
        ] do
      test "the jetpacks of #{quest} drop once the two quests before it are done" do
        {faction, dropper, quest, item, [first, second]} =
          {unquote(faction), unquote(dropper), unquote(quest), unquote(item), unquote(previous)}

        assert {quest, item} in Store.quest_starter_drops(dropper)
        character = create_character!(create_account().id)
        MemoryStore.reset(character.id)
        on_exit(fn -> MemoryStore.reset(character.id) end)

        # A player at level 35 who has done the quests `done`, after the kill of a dropper.
        kill = fn done ->
          quests = for id <- done, do: %{id: id, state: 3, flags: 0, objectives: [], reset: nil}
          who = %{id: character.id, level: 35, race: 1, class: 1, faction_id: faction}
          player = %{info(character, quests) | character: who}
          {_info, _out} = BezgelorWorld.Zone.PlayerQuests.creature_killed(player, dropper)
          Inventory.item_count(Inventory.load(character.id), item)
        end

        assert kill.([]) == 0
        assert kill.([first]) == 0
        assert kill.([second]) == 0
        assert kill.([first, second]) == 1
      end
    end

    test "another creature drops no starter item" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info(character), 11061) == []
    end

    test "the derived dropper works the same way" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)

      assert BezgelorWorld.Zone.PlayerQuests.quest_drops(info(character), @derived_dropper) == [
               {@derived_item, 1}
             ]
    end
  end

  describe "QuestLog.accept/3" do
    defp ctx(overrides) do
      Map.merge(
        %{
          visible_creatures: MapSet.new(),
          level: 3,
          race: 1,
          class: 1,
          faction: 167,
          meets_prerequisite: fn _ -> true end,
          item: nil,
          now: ~U[2026-10-10 12:00:00Z]
        },
        overrides
      )
    end

    test "the quest is accepted while its starter item is held, with no quest giver near" do
      assert BezgelorWorld.Quest.Relations.givers(@quest) == []

      assert {:ok, log, _events} =
               QuestLog.accept(QuestLog.new(), @quest, ctx(%{holds_item?: &(&1 == @item)}))

      assert QuestLog.quest_state(log, @quest) in [1, 2]
    end

    test "without the item the quest still needs its call (it has no giver)" do
      assert {:error, :no_call} =
               QuestLog.accept(QuestLog.new(), @quest, ctx(%{holds_item?: fn _ -> false end}))

      assert {:error, :no_call} =
               QuestLog.accept(QuestLog.new(), @quest, ctx(%{holds_item?: fn _ -> false end}))
    end

    test "the prerequisites still apply after the item" do
      assert {:error, :prerequisites} =
               QuestLog.accept(
                 QuestLog.new(),
                 @quest,
                 ctx(%{level: 1, holds_item?: &(&1 == @item)})
               )
    end

    test "an item starts the quest as before, and the wrong item is refused" do
      item = %{item_id: @item, quest2_id_activation: @quest}
      assert {:ok, _log, _events} = QuestLog.accept(QuestLog.new(), @quest, ctx(%{item: item}))

      assert {:error, :invalid_item} =
               QuestLog.accept(
                 QuestLog.new(),
                 @quest,
                 ctx(%{item: %{item_id: @item, quest2_id_activation: 1}})
               )
    end
  end

  describe "PlayerQuests.accept/5" do
    test "the held item lets the client's ClientQuestAccept through, with no giver near" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)
      put_item(character, @derived_item)

      # 6630 has no giver and no communicator offer: only the held item can start it.
      refute BezgelorWorld.Quest.Communicator.offers?(@derived_quest, %{})

      player = %{
        character: %{id: character.id, level: 4, race: 1, class: 1, faction_id: 167},
        quests: QuestLog.new()
      }

      {player, _out} = BezgelorWorld.Zone.PlayerQuests.accept(player, @derived_quest, 300, %{})

      assert QuestLog.quest_state(player.quests, @derived_quest) in [1, 2]
      MemoryStore.reset(character.id)
    end

    test "without the item the same accept is refused" do
      character = create_character!(create_account().id)
      MemoryStore.reset(character.id)

      # 6630 is not offered by a communicator call either, so only the item can start it.
      refute BezgelorWorld.Quest.Communicator.offers?(@derived_quest, %{})

      player = %{
        character: %{id: character.id, level: 4, race: 1, class: 1, faction_id: 167},
        quests: QuestLog.new()
      }

      {player, _out} = BezgelorWorld.Zone.PlayerQuests.accept(player, @derived_quest, 300, %{})

      assert QuestLog.quest_state(player.quests, @derived_quest) == nil
      MemoryStore.reset(character.id)
    end
  end
end
