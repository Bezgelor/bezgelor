defmodule BezgelorWorld.Quest.SideTwinTest do
  @moduledoc """
  "Forgotten Fragment" is two quests with a Weathered Eldan Gauntlet each, 10607 (33018) and 10608 (38030), and only
  10607 goes on for an Exile: the Caretaker's call after 10608 offers the Dominion's "Chosen of the Eldan" (GitHub #4875).
  The Exile's gauntlet is 33018, and an Exile who finished 10608 gets the call all the same.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Repo
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog, SideTwin}
  alias BezgelorWorld.Zone.PlayerQuests

  @dominion 166
  @exile 167

  @goes_on 10_607
  @goes_on_item 33_018
  @ends 10_608
  @ends_item 38_030
  # "Chosen of the Eldan", the Exile's and the Dominion's.
  @chosen_exile 9201
  @chosen_dominion 9202
  # Stormtalon, Mordechai Redmoon, Forgemaster Trogun and Spiritmother Selene in the Veteran dungeons.
  @bosses [24_895, 28_736, 32_533, 33_406]

  @accepted 1
  @achieved 2
  @completed 3

  # Nobody is near: the quests are handed in and taken by Datachron.
  @far %{visible_creatures: [], unit: %{type: :player}}

  defp character(faction) do
    {_account, character} = account_with_character()
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)

    %{
      id: character.id,
      level: 50,
      total_xp: 0,
      rest_bonus_xp: 0,
      race: 1,
      class: 1,
      faction_id: faction
    }
  end

  defp info(character, quests \\ []),
    do: %{character: character, quests: QuestLog.new(quests), guid: 1}

  defp finished(quest_id),
    do: %{id: quest_id, state: @completed, flags: 0, objectives: [], reset: nil}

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

  # From the call: no giver and no item.
  defp take(info, quest_id), do: PlayerQuests.accept(info, quest_id, PlayerQuests.no_item(), @far)

  # [{quest id, state}] of the quest state changes, in their order.
  defp state_changes(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  test "a Veteran dungeon's last boss leaves an Exile the gauntlet that goes on, and not the other" do
    exile = info(character(@exile))
    dominion = info(character(@dominion))

    for boss <- @bosses do
      drops = PlayerQuests.quest_drops(exile, boss)
      assert {@goes_on_item, 1} in drops, "boss #{boss}"
      refute {@ends_item, 1} in drops, "boss #{boss}"

      assert {@ends_item, 1} in PlayerQuests.quest_drops(dominion, boss), "boss #{boss}"
    end
  end

  test "an Exile who holds the other gauntlet uses it, hands the quest in, and can take the next one" do
    character = character(@exile)
    put_item(character, @ends_item)

    {info, _out} = PlayerQuests.accept(info(character), @ends, 1, @far, 0)
    assert QuestLog.quest_state(info.quests, @ends) == @achieved

    {info, out} = PlayerQuests.complete(info, @ends, 0, true, @far)

    # The client rings the call that waits on 10607 as it is told that 10607 is completed.
    assert state_changes(out) == [{@ends, @completed}, {@goes_on, @completed}]
    assert Inventory.item_count(Inventory.load(character.id), @ends_item) == 0

    {info, out} = take(info, @chosen_exile)
    assert QuestLog.quest_state(info.quests, @chosen_exile) in [@accepted, @achieved]
    assert [{@chosen_exile, _} | _] = state_changes(out)
  end

  test "an Exile who finished it before has the call after the next login" do
    character = character(@exile)
    MemoryStore.save_quest(character.id, finished(@ends))

    log = PlayerQuests.load(character)
    told = for %{quest_id: id} <- QuestLog.init_packet(log).completed, do: id
    assert Enum.sort(told) == [@goes_on, @ends]

    {info, _out} = take(%{info(character) | quests: log}, @chosen_exile)
    assert QuestLog.quest_state(info.quests, @chosen_exile) in [@accepted, @achieved]

    # Read from the log each time, never written.
    refute Map.has_key?(MemoryStore.dump(character.id).quests, @goes_on)
  end

  test "a Dominion character goes on from either, and nothing is added" do
    character = character(@dominion)
    MemoryStore.save_quest(character.id, finished(@ends))

    log = PlayerQuests.load(character)
    assert QuestLog.quest_state(log, @goes_on) == nil

    {info, _out} = take(%{info(character) | quests: log}, @chosen_dominion)
    assert QuestLog.quest_state(info.quests, @chosen_dominion) in [@accepted, @achieved]
  end

  test "a twin that is in progress stays as it is" do
    character = character(@exile)
    active = %{id: @goes_on, state: @achieved, flags: 0, objectives: [], reset: nil}
    log = QuestLog.new([finished(@ends), active])

    assert SideTwin.settle(log, character) == {log, []}
  end

  test "of all quests only 10608 has such a twin, for an Exile" do
    found =
      for row <- BezgelorData.list_quests(),
          id = Map.get(row, :id) || Map.get(row, :ID),
          faction <- [@dominion, @exile],
          twin = SideTwin.twin(id, %{faction_id: faction, race: 1, class: 1}),
          do: {faction, id, twin}

    assert found == [{@exile, @ends, @goes_on}]
  end
end
