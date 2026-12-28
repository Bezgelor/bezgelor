defmodule BezgelorWorld.Quest.GatedStarterUnitsTest do
  @moduledoc """
  Units that hand out the item which starts a quest. GitHub #2752 (report 3309): the Alchemist's Notes 31162 in
  Grimwatch Outpost, Ellevar, could be used and gave nothing, so "Warning Signs" (6658) could not be started. The unit's
  own gate (Prerequisite 14003) asks that 6658 is untaken and its starter item 17391 is not held. The Mask of Life 39756
  in Wilderrun has the same gate for 7987 and item 21452 (Prerequisite 20594).

  A real character and inventory: the item is counted where the player would hold it.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.ScriptCase, only: [connection: 0, enter: 3, eventually: 2]

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @moduletag timeout: 180_000

  @world 22

  # {unit, where it stands, quest, starter item, a level that can take the quest}
  @units [
    {31_162, {-1792.765, -703.762, -3226.153}, 6658, 17_391, 15},
    {39_756, {1875.602, -753.2513, -4661.926}, 7987, 21_452, 40}
  ]

  setup do
    id = 853_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(@world, id, %{id: @world, name: "Olyssia"})
    on_exit(fn -> InstanceSupervisor.stop_instance(@world, id) end)
    # The spawns load in handle_continue: this waits for them.
    _ = :sys.get_state(Instance.via_tuple(@world, id), 120_000)

    {_account, character} =
      account_with_character(%{
        name: "Notes#{System.unique_integer([:positive])}",
        race: 1,
        faction_id: 166
      })

    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, zone: {@world, id}, character: character}
  end

  defp held(character_id, item_id) do
    for %{item_id: ^item_id, quantity: n} <- BezgelorDb.Inventory.get_items(character_id),
        reduce: 0,
        do: (total -> total + n)
  end

  for {unit, at, quest, item, level} <- @units do
    @at at

    test "#{unit} hands out item #{item} of quest #{quest}, once", %{zone: zone, character: c} do
      {x, y, z} = @at
      assert {unquote(quest), unquote(item)} in Store.quest_starter_drops(unquote(unit))

      guid =
        enter(zone, connection(),
          id: c.id,
          position: {x + 1.0, y, z},
          character: [level: unquote(level), faction_id: 166]
        )

      assert [%{entity: %{guid: unit_guid}}] =
               zone
               |> Instance.creatures_in_range(@at, 1.0)
               |> Enum.filter(&(&1.entity.creature_id == unquote(unit)))

      assert held(c.id, unquote(item)) == 0
      Instance.activate_unit(zone, guid, unit_guid, :cast, 7)
      assert eventually(fn -> held(c.id, unquote(item)) == 1 end, 10_000)

      # Holding it, or with the quest taken, the unit has nothing more to give.
      holder = %{
        character: %{id: c.id, level: unquote(level), race: 1, class: 1, faction_id: 166},
        quests: BezgelorWorld.Quest.QuestLog.new()
      }

      assert PlayerQuests.quest_drops(holder, unquote(unit)) == []

      # The item starts the quest, with no quest giver near.
      {holder, _out} = PlayerQuests.accept(holder, unquote(quest), 300, %{})
      assert BezgelorWorld.Quest.QuestLog.quest_state(holder.quests, unquote(quest)) in [1, 2]
    end
  end
end
