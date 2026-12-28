defmodule BezgelorWorld.Quest.AnomalyChaseExileTest do
  @moduledoc """
  "Spatial Anomaly" (4526, Northern Wilds, GitHub #1316; player reports 1192, 1208): "Follow the Spatial Anomaly"
  (QuestObjective 6165) leads up two rises no normal jump climbs. The anomaly flies Spline2 3377 at 9 m/s, leaves a
  residue at the foot of each rise and does the step once it has got to the top (`BezgelorWorld.Scripts.AnomalyChases`).
  Until then it walked at 3 m/s and the escort script gave another jump spell.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{AnomalyChases, Escorts}
  alias BezgelorWorld.Quest.MemoryStore

  @quest 4526
  @objective 6165
  @world 426
  @anomaly 12_535
  @jump 25_466
  @slow_fall 79_423
  @done 152_148
  # UnitProperty2 JumpHeight.
  @jump_height 129

  setup do
    id = 73_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    {:ok, chase} = AnomalyChases.chase(@objective)

    zone =
      start_zone(
        world_id: @world,
        instance_id: 830_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, [@world], BezgelorWorld.Scripts.AnomalyChases,
           %{world_id: @world, slug: {:anomaly_chases, @world}}}
        ]
      )

    # Timers of over a second are fired by hand; the anomaly sets off at once (0 ms) and really flies.
    hold_timers(zone, script(zone, "AnomalyChases").id, 1_001)
    {:ok, id: id, zone: zone, chase: chase, start: hd(chase.points)}
  end

  test "the data: a residue at the foot of each rise of Spline2 3377, the step done at the top",
       %{chase: chase} do
    assert [%{node: 10, silent?: false}, %{node: 16, silent?: true}] =
             Enum.sort_by(chase.residues, & &1.node)

    # 42.3 m, 77.9 m and 114.9 m from the start, at 9 m/s.
    ms = Map.new(chase.residues, &{&1.node, &1.ms})
    assert_in_delta ms[10], 4_700, 50
    assert_in_delta ms[16], 8_650, 100
    assert_in_delta chase.done_ms, 12_770, 50
    assert_in_delta chase.fly_ms, 24_700, 150

    # Still an escort of the route table (done on arrival alone, its unit not to be hurt), which no escort walks.
    assert Escorts.on_arrival?(@objective)
    refute Enum.any?(Escorts.for_world(@world), &(&1.objective_id == @objective))
    refute @world in Escorts.worlds()
  end

  test "one anomaly, off at once, its residue gives the jump of 16 s", %{
    id: id,
    zone: zone,
    start: start,
    chase: chase
  } do
    guid = follow(zone, id, start)
    assert eventually(fn -> distance(anomaly_at(zone), start) > 6.0 end, 4_000)

    timer(zone, {:residue, {guid, @objective}, 1, 10})
    collect_packets_for(100)
    Instance.player_moved(zone, guid, node(chase, 10), nil)
    assert eventually(fn -> has?(zone, guid, @jump) end, 1_500)
    # JumpHeight 2.5 x 10.
    assert_in_delta property_values(collect_packets_for(500))[@jump_height], 25.0, 0.1
  end

  test "at the top the step is done for a player who is up there too, or comes while it circles",
       %{id: id, zone: zone, start: start, chase: chase} do
    guid = follow(zone, id, start)
    {_, y, _} = done_at()
    # (up there it stays up there: a late look finds it too)
    assert eventually(fn -> elem(anomaly_at(zone), 1) >= y - 4.0 end, 20_000)

    timer(zone, {:done, {guid, @objective}, 1})
    Process.sleep(1_200)
    assert objectives(id) == [1, 0], "still at the start"

    Instance.player_moved(zone, guid, {4573.5, y - 30.0, -5782.0}, nil)
    Process.sleep(1_200)
    assert objectives(id) == [1, 0], "under it, at the foot of the statue"

    Instance.player_moved(zone, guid, {4573.5 + 75.0, y, -5782.0}, nil)
    Process.sleep(1_200)
    assert objectives(id) == [1, 0], "as high, but far from it"
    collect_packets_for(100)

    Instance.player_moved(zone, guid, node(chase, 16), nil)
    assert eventually(fn -> objectives(id) == [1, 1] end, 8_000), "at the second residue"
    assert @done in panels(packets_with(&panel?/1))
    assert length(units(zone, @anomaly)) == 1
  end

  test "one who was not there can try again, from the start or from the end of the way",
       %{id: id, zone: zone, start: start, chase: chase} do
    guid = follow(zone, id, start)
    {x, y, z} = start
    Instance.player_moved(zone, guid, {x - 130.0, y, z}, nil)
    timer(zone, {:gone, {guid, @objective}, 1})
    Process.sleep(1_200)
    assert objectives(id) == [1, 0]
    assert units(zone, @anomaly) == []

    Instance.player_moved(zone, guid, start, nil)
    assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_500)

    Instance.player_moved(zone, guid, {x - 130.0, y, z}, nil)
    timer(zone, {:gone, {guid, @objective}, 2})
    assert units(zone, @anomaly) == []
    Instance.player_moved(zone, guid, List.last(chase.points), nil)
    assert eventually(fn -> length(units(zone, @anomaly)) == 1 end, 2_500)
  end

  test "none before the wreckage is found, and none once the step is done", %{
    id: id,
    zone: zone,
    start: start
  } do
    for {state, objectives} <- [{1, [0, 0]}, {2, [1, 1]}] do
      save(id, state, objectives)
      guid = enter_at(zone, id, start)
      Process.sleep(1_500)
      assert units(zone, @anomaly) == [], inspect(objectives)
      Instance.leave(zone, guid)
    end
  end

  test "dropping the quest ends the chase", %{id: id, zone: zone, start: start} do
    guid = follow(zone, id, start)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> units(zone, @anomaly) == [] end, 2_000)
    Process.sleep(1_200)
    assert units(zone, @anomaly) == []
  end

  test "jumping off the top falls slowly, getting up there does not", %{id: id, zone: zone} do
    guid = enter_at(zone, id, {4573.5, -668.0, -5762.0})
    seen(zone, guid, false)
    Instance.player_moved(zone, guid, {4573.5, -670.0, -5776.0}, nil)
    seen(zone, guid, true)
    Process.sleep(800)
    refute has?(zone, guid, @slow_fall), "in"

    Instance.player_moved(zone, guid, {4573.5, -672.0, -5765.0}, nil)
    assert eventually(fn -> has?(zone, guid, @slow_fall) end, 1_500), "out"
  end

  test "nor does a jump that comes down beside the top; a drop off it inside the circle does",
       %{id: id, zone: zone} do
    guid = enter_at(zone, id, {4573.5, -668.0, -5762.0})
    seen(zone, guid, false)
    Instance.player_moved(zone, guid, {4573.5, -682.0, -5762.0}, nil)
    Process.sleep(1_000)
    refute has?(zone, guid, @slow_fall)

    Instance.player_moved(zone, guid, {4573.5, -671.0, -5771.0}, nil)
    seen(zone, guid, true)
    Instance.player_moved(zone, guid, {4573.5, -682.0, -5770.0}, nil)
    assert eventually(fn -> has?(zone, guid, @slow_fall) end, 1_500)
  end

  # -- helpers ------------------------------------------------------------------------------------

  # The wreckage found, at the anomaly's start.
  defp follow(zone, id, start) do
    save(id, 1, [1, 0])
    guid = enter_at(zone, id, start)
    assert eventually(fn -> units(zone, @anomaly) != [] end, 2_000)
    guid
  end

  defp save(id, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  # The script has seen the player at the top's height, over its circle or not.
  defp seen(zone, guid, on?) do
    ledge = fn -> script_state(zone, "AnomalyChases").ledges[{guid, @objective}] end
    assert eventually(fn -> match?(%{on?: ^on?}, ledge.()) end, 2_000)
  end

  defp anomaly_at(zone), do: hd(units(zone, @anomaly)).entity.position

  # The first node with event 4.
  defp done_at do
    {:ok, %{nodes: nodes}} = BezgelorData.Store.get_spline(3377)
    node = Enum.find(nodes, &(&1.event_id == 4))
    {node.position0, node.position1, node.position2}
  end

  defp enter_at(zone, id, position),
    do:
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 4, faction_id: 167, race: 1],
        health: 1_000
      )

  defp timer(zone, name), do: trigger(zone, "AnomalyChases", :on_timer, [name, nil])

  defp units(zone, creature_id),
    do: creatures_of(zone, creature_id, {4560.0, -700.0, -5800.0}, 200.0)

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []
  defp has?(zone, guid, spell), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == spell))

  # The packets up to the first for which `found?` holds, and those of a moment after it.
  defp packets_with(found?, tries \\ 20) do
    packets = collect_packets_for(200)

    if tries == 0 or Enum.any?(packets, found?),
      do: packets ++ collect_packets_for(300),
      else: packets ++ packets_with(found?, tries - 1)
  end

  defp panel?({opcode, _payload}), do: opcode == :server_story_panel_custom_show

  defp panels(packets),
    do:
      for({:server_story_panel_custom_show, <<text::little-32, _::binary>>} <- packets, do: text)

  defp node(chase, node), do: Enum.find(chase.residues, &(&1.node == node)).at
  defp distance(a, b), do: BezgelorWorld.Script.Context.distance(a, b)

  # The last value sent for each property: unit uint32, count 8 bits, then property 8 bits, base float32, value float32.
  defp property_values(packets) do
    for {:server_entity_properties_update,
         <<_unit::little-32, 1, property, _base::little-float-32, value::little-float-32,
           _::binary>>} <- packets,
        into: %{},
        do: {property, value}
  end
end
