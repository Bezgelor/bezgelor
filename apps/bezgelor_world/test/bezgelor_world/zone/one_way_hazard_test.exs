defmodule BezgelorWorld.Zone.OneWayHazardTest do
  @moduledoc """
  A listed unit (the avalanches of Whitevale and the Raging Rapids, the walking Game Hunter Joresh) leaves when its
  one-way path ends and comes back after its respawn time; any other unit on a one-way path stays where it ends. No
  second copy of that unit stands there.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.CombatCase

  alias BezgelorCore.{AI, Spline}
  alias BezgelorData.Store
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, SpawnOverlap}

  @pos {1000.0, 10.0, 1000.0}
  @avalanche 26_621
  # The avalanches of the Raging Rapids (Malgrave).
  @rapids_avalanche 35_988
  # A Thayd off-loader on a one-way path in the captured spawns.
  @off_loader 26_554
  # Game Hunter Joresh - Pathing, and the Joresh who gives 3177.
  @joresh_walking 9_659
  @joresh 9_661

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Slope"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)
    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp runner(ctx, creature_id) do
    guid = spawn_creature(ctx.world_id, ahead(@pos, 0.0, 10.0), creature_id: creature_id, faction: 219)
    # A short straight table spline run once (mode 0), as the captured spawns have it.
    nodes =
      for d <- [8.0, 10.0, 12.0, 14.0],
          do: %{position: ahead(@pos, 0.0, d), delay: 0.0, frame_time: 0.0}

    {:ok, spline} = Spline.new(1, nodes, 1, 0, 8.0)

    :ok =
      Instance.update_creature(ctx.zone, guid, fn c ->
        %{c | ai: AI.new(ahead(@pos, 0.0, 10.0), patrol_spline: spline, patrol_spline_elapsed: 0.0)}
      end)

    guid
  end

  # A world's spawns as a zone places them, after the overlap check.
  defp loaded(world_id) do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(world_id)
    {kept, _dropped} = SpawnOverlap.reject_overlapping(defs, &Creatures.variant_key/1)
    kept
  end

  # Does the spawn run its path once? A spawn matched to a client spline as the data loads keeps the capture's mode in
  # `spline_config` (0), and its `patrol_mode` is then the word for it.
  defp once?(%{spline_config: %{mode: mode}}), do: mode == 0
  defp once?(d), do: d.patrol_mode == 0

  defp gone?(zone, guid) do
    c = Instance.get_creature(zone, guid) || flunk("the creature is not in the zone")
    AI.dead?(c.ai) or Map.get(c, :despawned, false)
  end

  test "the avalanche leaves at the end of its path", ctx do
    enter_player(ctx.zone, 1, position: @pos, health: 100_000)
    guid = runner(ctx, @avalanche)

    eventually(fn -> gone?(ctx.zone, guid) end, 15_000, "the avalanche stayed at the end of its path")
  end

  test "an avalanche of the Raging Rapids leaves at the end of its path", ctx do
    enter_player(ctx.zone, 4, position: @pos, health: 100_000)
    guid = runner(ctx, @rapids_avalanche)

    eventually(
      fn -> gone?(ctx.zone, guid) end,
      15_000,
      "the avalanche stayed at the end of its path"
    )
  end

  test "every avalanche placed in the Raging Rapids runs down a one-way path" do
    {:ok, %{creature_spawns: captured}} = Store.get_creature_spawns(1061)
    assert length(for s <- captured, s.creature_id == @rapids_avalanche, do: s) == 17

    placed = for d <- loaded(1061), d.creature_id == @rapids_avalanche, do: d
    assert length(placed) == 9
    assert Enum.all?(placed, &(is_integer(&1.patrol_path_id) and once?(&1)))
  end

  test "the walking Game Hunter Joresh leaves at the end of his path, comes back and walks it again (#1330)",
       ctx do
    enter_player(ctx.zone, 3, position: @pos, health: 100_000)
    guid = runner(ctx, @joresh_walking)

    eventually(
      fn -> gone?(ctx.zone, guid) end,
      15_000,
      "the walker stayed at the end of his path"
    )

    gone = Instance.get_creature(ctx.zone, guid)

    # His timer runs (45 to 75 s for the captured spawn, `Zone.Respawn`); the test sends its message at once.
    assert is_integer(Process.read_timer(gone.respawn_timer))
    {w, i} = ctx.zone
    send(GenServer.whereis(Instance.via_tuple(w, i)), {:respawn_creature, guid})

    eventually(
      fn -> Instance.get_creature(ctx.zone, guid).incarnation != gone.incarnation end,
      5_000,
      "he did not come back"
    )

    eventually(
      fn -> gone?(ctx.zone, guid) end,
      15_000,
      "he came back and did not walk to the end again"
    )
  end

  test "Joresh's captured walk ends where the captured quest giver stands (#1330)" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)

    assert [%{patrol_path_id: path} = walker] =
             for(d <- defs, d.creature_id == @joresh_walking, do: d)

    assert once?(walker)

    assert [%{position: [x, _y, z]}] = for(d <- defs, d.creature_id == @joresh, do: d)

    {:ok, spline} = Store.get_spline(path)
    last = List.last(spline.nodes)
    assert :math.sqrt((last.position0 - x) ** 2 + (last.position2 - z) ** 2) < 1.0
  end

  # {world, the unit's creatures, its one-way path}; the capture has it walking there and standing at the end.
  for {name, world_id, creature_ids, path} <- [
        {"Exile Trooper (Algoroc)", 51, [22_594], 19_273},
        {"Grimvault human", 1061, [65_536], 21_109},
        {"Levian Expedition Soldier", 1387, [47_165, 47_167], 14_413}
      ] do
    test "#{name}: one walks there, and no second one stands where the walk ends" do
      path = unquote(path)
      units = for d <- loaded(unquote(world_id)), d.creature_id in unquote(creature_ids), do: d
      assert [walker] = Enum.filter(units, &(Map.get(&1, :patrol_path_id) == path))
      assert once?(walker)

      {:ok, spline} = Store.get_spline(path)
      last = List.last(spline.nodes)

      at_the_end =
        for %{position: [x, _y, z]} = d <- units,
            :math.sqrt((last.position0 - x) ** 2 + (last.position2 - z) ** 2) < 1.0,
            do: d

      assert at_the_end == []
    end
  end

  test "another unit on a one-way path stays", ctx do
    enter_player(ctx.zone, 2, position: @pos, health: 100_000)
    guid = runner(ctx, @off_loader)

    Process.sleep(5_000)
    refute gone?(ctx.zone, guid)
  end
end
