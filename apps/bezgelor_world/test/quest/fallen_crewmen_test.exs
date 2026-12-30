defmodule BezgelorWorld.Quest.FallenCrewmenTest do
  @moduledoc """
  "Nobody Left Behind" (Quest2 5254; GitHub #2183): the Fallen Crewmen lie on the ground, and one who is revived stands up
  before he goes.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.FallenCrewmen

  @quest 5254
  @crewman 21_511
  @beside {6143.9, -933.1, -485.5}
  @middle {6100.0, -915.0, -490.0}
  @lies {7, 46}
  @stands {0, 0}

  setup do
    id = 77_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0], reset: nil})

    zone =
      start_zone(
        world_id: 51,
        instance_id: 871_000 + System.unique_integer([:positive]),
        scripts: [{:creature, [@crewman], FallenCrewmen, nil}],
        load_timeout: 60_000
      )

    %{zone: zone, id: id}
  end

  defp pose(zone, crewman), do: Map.get(Instance.get_creature(zone, crewman), :held_stand)
  defp revived(id), do: get_in(MemoryStore.dump(id), [:quests, @quest, :objectives])

  test "the eight lie; a revived one stands up, goes from his helper's view, and lies again", %{
    zone: zone,
    id: id
  } do
    crewmen = creatures_of(zone, @crewman, @middle)
    assert length(crewmen) == 8
    assert Enum.all?(crewmen, &(&1.held_stand == @lies))

    [%{entity: %{guid: crewman}}] = creatures_of(zone, @crewman, @beside, 5.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: @beside,
        character: [level: 25, faction_id: 167, race: 1]
      )

    collect_packets(200)
    Instance.activate_unit(zone, guid, crewman)
    assert eventually(fn -> pose(zone, crewman) == @stands end, 6_000)
    assert revived(id) == [1]

    # He is seen to stand before he goes, and only his helper loses him.
    refute MapSet.member?(Instance.hidden_units(zone, guid), crewman)
    assert_receive {:connection_message, {:hide_creature, ^crewman}}, 4_000
    assert pose(zone, crewman) == @stands

    assert eventually(
             fn -> pose(zone, crewman) == @lies end,
             FallenCrewmen.lies_again_ms() + 2_000
           )

    others = Enum.map(crewmen, & &1.entity.guid) -- [crewman]
    assert Enum.all?(others, &(pose(zone, &1) == @lies))
  end

  test "the time of an earlier use does not lay him down", %{zone: zone} do
    [%{entity: %{guid: crewman}}] = creatures_of(zone, @crewman, @beside, 5.0)
    script = Enum.find(script_list(zone), &(&1.owner == crewman))

    # (its timers by hand)
    hold_timers(zone, script.id)
    call = &Instance.scripts(zone, {:trigger, script.id, &1, &2})
    call.(:on_activate, [%{guid: 1}, %{guid: crewman}, :activate])
    call.(:on_activate, [%{guid: 2}, %{guid: crewman}, :activate])
    call.(:on_timer, [:lies_again, 1])
    assert pose(zone, crewman) == @stands
    call.(:on_timer, [:lies_again, 2])
    assert pose(zone, crewman) == @lies
  end

  test "the script is bound to the crewmen" do
    assert {FallenCrewmen, nil} in BezgelorWorld.Script.Registry.lookup(:creature, @crewman)
  end
end
