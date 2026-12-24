defmodule BezgelorWorld.Quest.ThreatDailiesZoneTest do
  @moduledoc """
  "[DAILY] If It's Not One Threat, It's Another [GROUP 2+]" (10057 Exile, 10058 Dominion) in the world it names:
  Arcterra places one Rimetusk (70455), step 19159/19160 a KillTargetGroups of group 13026 that counts three,
  and both quests are handed in by communicator. The step is done by killing that one unit through two respawns,
  then the hand-in is the communicator's (`Zone.Instance.quest_complete/5` with its communicator bit).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.{DesignedSpawns, Faction}
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}

  @moduletag timeout: 180_000

  @arcterra 3335
  # WorldZone "Arcterra", the area the unit stands in.
  @area 4763
  @rimetusk 70_455

  # {Exile quest, Dominion quest, race, faction}
  @threats [{10_057, 1, 167}, {10_058, 5, 166}]

  setup do
    id = 87_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "the one Rimetusk stands in Arcterra, level 50, hostile to both sides" do
    [spawn] = Enum.filter(DesignedSpawns.for_world(@arcterra), &(&1.creature_id == @rimetusk))
    assert spawn.respawn_time_ms == 50_000
    refute spawn.stand_in
    assert %{value: 50.0} = Enum.find(spawn.stat_overrides, &(&1.stat_id == 10))

    for player <- [167, 166],
        do: assert(Faction.disposition(spawn.faction1, player) == :hostile)
  end

  # Two respawns of the one unit, both quests at once in one log: the kills count one unit at a time, and the
  # third achieves both. Only the respawn delay is scaled (`BezgelorCore.TimeScale`, as the Dead Snow test).
  test "two respawns of it finish both quests, and the communicator hands them in", %{id: id} do
    BezgelorCore.TimeScale.put_factor!(30)
    on_exit(fn -> BezgelorCore.TimeScale.put_factor!(1) end)

    # Taken the way a player takes them: the log an accepted quest leaves, saved before the player enters.
    ctx = %{
      visible_creatures: MapSet.new(),
      level: 50,
      race: 1,
      class: 1,
      faction: 167,
      meets_prerequisite: fn _ -> true end,
      item: nil,
      now: ~U[2026-12-23 12:00:00Z]
    }

    for {quest, race, faction} <- @threats do
      {:ok, log, _} =
        QuestLog.accept(QuestLog.new(), quest, %{ctx | race: race, faction: faction})

      for held <- QuestLog.active(log),
          do: MemoryStore.save_quest(id, %{held | state: 1, objectives: [0]})
    end

    assert map_size(stored_quests(id)) == 2, inspect(stored(id))

    zone =
      start_zone(world_id: @arcterra, instance_id: 940_000 + System.unique_integer([:positive]))

    [spawn] = Enum.filter(DesignedSpawns.for_world(@arcterra), &(&1.creature_id == @rimetusk))
    [x, y, z] = spawn.position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 50, faction_id: 167],
        health: 100_000_000
      )

    Instance.zone_entered(zone, guid, @area)

    unit = hd(creatures_of(zone, @rimetusk, {x, y, z}, 1_000.0))
    assert unit.entity.creature_id == @rimetusk

    # Two lives of the one unit: five kills, counted three times.
    kills = for n <- 1..5, do: {n, kill(zone, unit, guid)}
    assert Enum.map(kills, &elem(&1, 1)), inspect(kills)

    assert eventually(
             fn ->
               Enum.sort(for {q, %{state: s}} <- stored_quests(id), do: {q, s}) ==
                 [{10_057, 2}, {10_058, 2}]
             end,
             5_000
           ),
           inspect(stored(id))

    # Handed in from the communicator call, with nobody in view.
    for {quest, _race, _faction} <- @threats,
        do: Instance.quest_complete(zone, guid, quest, 0, true)

    assert eventually(
             fn ->
               Enum.sort(
                 for {q, %{state: s, reset: r}} <- stored_quests(id), do: {q, s, r != nil}
               ) ==
                 [{10_057, 3, true}, {10_058, 3, true}]
             end,
             5_000
           ),
           inspect(stored(id))

    assert script_errors(zone) == []
  end

  # A kill of the unit, once it stands (again).
  defp kill(zone, unit, guid) do
    eventually(
      fn -> match?({:ok, :killed, _}, damage(zone, unit.entity.guid, guid, 10_000_000)) end,
      10_000
    )
  end

  defp stored(id), do: MemoryStore.dump(id)
  defp stored_quests(id), do: Map.get(stored(id), :quests, %{})
end
