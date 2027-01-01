defmodule BezgelorWorld.Zone.FiredEmployeesLeaveTest do
  @moduledoc """
  "You're Fired!" (5836), QuestObjective 8933 "Fire Protostar Employees in Prosperity Junction": TalkTo 26286,
  count 8, with sixteen employees in the place. The client marks people by their Creature2, so one who had
  counted looked like the others, and talking to them again gave nothing (GitHub #2918).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.{MemoryStore, ObjectiveRules}
  alias BezgelorWorld.Zone.Instance

  @quest 5836
  @employee 26_286
  # Two employees of Prosperity Junction (creature_spawns.json, world 51) and a place between them.
  @first {3079.599, -1021.215, 668.2586}
  @second {3087.192, -1019.294, 656.9286}
  @between {3083.4, -1020.0, 662.6}

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 51, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "an employee who was fired leaves that player's view, the others stay", %{
    id: id,
    zone: zone
  } do
    save_quest(id, 0)
    guid = enter_town(zone, id)
    other = enter_town(zone, id + 1)
    first = employee(zone, @first)
    second = employee(zone, @second)

    Instance.entity_interact(zone, guid, first)
    assert eventually(fn -> progress(id) == 1 end, 5_000)

    assert eventually(fn -> hidden?(zone, guid, first) end, 6_000),
           "the fired employee is still offered to the player"

    refute hidden?(zone, guid, second)
    refute hidden?(zone, other, first)

    # A further talk counts nothing; the next employee does.
    Instance.entity_interact(zone, guid, first)
    Instance.entity_interact(zone, guid, second)
    assert eventually(fn -> progress(id) == 2 end, 5_000)
    assert eventually(fn -> hidden?(zone, guid, second) end, 6_000)
    assert script_errors(zone) == []
  end

  test "the last one to be fired leaves too, and giving the quest up brings them back", %{
    id: id,
    zone: zone
  } do
    save_quest(id, 7)
    guid = enter_town(zone, id)
    first = employee(zone, @first)

    Instance.entity_interact(zone, guid, first)
    assert eventually(fn -> progress(id) == 8 end, 5_000)
    assert eventually(fn -> hidden?(zone, guid, first) end, 6_000)

    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> not hidden?(zone, guid, first) end, 6_000)
    assert script_errors(zone) == []
  end

  test "only steps that name one person several times send people off" do
    # QuestObjective rows: 8933 and 14009 (count 8 and 10); a hidden count (8857); one person (12684).
    step = %{type: 3, data: @employee, count: 8, flags: 4}
    assert ObjectiveRules.dismisses?(step)
    assert ObjectiveRules.dismisses?(%{step | data: 39_002, count: 10, flags: 0})
    refute ObjectiveRules.dismisses?(%{step | data: 26_210, count: 1000, flags: 0x29})
    refute ObjectiveRules.dismisses?(%{step | data: 32_877, count: 1, flags: 0x83})
    refute ObjectiveRules.dismisses?(%{step | type: 18, data: 2794, count: 6})
  end

  defp save_quest(id, count) do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 1,
      flags: 2,
      objectives: [count],
      reset: nil
    })
  end

  defp progress(id),
    do: id |> MemoryStore.dump() |> get_in([:quests, @quest, :objectives]) |> List.first()

  defp enter_town(zone, id) do
    enter(zone, connection(),
      id: id,
      position: @between,
      character: [level: 32, faction_id: 166],
      health: 10_000
    )
  end

  defp employee(zone, position) do
    [unit] = creatures_of(zone, @employee, position, 3.0)
    unit.entity.guid
  end

  defp hidden?(zone, guid, unit), do: MapSet.member?(Instance.hidden_units(zone, guid), unit)
end
