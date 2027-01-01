defmodule BezgelorWorld.Quest.PlantedUnitsTest do
  @moduledoc """
  What a quest has the player put down stands there afterwards (`BezgelorWorld.Quest.PlantedUnits`, GitHub #1305): the
  charges of "Miner Cutoff" (5357) on the drills, and the fires once a drill site has all four.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{MemoryStore, PlantedUnits, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, VisibilityGates}

  # World 51 loads thousands of spawns.
  @moduletag timeout: 300_000

  @quest 5357
  @marker 45_043
  @charge 45_091
  @fire 45_154
  # Drill Site "Alice" (WorldLocation2 16338).
  @alice {2306.5, -979.6, -643.4}

  # {world, marker, how many}
  @placed [
    {51, 17_576, 5},
    {51, 44_320, 3},
    {51, 45_043, 4},
    {51, 45_046, 4},
    {51, 45_047, 4},
    {51, 22_733, 8},
    {1061, 35_238, 17},
    {1061, 59_192, 17},
    {22, 39_082, 32},
    {1061, 42_552, 6}
  ]

  test "each marker has what takes its place on its spot, with its checklist index" do
    assert Enum.sort(for {_, marker, _} <- @placed, do: marker) ==
             Enum.sort(Map.keys(PlantedUnits.pairs()))

    for {world, placed} <- Enum.group_by(@placed, &elem(&1, 0)) do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(world)

      points = fn id ->
        Enum.sort(for %{creature_id: ^id} = d <- defs, do: {d.quest_checklist_idx, d.position})
      end

      for {_world, marker, count} <- placed do
        spots = points.(marker)
        assert length(spots) == count, "#{marker}"
        assert length(Enum.uniq_by(spots, &elem(&1, 0))) == count, "#{marker}"
        for unit <- PlantedUnits.on(marker), do: assert(points.(unit) == spots, "#{unit}")
      end
    end
  end

  # QuestChecklistBit (94) of a visibility gate: {comparison, quest, step}.
  defp bit(creature_id) do
    {:ok, %{prerequisiteIdVisibility: gate}} = Store.get_creature_full(creature_id)
    {:ok, row} = Store.get_prerequisite(gate)

    Enum.find_value(0..2, fn i ->
      if row[:"prerequisiteTypeId#{i}"] == 94,
        do: {row[:"prerequisiteComparisonId#{i}"], row[:"objectId#{i}"], row[:"value#{i}"]}
    end)
  end

  test "the client shows the one while the bit is clear, the other once it is set" do
    for {marker, units} <- PlantedUnits.pairs(), unit <- units, unit in PlantedUnits.by_bit() do
      {2, quest, step} = bit(marker)
      assert bit(unit) == {1, quest, step}, "#{unit} on #{marker}"
    end
  end

  # The indices of the units of `creature_id` a player with `quest` sees, of units 0 to 3.
  defp seen(creature_id, quest) do
    zone = %{
      creatures:
        for bit <- 0..3, into: %{} do
          {bit, %{entity: %{creature_id: creature_id}, spawn_def: %{quest_checklist_idx: bit}}}
        end
    }

    log = QuestLog.new(List.wrap(quest))

    hidden =
      MapSet.union(
        VisibilityGates.hidden(zone, VisibilityGates.index(zone), log),
        VisibilityGates.checklist_hidden(zone, VisibilityGates.checklist_index(zone), log)
      )

    Enum.reject(0..3, &(&1 in hidden))
  end

  defp quest(objectives, checklist),
    do: %{
      id: @quest,
      state: QuestLog.state(:accepted),
      flags: 0,
      objectives: objectives,
      checklist: checklist,
      reset: nil
    }

  test "a charge shows to who set it, and the site burns once it has all four" do
    for unit <- [@charge, @fire] do
      assert seen(unit, nil) == []
      assert seen(unit, quest([0, 0, 0], %{})) == []
    end

    two = quest([2, 0, 0], %{0 => 0b0101})
    assert seen(@charge, two) == [0, 2]
    assert seen(@fire, two) == []

    four = quest([4, 0, 0], %{0 => 0b1111})
    assert seen(@charge, four) == []
    assert seen(@fire, four) == [0, 1, 2, 3]
    # The other sites are still to do.
    assert seen(45_092, four) == []
    assert seen(45_158, four) == []
  end

  # The guids of the units the player's client was sent since the last look.
  defp created(zone, guid) do
    for {:server_entity_create, <<unit::little-32, _::binary>>} <- packets_so_far(zone, guid),
        do: unit
  end

  # What of `units` the player's client has still not been sent after 3 s.
  defp not_sent(zone, guid, units, tries \\ 30) do
    left = units -- created(zone, guid)

    if left == [] or tries == 0 do
      left
    else
      Process.sleep(100)
      not_sent(zone, guid, left, tries - 1)
    end
  end

  test "a player who sets the four charges of Alice sees each, then the fires" do
    zone =
      start_zone(
        world_id: 51,
        instance_id: 946_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    id = 53_570 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, quest([0, 0, 0], %{}))

    guid =
      enter(zone, connection(), id: id, position: @alice, character: [level: 25, faction_id: 166])

    units = fn creature_id ->
      for %{entity: e} = c <- creatures_of(zone, creature_id, @alice, 60.0),
          into: %{},
          do: {c.spawn_def.quest_checklist_idx, e}
    end

    {markers, charges, fires} = {units.(@marker), units.(@charge), units.(@fire)}
    assert map_size(markers) == 4
    at_first = created(zone, guid)
    for {_, unit} <- Enum.concat(charges, fires), do: refute(unit.guid in at_first)

    for {{bit, marker}, n} <- Enum.with_index(markers, 1) do
      {x, y, z} = marker.position
      Instance.player_moved(zone, guid, {x + 1.5, y, z}, nil)
      Instance.activate_unit(zone, guid, marker.guid)
      # A 2 s cast.
      assert eventually(
               fn -> hd(MemoryStore.dump(id).quests[@quest].objectives) == n end,
               8_000
             )

      expected = if n < 4, do: [charges[bit]], else: Map.values(fires)
      assert not_sent(zone, guid, for(unit <- expected, do: unit.guid)) == []
    end
  end
end
