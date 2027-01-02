defmodule BezgelorWorld.Tutorial.NpeCircuitSwitchTest do
  @moduledoc """
  The Circuit Switches of Servicing Circuitry (10522, Dominion; 10519, Exile) in the Solitude of
  Secrets stay in view once activated (#1861, report 2456: after the first circuit is activated its
  crackling sound starts again).

  Each switch (Creature2 73498, 74745, 74746) is drawn with the circuit cap model and bound to the
  map's PRP_Floor_Circuit_Cap_001 prop. The client gives it a look for done of its own: its
  animation priority 00 is AP_State0_Idle (ModelSequence 1118) under a QuestObjective condition
  (prerequisite type 68: 41951, 42958, 42959, its objective of 10519 or 10522 done), in place of
  AP_State3_Idle (6670). It has no visibility prerequisite, and its activation gate
  (`prerequisiteIdAnimState` 43109 to 43111, IsObjectiveActive) stops the client offering it once
  that objective is done. The spent-unit rule (`Zone.Instance.hide_spent_unit/4`) destroyed it for
  the player instead, which takes the unit off its prop and its done look with it.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.TutorialMap

  @switch 73_498
  @switch_at {577.75, -425.95, 233.97}
  @quest 10_522
  @spot {576.0, -425.95, 234.0}

  setup do
    id = 64_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 3460,
        instance_id: 741_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, TutorialMap, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp quest_record(zone, guid, quest_id) do
    {w, i} = zone
    info = :sys.get_state(Instance.via_tuple(w, i)).player_info[guid]
    get_in(info, [:quests, Access.key(:quests), quest_id])
  end

  test "an activated Circuit Switch stays in view with its done look", %{id: id, zone: zone} do
    conn = connection()

    guid =
      enter(zone, conn, id: id, position: @spot, character: [level: 2, faction_id: 166])

    assert [%{entity: %{guid: unit}}] = creatures_of(zone, @switch, @switch_at, 0.5)

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    :ok = Instance.activate_unit(zone, guid, unit)

    # The activation (spell 1817, a 2 s cast) counts for the first objective.
    assert eventually(
             fn -> match?([1 | _], quest_record(zone, guid, @quest).objectives) end,
             6_000
           ),
           "the switch's activation did not count"

    refute_receive {:connection_message, {:hide_creature, ^unit}}, 3_000

    refute MapSet.member?(Instance.hidden_units(zone, guid), unit),
           "the activated switch is hidden"
  end
end
