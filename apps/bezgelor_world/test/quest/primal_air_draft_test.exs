defmodule BezgelorWorld.Quest.PrimalAirDraftTest do
  @moduledoc """
  GitHub #2409, "If It Ain't Broke, Break It" (4908, Galeras, Skywind Ruins): with every Primal Air Anomaly dispersed
  the quest stayed open at "6913 0/1, 6914 0/1" and Belle Walker did not take it.

  Both are hidden steps. 6913 names the Primal Air Draft (Creature2 18477, "Q4908 Boost Cloud"), which stood beside
  Belle, where nothing leads the player and nothing counts it. In a recording of the live game
  (https://www.youtube.com/watch?v=PUws8iJ3Smk&t=323) the Draft belongs to the Eldan Power Converters: its name comes up in
  the moment the player moves into one, with the boost and the end of the step "Gain a jump boost" (7140). At 9:15 the
  last anomaly makes the quest ready to hand in. So the converter does 6913 too, and 6914, which names nothing, follows
  the others.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}

  # Galeras is in world 51 (Alizar), as is Algoroc: its zone loads thousands of spawns.
  @moduletag timeout: 240_000

  @world 51
  @quest 4908
  @draft 18_477
  @anomaly 18_481
  @belle 18_489
  @converters [23_739, 23_741, 23_742]
  # The converter at WorldLocation2 14262, and Belle at the quest's receiver location (13497).
  @converter {5679.9, -1003.6, -2992.9}
  @belle_at {5657.3, -983.5, -3170.0}

  describe "in the zone" do
    setup do
      id = 74_500 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(world_id: @world, instance_id: 845_000 + System.unique_integer([:positive]))

      {:ok, id: id, zone: zone}
    end

    test "a converter and ten anomalies make the quest ready, and Belle takes it", %{
      id: id,
      zone: zone
    } do
      save(id, [0, 0, 0, 0])
      {x, y, z} = @converter
      guid = enter(zone, connection(), id: id, position: {x - 6.0, y, z}, character: [level: 18])

      Instance.player_moved(zone, guid, {x + 6.0, y + 0.5, z}, nil)

      assert eventually(fn -> objectives(id) == [1, 0, 1, 0] end, 5_000),
             "after the converter: #{inspect(quest(id))}"

      anomalies = creatures_of(zone, @anomaly, @converter)
      assert length(anomalies) == 10
      for unit <- anomalies, do: Instance.player_moved(zone, guid, unit.entity.position, nil)

      assert eventually(fn -> state(id) == 2 end, 5_000),
             "after the last anomaly: #{inspect(quest(id))}"

      hand_in(zone, id, guid)
    end

    # GitHub #4415: they hung near the ground, counted for who walked under them, and stayed in view.
    test "an anomaly hangs out of a plain jump's reach, counts for the boosted one and goes", %{id: id, zone: zone} do
      save(id, [1, 0, 1, 0])
      anomalies = creatures_of(zone, @anomaly, @converter)
      # Two that stand well apart from the others.
      [first, second | _] =
        for a <- anomalies, Enum.all?(anomalies -- [a], &(across(a, &1) > 15.0)), do: a

      {x, y, z} = first.entity.position
      guid = enter(zone, connection(), id: id, position: {x - 8.0, y - 10.0, z}, character: [level: 18])

      # Under it on foot, and with a jump of 3 m.
      for height <- [0.0, 3.0] do
        Instance.player_moved(zone, guid, {x - 8.0, y - 10.0, z}, nil)
        Instance.player_moved(zone, guid, {x, y - 10.0 + height, z}, nil)
        Instance.player_moved(zone, guid, {x + 8.0, y - 10.0, z}, nil)
      end

      _ = Instance.info(zone)
      assert Enum.at(objectives(id), 1) == 0, "walking under the anomaly counted"

      through = fn {x, y, z} ->
        Instance.player_moved(zone, guid, {x - 6.0, y - 2.0, z}, nil)
        Instance.player_moved(zone, guid, {x + 6.0, y - 2.0, z}, nil)
        _ = Instance.info(zone)
      end

      through.({x, y, z})
      assert eventually(fn -> Enum.at(objectives(id), 1) == 1 end, 5_000)

      # It has gone for this player: a second jump gives nothing, another anomaly does.
      unit = first.entity.guid
      assert_receive {:connection_message, {:hide_creature, ^unit}}, 5_000
      through.({x, y, z})
      assert Enum.at(objectives(id), 1) == 1
      through.(second.entity.position)
      assert eventually(fn -> Enum.at(objectives(id), 1) == 2 end, 5_000)
    end

    test "a quest saved with both steps open can be handed in", %{id: id, zone: zone} do
      save(id, [1, 10, 0, 0])
      guid = enter(zone, connection(), id: id, position: @belle_at, character: [level: 18])
      hand_in(zone, id, guid)
    end

    test "the Drafts stand in the converters and nowhere else", %{zone: zone} do
      # To the centimetre: a designed place keeps three decimals of the captured one.
      places = fn creature ->
        for %{entity: %{position: {x, y, z}}} <- creatures_of(zone, creature, @converter),
            do: {Float.round(x, 2), Float.round(y, 2), Float.round(z, 2)}
      end

      assert Enum.sort(places.(@draft)) == @converters |> Enum.flat_map(places) |> Enum.sort()
    end
  end

  describe "a saved quest" do
    test "with every anomaly dispersed is ready to hand in" do
      assert %{state: 2, objectives: [1, 10, 1, 1]} = load([1, 10, 0, 0])
    end

    test "with anomalies left keeps its count, and the last of them makes it ready" do
      assert %{state: 1, objectives: [1, 9, 1, 0]} = load([1, 9, 0, 0])

      {:ok, log, _events} = QuestLog.objective_update(log([1, 9, 0, 0]), 12, @anomaly, 1)
      assert %{state: 2, objectives: [1, 10, 1, 1]} = log.quests[@quest]
    end

    test "with no converter used has nothing done" do
      assert %{state: 1, objectives: [0, 0, 0, 0]} = load([0, 0, 0, 0])
    end
  end

  # -- helpers --------------------------------------------------------------------------------

  defp hand_in(zone, id, guid) do
    assert [_ | _] = creatures_of(zone, @belle, @belle_at, 5.0)
    Instance.player_moved(zone, guid, @belle_at, nil)
    Instance.quest_complete(zone, guid, @quest, 0, false)
    assert eventually(fn -> state(id) == 3 end, 5_000), "not handed in: #{inspect(quest(id))}"
  end

  defp across(%{entity: %{position: {x1, _, z1}}}, %{entity: %{position: {x2, _, z2}}}),
    do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)

  defp saved(objectives),
    do: %{id: @quest, state: 1, flags: 2, objectives: objectives, reset: nil}

  defp save(id, objectives), do: MemoryStore.save_quest(id, saved(objectives))
  defp log(objectives), do: QuestLog.new([saved(objectives)])
  defp load(objectives), do: log(objectives).quests[@quest]

  defp quest(id), do: Enum.find(MemoryStore.load(id), &(&1.id == @quest))
  defp state(id), do: quest(id)[:state]
  defp objectives(id), do: quest(id)[:objectives]
end
