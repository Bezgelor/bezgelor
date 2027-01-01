defmodule BezgelorWorld.Quest.EveryContingencyTest do
  @moduledoc """
  Every Contingency (5372, Whitevale, GitHub #4212): "Use the Sensor Array to locate ..." (QuestObjective 7913) was done
  by itself on entering Murmurwood Forest. The array, Spell4 29701, is now the step's quest ability, and its cast in
  the forest does the step (`BezgelorWorld.Scripts.EveryContingency`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{Abilities, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Scripts.EveryContingency

  @quest 5372
  @array 29_701
  @array_step 7_913
  # In Murmurwood Forest, 50 m from the middle of the step's marker.
  @forest {2660.6, -960.2, -669.4}

  defp log(progress),
    do: QuestLog.new([%{id: @quest, state: 1, flags: 2, objectives: progress, reset: nil}])

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  test "the array is the step's ability while the step is open" do
    assert Abilities.designed_cast_objective(@array) == @array_step
    assert {@array, @array_step} in Abilities.wanted(log([0, 0, 0]))
    refute {@array, @array_step} in Abilities.wanted(log([1, 0, 0]))
    assert {EveryContingency, nil} in BezgelorWorld.Script.Registry.lookup(:spell, @array)
  end

  test "the step is no place, a trail without an ability still is one" do
    {:ok, info} = Info.get(@quest)
    step = Enum.find(info.objectives, &(&1.id == @array_step))
    assert ObjectiveRules.trail?(step)
    refute ObjectiveRules.location_objective?(step)

    # "Follow the mist trail" (Tracking Mistclaw, 6584).
    {:ok, info} = Info.get(6584)
    trail = Enum.find(info.objectives, &(&1.id == 14_166))
    assert ObjectiveRules.location_objective?(trail)
  end

  defp at(position) do
    id = 75_372 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0, 0], reset: nil})
    zone = start_zone(world_id: 51, scripts: [{:spell, [@array], EveryContingency, nil}])
    guid = enter(zone, connection(), id: id, position: position, character: [level: 25, faction_id: 166], health: 1_000_000)
    collect_packets(200)
    {id, zone, guid}
  end

  defp use_array(zone, guid),
    do: Instance.cast_objective_ability(zone, guid, %{spell4_id: @array, target_id: 0, client_cast_id: 1})

  test "coming to the forest does nothing, the array used there does the step" do
    {id, zone, guid} = at(@forest)
    {x, y, z} = @forest
    Instance.player_moved(zone, guid, {x + 5.0, y, z}, nil)
    _ = Instance.info(zone)
    assert progress(id) == [0, 0, 0]

    use_array(zone, guid)
    assert eventually(fn -> progress(id) == [1, 0, 0] end, 6_000), "progress: #{inspect(progress(id))}"
  end

  test "the array used away from the forest does not" do
    {x, y, z} = @forest
    {id, zone, guid} = at({x - 400.0, y, z})
    use_array(zone, guid)
    Process.sleep(3_500)
    assert progress(id) == [0, 0, 0]
  end
end
