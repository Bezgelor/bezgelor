defmodule BezgelorWorld.Scripts.ExplorerHiddenPathsTest do
  @moduledoc """
  The Hidden Paths of the Northern Wilds: the Explorer vistas of "Direct Survivors to Camp" (35)
  and "Sniper Support" (36) stand on top of a pillar and a cliff that only the slabs an Explorer
  object reveals lead to (`BezgelorWorld.Scripts.ExplorerHiddenPaths`). The slabs carry a player (#3384).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.ExplorerHiddenPaths
  alias BezgelorWorld.Zone.Instance

  @rock {4450.8, -728.1, -5524.5}
  @vista {4469.87, -701.59, -5516.24}
  @switch 12_982
  @first_switch {4590.9, -713.2, -5288.6}
  @second_switch {4643.4, -683.7, -5299.5}
  # The ground over the second switch, from where it is a walk to the vista.
  @upper_ground {4642.0, -675.9, -5290.0}
  @slab 12_973
  @explorer 3
  @soldier 0

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 426,
        instance_id: 800_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, ExplorerHiddenPaths, nil}]
      )

    {:ok, id: id, zone: zone}
  end

  defp rock(zone), do: creatures_of(zone, 12_946, @rock, 3.0)
  defp slabs(zone), do: creatures_of(zone, @slab, @rock, 60.0)

  defp across({ax, _, az}, {bx, _, bz}), do: :math.sqrt((ax - bx) ** 2 + (az - bz) ** 2)

  test "each way climbs from its object to its end in steps a jump covers" do
    for {way, {_, foot, _} = from, {_, top, _} = to} <- [
          {:rock, @rock, @vista},
          {:first_switch, @first_switch, @second_switch},
          {:second_switch, @second_switch, @upper_ground}
        ] do
      steps = ExplorerHiddenPaths.steps(way)
      {_, first, _} = hd(steps)
      {_, last, _} = List.last(steps)

      # The first one is stepped on from the ground at the object, and is not where its user stands.
      assert first - foot <= 2.5, "#{way}"
      assert across(hd(steps), from) > 8.0, "#{way}"
      # The last one is a step from the end, or over it. A slab is 17 units long and 10 wide.
      assert top - last <= 2.3, "#{way}"
      assert across(List.last(steps), to) < 15.0, "#{way}"

      for [{_, ay, _} = a, {_, by, _} = b] <- Enum.chunk_every(steps, 2, 1, :discard) do
        assert_in_delta by - ay, 2.2, 0.01, "#{way}"
        assert across(a, b) <= 9.0, "#{way}"
      end
    end
  end

  @tag skip: @needs_client_data
  test "the slabs of every way carry the player who opened it", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @rock,
        character: [active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)
    hold_timers(zone, script(zone, "ExplorerHiddenPaths").id)

    for {way, creature, at} <- [
          {:rock, 12_946, @rock},
          {:first_switch, @switch, @first_switch},
          {:second_switch, @switch, @second_switch}
        ] do
      Instance.player_moved(zone, guid, at, nil)
      assert [%{entity: %{guid: unit}}] = creatures_of(zone, creature, at, 3.0)
      Instance.activate_unit(zone, guid, unit)

      for {x, y, z} <- ExplorerHiddenPaths.steps(way) do
        origin = y - ExplorerHiddenPaths.surface()

        assert eventually(fn -> creatures_of(zone, @slab, {x, origin, z}, 0.1) != [] end, 3_000),
               "#{way}"

        [%{entity: slab, spawn_def: spawn_def}] = creatures_of(zone, @slab, {x, origin, z}, 0.1)
        # Without it the client sets the slab down on the ground.
        assert spawn_def.keep_height
        # Only a Platform carries a player, who then sends positions relative to it.
        assert {:ok, {_, ^origin, _}} =
                 Instance.platform_to_world(zone, slab.guid, {0.0, 0.0, 0.0})
      end
    end

    assert script_errors(zone) == []
  end

  @tag skip: @needs_client_data
  test "an Explorer who uses the Unusual Rock gets the way, which crumbles", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @rock,
        character: [active_path: @explorer],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = rock(zone)
    assert slabs(zone) == []

    Instance.activate_unit(zone, guid, unit)
    count = length(ExplorerHiddenPaths.steps(:rock))
    assert eventually(fn -> length(slabs(zone)) == count end, 3_000)

    trigger(zone, "ExplorerHiddenPaths", :on_timer, [{:crumble, {guid, unit}}, 1])
    assert eventually(fn -> slabs(zone) == [] end, 3_000)
  end

  @tag skip: @needs_client_data
  test "a player of another path gets nothing", %{id: id, zone: zone} do
    guid =
      enter(zone, connection(),
        id: id,
        position: @rock,
        character: [active_path: @soldier],
        health: 10_000
      )

    collect_packets(200)
    assert [%{entity: %{guid: unit}}] = rock(zone)

    Instance.activate_unit(zone, guid, unit)
    Process.sleep(500)
    assert slabs(zone) == []
  end
end
