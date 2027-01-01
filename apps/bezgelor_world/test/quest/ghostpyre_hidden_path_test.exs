defmodule BezgelorWorld.Quest.GhostpyreHiddenPathTest do
  @moduledoc """
  "OPERATIONS: Maintaining Communications" (7104, 7105), Northern Wastes: the Central Signal Flare (34166) stands on a cliff
  that only the Hidden Path of Ghostpyre Plains leads up, and its switch (12982) did nothing
  (`BezgelorWorld.Scripts.GhostpyreHiddenPath`, #4062, #4064).
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.GhostpyreHiddenPath

  @world 1658
  @switch 12_982
  @slab 34_309
  @flare 34_166
  # The ledge, and the flare on the cliff over it.
  @ledge {-28_316.0, -727.5, -29_076.0}
  @top {-28_297.0, -701.5, -29_068.0}
  @explorer 3
  @soldier 0

  setup do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 840_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, GhostpyreHiddenPath, nil}],
        load_timeout: 240_000
      )

    {:ok, zone: zone}
  end

  defp visit(zone, path) do
    id = 84_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: 7104, state: 1, flags: 0, objectives: [1, 0, 0, 0], reset: nil})

    guid =
      enter(zone, connection(),
        id: id,
        position: @ledge,
        health: 1_000_000,
        character: [level: 50, faction_id: 167, active_path: path]
      )

    collect_packets(200)
    {id, guid}
  end

  defp unit(zone, creature, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature, at, 2.0)
    guid
  end

  defp slabs(zone), do: creatures_of(zone, @slab, @ledge, 80.0)

  defp flares(id), do: MemoryStore.dump(id).quests[7104].objectives |> Enum.at(1)

  defp across({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "an Explorer who uses the switch gets the way up to the flare, for themselves alone", %{zone: zone} do
    {id, guid} = visit(zone, @explorer)
    {_, other} = visit(zone, @explorer)
    hold_timers(zone, script(zone, "GhostpyreHiddenPath").id)
    switch = unit(zone, @switch, @ledge)
    assert slabs(zone) == []

    Instance.activate_unit(zone, guid, switch)
    steps = GhostpyreHiddenPath.steps()
    assert eventually(fn -> length(slabs(zone)) == length(steps) end, 8_000), inspect(script_errors(zone))

    for {x, y, z} <- steps do
      origin = y - GhostpyreHiddenPath.surface()
      assert [%{entity: slab, spawn_def: spawn_def}] = creatures_of(zone, @slab, {x, origin, z}, 0.1)
      # Without it the client sets the slab down at the foot of the cliff.
      assert spawn_def.keep_height
      assert spawn_def.only_for == guid
      # Only a Platform carries a player, who then sends positions relative to it.
      assert {:ok, {_, ^origin, _}} = Instance.platform_to_world(zone, slab.guid, {0.0, 0.0, 0.0})
    end

    # Used again while they stand: no second set. The other Explorer's use brings their own.
    Instance.activate_unit(zone, guid, switch)
    Process.sleep(1_000)
    assert length(slabs(zone)) == length(steps)
    Instance.activate_unit(zone, other, switch)
    assert eventually(fn -> length(slabs(zone)) == 2 * length(steps) end, 8_000)

    # Up there, the flare counts.
    Instance.player_moved(zone, guid, @top, nil)
    Instance.activate_unit(zone, guid, unit(zone, @flare, @top))
    assert eventually(fn -> flares(id) == 1 end, 8_000)

    trigger(zone, "GhostpyreHiddenPath", :on_timer, [{:crumble, guid}, nil])
    assert eventually(fn -> length(slabs(zone)) == length(steps) end, 3_000)
    assert Enum.all?(slabs(zone), &(&1.spawn_def.only_for == other))
    assert script_errors(zone) == []
  end

  test "a player of another path gets nothing", %{zone: zone} do
    {_, guid} = visit(zone, @soldier)
    Instance.activate_unit(zone, guid, unit(zone, @switch, @ledge))
    Process.sleep(1_500)
    assert slabs(zone) == []
  end

  test "each step is one a jump covers, from the ledge to the flare", %{zone: _zone} do
    steps = [{-28_314.0, -727.9, -29_076.0} | GhostpyreHiddenPath.steps()]

    for [{_, ay, _} = a, {_, by, _} = b] <- Enum.chunk_every(steps, 2, 1, :discard) do
      assert_in_delta by - ay, 2.2, 0.01
      # A slab is 17 m long and 10 m wide.
      assert across(a, b) <= 9.0
    end

    # The last one reaches into the top of the cliff.
    {_, y, _} = last = List.last(steps)
    assert_in_delta y, elem(@top, 1), 0.5
    assert across(last, @top) < 15.0
  end
end
