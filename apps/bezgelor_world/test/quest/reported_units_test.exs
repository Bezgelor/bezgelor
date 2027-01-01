defmodule BezgelorWorld.Quest.ReportedUnitsTest do
  @moduledoc """
  Player reports that a quest object or NPC cannot be used or gives no credit (#1153, #1176),
  which work now. Each test puts a player on the reported step beside the unit in the real world and
  uses it the way the client does. What the client itself offers (its mouse pick, its AnimState
  prerequisites) is not run here.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Path
  alias BezgelorWorld.Quest.MemoryStore

  @moduletag timeout: 300_000

  @dominion 166

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    Path.MemoryStore.reset(id)

    on_exit(fn ->
      MemoryStore.reset(id)
      Path.MemoryStore.reset(id)
    end)

    {:ok, id: id}
  end

  defp zone(world),
    do: start_zone(world_id: world, instance_id: 840_000 + System.unique_integer([:positive]))

  defp quest(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp progress(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest]) || %{}

  defp join(zone, id, {x, y, z}, level, faction, character \\ []) do
    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 1.5, y, z},
        character: [level: level, faction_id: faction] ++ character,
        health: 1_000_000
      )

    collect_packets(300)
    guid
  end

  defp shown?(zone, guid, unit),
    do: not MapSet.member?(Instance.hidden_units(zone, guid), unit.entity.guid)

  test "#1153: the Caretaker stands in the Elder Vault and gives Automated Repairs", %{id: id} do
    for done <- [6780, 5856, 5857, 5867, 5868, 6789, 5859], do: quest(id, done, 3, [])
    zone = zone(1387)
    at = {-2703.2, -1326.3, -5989.8}
    guid = join(zone, id, at, 6, @dominion, race: 1)
    assert [caretaker] = creatures_of(zone, 26_071, at, 15.0)

    # The call that offers the quest rings in Security Hub Sigma.
    Instance.zone_entered(zone, guid, 1310)
    collect_packets(500)
    Instance.communicator_action(zone, guid, 5860, true)
    Instance.zone_entered(zone, guid, 2599)
    _ = Instance.info(zone)

    assert shown?(zone, guid, caretaker)
    Instance.quest_accept(zone, guid, 5860)
    assert eventually(fn -> progress(id, 5860)[:state] == 1 end, 3_000)
  end

  test "#1176: the receiver of Station C-19 SOS is shown, idle and takes the hand-in", %{id: id} do
    for done <- [5977, 5978], do: quest(id, done, 3, [])
    quest(id, 6026, 2, [])
    zone = zone(22)
    at = {-1090.9, -900.3, -2033.2}
    guid = join(zone, id, at, 17, @dominion)
    assert [receiver] = creatures_of(zone, 26_724, at, 10.0)
    Process.sleep(10_000)
    assert shown?(zone, guid, receiver)
    assert [%{ai: %{state: :idle}}] = creatures_of(zone, 26_724, at, 10.0)
    Instance.quest_complete(zone, guid, 6026, 0, false)
    assert eventually(fn -> progress(id, 6026).state == 3 end, 3_000)
  end
end
