defmodule BezgelorWorld.Zone.PublicSafetyTest do
  @moduledoc """
  Settler public safety missions (PathSettlerSheriff): the mission is its quests. A quest handed in while the character was
  on another path was never counted, and most of these quests are done once, so the mission stayed open for good.
  "Killing the Dead" (3051, Celestion, Exile) has one quest, 6906.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Paths, as: PathData
  alias BezgelorWorld.Path.MemoryStore, as: PathStore
  alias BezgelorWorld.Path.Settler
  alias BezgelorWorld.Quest.MemoryStore, as: QuestStore

  @moduletag timeout: 300_000

  @mission 3051
  @quest 6906
  # "Monsters in the Woods" (3043, Celestion, Exile) has two.
  @two_quests 3043
  @first 7001
  @second 7108
  @celestion 248
  @galeras 137
  @settler 1
  @at {3114.9, -927.2, -2875.7}

  setup do
    id = 76_000 + System.unique_integer([:positive])

    reset = fn ->
      PathStore.reset(id)
      QuestStore.reset(id)
    end

    reset.()
    on_exit(reset)
    zone = start_zone(world_id: 51, instance_id: 870_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  defp done_before(id, quest \\ @quest),
    do: QuestStore.save_quest(id, %{id: quest, state: 3, flags: 0, objectives: [1], reset: nil})

  defp join(zone, id, path, world_zone \\ @celestion) do
    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 14, faction_id: 167, active_path: path, world_zone_id: world_zone],
        health: 1_000_000
      )

    _ = Instance.info(zone)
    guid
  end

  defp hand_in(zone, guid, quest) do
    assert {:ok, {:added, ^quest, _}} = Instance.quest_command(zone, guid, {:add, quest})
    assert {:ok, {:finished, ^quest, _}} = Instance.quest_command(zone, guid, {:finish, quest})
  end

  defp progress(id, mission), do: Map.get(PathStore.dump(id).missions, mission)
  defp completed?(id, mission \\ @mission), do: match?(%{completed: true}, progress(id, mission))

  test "the mission has the one quest" do
    assert Settler.sheriff_bit(PathData.mission(@mission), @quest) == 0
  end

  test "a quest done before counts when the Settler enters the zone", %{id: id, zone: zone} do
    done_before(id)
    join(zone, id, @settler)
    assert eventually(fn -> completed?(id) end, 3_000)
  end

  test "a quest done on another path counts when the character takes up the path in the zone", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, 3)
    hand_in(zone, guid, @quest)
    refute completed?(id)

    Instance.path(zone, guid, {:force_change, @settler})
    assert eventually(fn -> completed?(id) end, 3_000)
  end

  test "a quest done before counts when the Settler walks over the border into the zone", %{
    id: id,
    zone: zone
  } do
    done_before(id)
    guid = join(zone, id, @settler, @galeras)
    refute completed?(id)

    Instance.path(zone, guid, {:zone, @celestion})
    assert eventually(fn -> completed?(id) end, 3_000)
  end

  test "a mission of two quests counts the one done before, then the other", %{
    id: id,
    zone: zone
  } do
    mission = PathData.mission(@two_quests)
    assert Settler.sheriff_bit(mission, @first) == 0
    assert Settler.sheriff_bit(mission, @second) == 1

    done_before(id, @first)
    guid = join(zone, id, @settler)
    assert eventually(fn -> match?(%{objective_flags: 1}, progress(id, @two_quests)) end, 3_000)

    # Coming back into the zone changes nothing.
    Instance.path(zone, guid, {:zone, @celestion})
    _ = Instance.info(zone)
    assert %{objective_flags: 1, completed: false} = progress(id, @two_quests)

    hand_in(zone, guid, @second)
    assert eventually(fn -> completed?(id, @two_quests) end, 3_000)
  end

  test "a quest handed in as a Settler counts at once, and nothing before that", %{
    id: id,
    zone: zone
  } do
    guid = join(zone, id, @settler)
    refute completed?(id)

    hand_in(zone, guid, @quest)
    assert eventually(fn -> completed?(id) end, 3_000)
  end
end
