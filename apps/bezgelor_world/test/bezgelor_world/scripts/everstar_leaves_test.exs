defmodule BezgelorWorld.Scripts.EverstarLeavesTest do
  @moduledoc """
  Growth Energy (48741) in Elderoot Refuge played "Revealing Path" and revealed nothing (reports 103,
  120). An Explorer who uses it gets thirteen leaves up to the lookout of "SURVEILLANCE: Barkblight
  Nests" (1528); the mission completes at the switch without them
  (`BezgelorWorld.Scripts.ExplorerHiddenPaths`).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data
  @needs_client_data not BezgelorData.DataDir.available?() && "needs the extracted client data"

  alias BezgelorWorld.Path.MemoryStore
  alias BezgelorWorld.Scripts.ExplorerHiddenPaths

  @switch {-394.2483, -903.0275, -3658.156}
  # The floor at the switch and the lookout's, from the client's props; the nearest point of the latter.
  @floor -903.5
  @lookout {-391.95, -875.75, -3657.06}
  @leaf 48_731
  @mission 1528
  @explorer 3
  @soldier 0

  test "each leaf is a jump from the one before, the first from the floor and the last to the lookout" do
    # Where a leaf is walked on, half a metre over its origin.
    tops = for {x, y, z} <- ExplorerHiddenPaths.leaves(), do: {x, y + 0.5, z}
    assert length(tops) == 13

    for {{ax, ay, az}, {bx, by, bz}} <- Enum.zip(tops, tl(tops)) do
      assert by > ay and by - ay <= ExplorerHiddenPaths.max_rise()
      assert run({ax, ay, az}, {bx, by, bz}) <= ExplorerHiddenPaths.max_run() + 0.01
    end

    {_, first, _} = hd(tops)
    assert first - @floor <= ExplorerHiddenPaths.max_rise()
    assert run(hd(tops), @switch) <= ExplorerHiddenPaths.max_run()

    {_, last, _} = List.last(tops)
    assert_in_delta last, elem(@lookout, 1), 0.5
    assert run(List.last(tops), @lookout) <= ExplorerHiddenPaths.max_run()
  end

  test "the script runs in the Everstar Grove" do
    assert {ExplorerHiddenPaths, nil} in BezgelorWorld.Script.Registry.lookup(:map, 990)
  end

  describe "in the Everstar Grove" do
    @describetag skip: @needs_client_data

    setup do
      zone =
        start_zone(
          world_id: 990,
          instance_id: 800_000 + System.unique_integer([:positive]),
          scripts: [{:map, :all, ExplorerHiddenPaths, nil}]
        )

      {:ok, zone: zone}
    end

    test "an Explorer who uses Growth Energy gets the leaves, for them alone, and they go again",
         %{zone: zone} do
      {_, guid} = player(zone, @explorer)
      {_, other} = player(zone, @explorer)
      unit = switch(zone)
      assert leaves(zone) == []

      Instance.activate_unit(zone, guid, unit)
      assert eventually(fn -> length(leaves(zone)) == 13 end, 15_000)
      assert_action(zone, {:hide_from, ^other, {:spawned, _}})

      # At their own heights, not set down on the terrain under them.
      assert placed(leaves(zone)) == placed(ExplorerHiddenPaths.leaves())

      # Platforms, as their Creature2 row says: a client lets a player stand on no other kind.
      assert Enum.all?(leaves(zone), &(&1.spawn_def.entity_type == 11))

      # Using it again starts them over: thirteen, not twenty-six.
      Instance.activate_unit(zone, guid, unit)
      assert eventually(fn -> [] != despawned(zone) end, 15_000)
      assert eventually(fn -> length(leaves(zone)) == 13 end, 3_000)

      trigger(zone, "ExplorerHiddenPaths", :on_timer, [{:crumble, {guid, unit}}, 2])
      assert eventually(fn -> leaves(zone) == [] end, 3_000)
    end

    test "the leaves stay under a climber, for three minutes at most", %{zone: zone} do
      {_, guid} = player(zone, @explorer)
      unit = switch(zone)
      Instance.activate_unit(zone, guid, unit)
      assert eventually(fn -> length(leaves(zone)) == 13 end, 15_000)
      hold_timers(zone, script(zone, "ExplorerHiddenPaths").id)

      times_up = fn ->
        trigger(zone, "ExplorerHiddenPaths", :on_timer, [{:crumble, {guid, unit}}, 1])
      end

      # On the eleventh leaf, then in the jump to the twelfth.
      [{ax, ay, az}, {bx, by, bz}] = ExplorerHiddenPaths.leaves() |> Enum.slice(10, 2)

      for at <- [{ax, ay + 0.5, az}, {(ax + bx) / 2, (ay + by) / 2 + 2.0, (az + bz) / 2}] do
        Instance.player_moved(zone, guid, at, nil)
        times_up.()
        assert length(leaves(zone)) == 13
      end

      # Each look adds two seconds: sixty from the first minute to the third.
      looks =
        div(ExplorerHiddenPaths.longest_ms() - ExplorerHiddenPaths.lifetime_ms(48_741), 2_000)

      assert looks == 60
      for _ <- 3..looks, do: times_up.()
      assert length(leaves(zone)) == 13
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^guid, _}}, &1))
      refute falls_safely?(zone, guid)

      # Then they go, and the fall does no harm.
      times_up.()
      assert eventually(fn -> leaves(zone) == [] end, 3_000)
      assert_action(zone, {:apply_aura, ^guid, 39_551})
      assert eventually(fn -> falls_safely?(zone, guid) end, 3_000)
    end

    test "the leaves go when the climber has left them", %{zone: zone} do
      {_, guid} = player(zone, @explorer)
      unit = switch(zone)
      Instance.activate_unit(zone, guid, unit)
      assert eventually(fn -> length(leaves(zone)) == 13 end, 15_000)
      hold_timers(zone, script(zone, "ExplorerHiddenPaths").id)
      times_up = [{:crumble, {guid, unit}}, 1]

      {x, y, z} = Enum.at(ExplorerHiddenPaths.leaves(), 5)
      Instance.player_moved(zone, guid, {x, y + 0.5, z}, nil)
      trigger(zone, "ExplorerHiddenPaths", :on_timer, times_up)
      assert length(leaves(zone)) == 13

      Instance.player_moved(zone, guid, @switch, nil)
      trigger(zone, "ExplorerHiddenPaths", :on_timer, times_up)
      assert eventually(fn -> leaves(zone) == [] end, 3_000)
      refute Enum.any?(actions(zone), &match?({_, {:apply_aura, ^guid, _}}, &1))
    end

    test "a player of another path gets none", %{zone: zone} do
      {_, soldier} = player(zone, @soldier)
      {_, explorer} = player(zone, @explorer)
      unit = switch(zone)

      Instance.activate_unit(zone, soldier, unit)
      Instance.activate_unit(zone, explorer, unit)
      # The Explorer's way, opened after the Soldier's use, is the only one.
      assert eventually(fn -> leaves(zone) != [] end, 15_000)
      assert length(leaves(zone)) == 13
      assert_action(zone, {:hide_from, ^soldier, {:spawned, _}})
      refute Enum.any?(actions(zone), &match?({_, {:hide_from, ^explorer, _}}, &1))
    end

    test "the mission completes at the switch without a leaf", %{zone: zone} do
      {id, guid} = player(zone, @explorer)
      {x, y, z} = @switch
      Instance.player_moved(zone, guid, {x + 1.0, y, z}, nil)

      assert eventually(
               fn -> match?(%{completed: true}, MemoryStore.dump(id).missions[@mission]) end,
               10_000
             )

      assert leaves(zone) == []
    end
  end

  defp player(zone, path) do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: @switch,
        character: [active_path: path, world_zone_id: 1414],
        health: 10_000
      )

    _ = collect_packets(200)
    {id, guid}
  end

  defp switch(zone) do
    assert [%{entity: %{guid: unit}}] = creatures_of(zone, 48_741, @switch, 3.0)
    unit
  end

  defp leaves(zone), do: creatures_of(zone, @leaf, @switch, 60.0)

  defp despawned(zone), do: Enum.filter(actions(zone), &match?({_, {:despawn, _}}, &1))

  # An aura on FallingDamageMultiplier (134) with no value: `Zone.FallDamage` takes nothing.
  defp falls_safely?({world, instance}, guid) do
    :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid]
    |> Map.get(:auras, %{})
    |> Enum.any?(&match?({_key, %{modifier: %{property: 134}}}, &1))
  end

  defp placed(leaves) do
    leaves
    |> Enum.map(fn
      %{entity: %{position: {x, y, z}}} -> {round(x * 10), round(y * 10), round(z * 10)}
      {x, y, z} -> {round(x * 10), round(y * 10), round(z * 10)}
    end)
    |> Enum.sort()
  end

  defp run({ax, _, az}, {bx, _, bz}),
    do: :math.sqrt((ax - bx) * (ax - bx) + (az - bz) * (az - bz))
end
