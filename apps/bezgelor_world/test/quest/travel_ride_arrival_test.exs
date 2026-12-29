defmodule BezgelorWorld.Quest.TravelRideArrivalTest do
  @moduledoc """
  Reports 1660, 1936, 1977: "On to Sylvan Glade" (7006), "Travel to Sylvan Glade" (QuestObjective
  16393, EnterArea) gave no credit to a player who got there without riding the Caravan Kurg to the
  end of its route. The objective is a ride in escort_routes.json, and a ride was the only thing that
  counted it; an EnterArea ride is also done by being at its marker (WorldLocation2 49466), and this one by
  entering WorldZone 300 "Sylvan Glade" (GitHub #3740).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Escorts
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules}

  # Where report 1977 stood: on the marker, in Sylvan Glade.
  @at_marker {2713.7, -909.6, -2443.9}
  # The Kurg Caravan Dealer in Hijunga Village, 700 m away.
  @village {2172.5, -922.2, -1988.1}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 849_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "walking to Sylvan Glade does 'Travel to Sylvan Glade' (16393)", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, %{id: 7006, state: 1, flags: 2, objectives: [1, 0], reset: nil})
    guid = enter(zone, connection(), id: id, position: @village, character: [level: 10])

    Instance.player_moved(zone, guid, @village, nil)
    Process.sleep(500)
    assert objectives(id) == [1, 0]

    Instance.player_moved(zone, guid, @at_marker, nil)
    assert eventually(fn -> objectives(id) == [1, 1] end, 3_000), inspect(objectives(id))
  end

  test "only the EnterArea ride and the marker step ride are also places; the other rides stay as they were" do
    # "Escape the blast" (12933, The Reaper's Harvest 6901), the end of Lukov's Speeder's ride, was a
    # marker step before it was a ride, and stays one.
    assert Enum.filter(rides(), &ObjectiveRules.location_objective?/1) |> Enum.map(& &1.id) ==
             [12_933, 16_393]

    # The ride still ends it: the Kurg's route credits it as before.
    assert Escorts.on_arrival?(16_393)
    assert {7006, 16_393} in Escorts.rides(34_531)
  end

  defp rides do
    for %{kind: "ride", quest_id: q, objective_id: o} <- Store.escort_routes() do
      {:ok, info} = Info.get(q)
      Enum.find(info.objectives, &(&1.id == o))
    end
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, 7006]) || %{})[:objectives]
end
