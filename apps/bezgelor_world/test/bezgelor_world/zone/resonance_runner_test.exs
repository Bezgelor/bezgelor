defmodule BezgelorWorld.Zone.ResonanceRunnerTest do
  @moduledoc """
  The race Resonance Runner (challenge 1079) of the quest Running for Research (9968), Blighthaven: the
  Holorings (Creature2 56509) along the way to the Defile boost a racer who runs through them (GitHub
  #2723, report 3273), and winning the race does the quest's step (GitHub #1187, report 1193).
  docs/design/designed-values.md, "The rings of Resonance Runner".
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 180_000

  @world 1061
  @ring 56_509
  @boost 63_132
  @race 1079
  @quest 9968
  # The second step, "Complete the Resonance Runner challenge".
  @step_index 1
  # WorldLocation2 43678 and 43677.
  @start {2852.0, -972.2, -6133.9}
  @goal {3811.6, -1000.4, -5124.0}

  setup_all do
    instance = 610_000 + System.unique_integer([:positive])
    zone = start_shared(instance)
    {:ok, zone: zone}
  end

  setup %{zone: zone} do
    id = 93_000 + System.unique_integer([:positive])
    {:ok, guid: arrive(zone, id, @start)}
  end

  test "the rings lead from the start to the goal", %{zone: zone} do
    rings = zone |> creatures_of(@ring, @start, 3_000.0) |> Enum.map(& &1.entity.position)
    assert length(rings) == 53

    # No gap is longer than a runner's few seconds: each ring, and the goal, has another place before it.
    places = [@start, @goal | rings]
    reached = reach([@start], places -- [@start], 100.0)
    assert @goal in reached
    assert length(reached) == length(places)

    assert Enum.all?(rings, fn ring -> Enum.all?(rings -- [ring], &(flat(&1, ring) > 20.0)) end)
  end

  test "a racer is boosted by each ring run through, and the boosts add up", %{
    zone: zone,
    guid: guid
  } do
    race(zone, guid)

    [first, second | _] =
      zone
      |> creatures_of(@ring, @start, 200.0)
      |> Enum.sort_by(&flat(&1.entity.position, @start))

    run_through(zone, guid, first)
    assert eventually(fn -> stacks(zone, guid) == 1 end, 3_000), "no boost from the first ring"

    run_through(zone, guid, second)

    assert eventually(fn -> stacks(zone, guid) == 2 end, 3_000),
           "the second ring's boost did not add up"
  end

  test "a ring does nothing for a player who is not racing", %{zone: zone, guid: guid} do
    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    [ring | _] = creatures_of(zone, @ring, @start, 200.0)

    run_through(zone, guid, ring)
    _ = Instance.info(zone)
    assert stacks(zone, guid) == 0
  end

  test "#1187: winning the race does the quest's step", %{zone: zone, guid: guid} do
    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    race(zone, guid)
    assert progress(zone, guid) == 0

    # The goal, reached on foot.
    {x, y, z} = @goal
    Instance.player_moved(zone, guid, {x - 10.0, y, z}, nil)
    Instance.player_moved(zone, guid, @goal, nil)

    assert eventually(fn -> progress(zone, guid) == 1 end, 5_000), "the quest got no progress"
  end

  # -- helpers ----------------------------------------------------------------------

  # One zone for the module: Blighthaven's world has thousands of units.
  defp start_shared(instance) do
    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@world, instance, %{
        id: @world,
        scripts: []
      })

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@world, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {@world, instance}
  end

  defp arrive(zone, id, position) do
    enter(zone, connection(),
      id: id,
      position: position,
      character: [level: 50, faction_id: 166, world_zone_id: 2227],
      health: 100_000
    )
  end

  defp race(zone, guid) do
    assert :ok = activity(zone, {:challenge, guid, :unlock, @race, 1})
    assert :ok = activity(zone, {:challenge, guid, :activate, @race, 1})
    assert %{challenges: %{active: %{@race => _}}} = activity(zone, {:player_challenges, guid})
  end

  # Along the ground, straight through the ring.
  defp run_through(zone, guid, ring) do
    {x, y, z} = ring.entity.position
    Instance.player_moved(zone, guid, {x - 9.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 9.0, y, z}, nil)
  end

  defp stacks(zone, guid) do
    (Instance.spell_state(zone, guid)[:auras] || [])
    |> Enum.filter(&(&1.spell4_id == @boost))
    |> Enum.map(& &1.stacks)
    |> Enum.max(fn -> 0 end)
  end

  defp progress(zone, guid) do
    {world, instance} = zone
    state = :sys.get_state(Instance.via_tuple(world, instance), 30_000)
    Enum.at(state.player_info[guid].quests.quests[@quest].objectives, @step_index, 0)
  end

  defp reach(reached, left, step) do
    case Enum.split_with(left, fn p -> Enum.any?(reached, &(flat(&1, p) <= step)) end) do
      {[], _} -> reached
      {next, left} -> reach(reached ++ next, left, step)
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
