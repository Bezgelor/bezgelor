defmodule BezgelorWorld.Zone.BreachingSecurityTest do
  @moduledoc """
  "Breaching Security" (4828, Exile, level 13) played in world 51 from its first step to its last: use the Avatar
  Control Panel (7778), eliminate the Purifiers (6883: Purifier Mark I 21009, then Mark II 21571), use the panel again
  (7779). Two players reported that the enemies do not appear in Annihilator Control Room 14A, or stand outside at
  Exo-Site 14 (reports 1701 and 2429): the units stood at the objectives' map marker, the surface end of the shaft.
  The panel brings them into the room now, one after the other (`Scripts.ExoLab14Purifiers`).

  Report 2824 (issue #2358): with the open-world event "Security Avatar Shutdown (Algoroc)" (245) running, the last
  step could not be done at all. The event spawned a unit of the same Avatar Control Panel on the room's own, where the
  quest's panel stands (0.05 m apart), and the client drew the two on top of each other.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorCore.Telegraph
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry

  @quest 4828
  # "Security Avatar Shutdown (Algoroc)": starts when a player on the quest uses the panel.
  @event 245
  @event_panel_objective 980
  @panel 22_115
  @mark_1 21_009
  @mark_2 21_571
  @purifiers [@mark_1, @mark_2]
  # The faction a Purifier takes when it turns hostile in the middle of the room.
  @hostile 763
  # Relentless Strikes (Spell4Base).
  @warrior_builder 18_309
  # Where report 1701 was filed, in the control room, and the room's panel (WorldLocation2 16147).
  @reported {4982.5, -1224.6, -4194.0}
  @at_panel {5038.0, -1229.1, -4218.7}
  # The surface end of the shaft (WorldLocation2 37190), where report 2429 saw the units.
  @shaft_top {4872.0, -1063.5, -4229.0}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)

    # The Purifiers' timeline (12 s and 18 s to their coming, then the walks) at a tenth of its length.
    Application.put_env(:bezgelor_world, :exo_lab_14_time_scale, 0.1)

    on_exit(fn ->
      MemoryStore.reset(id)
      Application.delete_env(:bezgelor_world, :exo_lab_14_time_scale)
    end)

    # The map scripts of world 51 as production binds them.
    scripts = for {module, args} <- Registry.lookup(:map, 51), do: {:map, :all, module, args}

    zone =
      start_zone(
        world_id: 51,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: scripts
      )

    {:ok, id: id, zone: zone}
  end

  defp accept(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        checklist: %{},
        reset: nil
      })

  defp quest(id), do: id |> MemoryStore.dump() |> get_in([:quests, @quest])

  defp purifiers(zone, at, range),
    do: Enum.flat_map(@purifiers, &creatures_of(zone, &1, at, range))

  defp join(zone, id, at),
    do:
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 15],
        health: 5_000_000,
        luck: false
      )

  defp use_panel(zone, guid) do
    Instance.player_moved(zone, guid, @at_panel, {0.0, 0.0, 0.0})
    [panel] = creatures_of(zone, @panel, @at_panel, 10.0)
    Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)
  end

  defp panels_at(zone), do: creatures_of(zone, @panel, @at_panel, 10.0)

  defp event(zone), do: public_events(zone)[@event]

  # The one Purifier `creature_id` in the room, once it has walked to the middle and turned hostile.
  defp hostile(zone, creature_id) do
    found = fn ->
      Enum.find(
        creatures_of(zone, creature_id, @reported, 120.0),
        &(&1.entity.faction == @hostile and &1.entity.health > 0)
      )
    end

    assert eventually(fn -> found.() != nil end, 30_000),
           "Purifier #{creature_id} did not come: #{inspect(event(zone))}"

    found.()
  end

  # From the first use of the panel to Purifier Mark I's death.
  defp to_mark_2(zone, id, guid) do
    use_panel(zone, guid)

    assert eventually(fn -> quest(id).objectives == [1, 0, 0] end, 6_000),
           "the panel did not count: #{inspect(quest(id))}"

    damage(zone, hostile(zone, @mark_1).entity.guid, guid, 10_000_000)
    hostile(zone, @mark_2)
  end

  # The Warrior's builder, Relentless Strikes, from beside the target, until one of its strikes hurts it. The target
  # walks after the player, so each try starts where it stands then.
  defp strike(zone, guid, target, tries \\ 8) do
    unit = Instance.get_creature(zone, target)
    {x, y, z} = unit.entity.position
    beside = {x + 3.0, y, z}
    Instance.player_moved(zone, guid, beside, {Telegraph.angle_to(beside, {x, y, z}), 0.0, 0.0})
    _ = Instance.info(zone)

    Instance.cast_spell(zone, guid, %{
      spell4_base_id: @warrior_builder,
      target_id: target,
      client_cast_id: tries
    })

    hurt? = fn ->
      %{entity: e} = Instance.get_creature(zone, target)
      e.health < e.max_health
    end

    cond do
      eventually(hurt?, 1_500) -> true
      tries > 1 -> strike(zone, guid, target, tries - 1)
      true -> false
    end
  end

  test "while the event runs, one panel stands in the room and its use counts for the quest too",
       %{id: id, zone: zone} do
    # 7779 is the step the report could not finish: the player has used the panel once and killed the Purifiers.
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)
    second = to_mark_2(zone, id, guid)
    assert %{status: :active} = event(zone)
    damage(zone, second.entity.guid, guid, 10_000_000)

    assert eventually(fn -> quest(id).objectives == [1, 1, 0] end, 4_000),
           "the last Purifier did not count: #{inspect(quest(id))}"

    assert eventually(fn -> event(zone).objectives[@event_panel_objective] == 0 end, 4_000),
           "the event's panel step did not open: #{inspect(event(zone))}"

    # A panel of the event's own would stand 0.05 m from the quest's: the room has the one panel, which is both the
    # quest's panel and the event's objective 980 unit, so one use of it counts for both.
    assert [panel] = panels_at(zone)
    assert panel.entity.creature_id == @panel

    Instance.player_moved(zone, guid, @at_panel, {0.0, 0.0, 0.0})
    Instance.activate_unit(zone, guid, panel.entity.guid, :cast, 1)

    assert eventually(fn -> quest(id).objectives == [1, 1, 1] end, 8_000),
           "the panel did not count for the quest: #{inspect(quest(id))}"

    assert eventually(fn -> event(zone).objectives[@event_panel_objective] == 1 end, 4_000),
           "the panel did not count for the event: #{inspect(event(zone))}"
  end

  test "a player whose Purifier step is done and who comes back later ends the quest at the panel",
       %{id: id, zone: zone} do
    accept(id, [1, 1, 0])
    guid = join(zone, id, @at_panel)
    use_panel(zone, guid)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end, 8_000),
           "the panel did not count for the quest: #{inspect(quest(id))}"

    assert purifiers(zone, @reported, 120.0) == []
  end

  test "the Purifiers come into the control room the player is sent to, none at the top of the shaft",
       %{id: id, zone: zone} do
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)
    assert purifiers(zone, @shaft_top, 60.0) == []

    assert %{entity: %{creature_id: @mark_2}} = to_mark_2(zone, id, guid)
    assert purifiers(zone, @shaft_top, 60.0) == []
  end

  test "coming up to a Purifier does not eliminate it, nor does Mark I's death end the step",
       %{id: id, zone: zone} do
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)
    second = to_mark_2(zone, id, guid)

    {x, y, z} = second.entity.position
    Instance.player_moved(zone, guid, {x - 2.0, y, z}, {0.0, 0.0, 0.0})
    _ = Instance.info(zone)

    refute eventually(fn -> quest(id).objectives != [1, 0, 0] end, 1_000)
  end

  test "panel, fight, panel: the player's own ability hurts a Purifier, it fights back, its death counts",
       %{id: id, zone: zone} do
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)
    target = to_mark_2(zone, id, guid).entity.guid

    assert strike(zone, guid, target), "the player's ability did not hurt the Purifier"

    assert eventually(
             fn -> Instance.get_creature(zone, target).ai.target_guid == guid end,
             4_000
           ),
           "the Purifier does not fight back"

    damage(zone, target, guid, 10_000_000)

    assert eventually(fn -> quest(id).objectives == [1, 1, 0] end, 4_000),
           "the kill did not count: #{inspect(quest(id))}"

    use_panel(zone, guid)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end, 8_000),
           "the second use of the panel did not count: #{inspect(quest(id))}"
  end

  test "a second player who uses the panel after Mark II's death gets a run of their own, and both can finish",
       %{id: id, zone: zone} do
    accept(id, [0, 0, 0])
    guid = join(zone, id, @at_panel)
    damage(zone, to_mark_2(zone, id, guid).entity.guid, guid, 10_000_000)
    assert eventually(fn -> quest(id).objectives == [1, 1, 0] end, 4_000), inspect(quest(id))
    # Security Avatar Shutdown is at its last step, the panel.
    assert eventually(fn -> open_steps(zone) == [@event_panel_objective] end, 4_000),
           inspect(event(zone))

    other = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    accept(other, [0, 0, 0])
    newcomer = join(zone, other, @at_panel)

    # One use of the panel does both: it ends the running event (980), then the script starts the event anew for the
    # newcomer. The other way round the start would have found the event running and the new run had none.
    use_panel(zone, newcomer)

    assert eventually(fn -> quest(other).objectives == [1, 0, 0] end, 8_000),
           inspect(quest(other))

    assert eventually(
             fn -> match?(%{status: :active}, event(zone)) and open_steps(zone) == [4681] end,
             2_000
           ),
           "the newcomer's run has no event: #{inspect(event(zone))}"

    # The first player's last step is the panel still, whoever's run it is.
    use_panel(zone, guid)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(id)) end, 8_000),
           "the first player could not finish: #{inspect(quest(id))}"

    damage(zone, hostile(zone, @mark_1).entity.guid, newcomer, 10_000_000)
    damage(zone, hostile(zone, @mark_2).entity.guid, newcomer, 10_000_000)

    assert eventually(fn -> quest(other).objectives == [1, 1, 0] end, 4_000),
           inspect(quest(other))

    use_panel(zone, newcomer)

    assert eventually(fn -> match?(%{state: 2, objectives: [1, 1, 1]}, quest(other)) end, 8_000),
           "the newcomer could not finish: #{inspect(quest(other))}"
  end

  # The event's objectives that are open now.
  defp open_steps(zone),
    do:
      for(
        %{id: step, status: :active} <- Map.get(event(zone) || %{}, :objective_states, []),
        do: step
      )
end
