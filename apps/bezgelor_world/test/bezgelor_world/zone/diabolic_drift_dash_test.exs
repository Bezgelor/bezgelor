defmodule BezgelorWorld.Zone.DiabolicDriftDashTest do
  @moduledoc """
  The race Diabolic Drift Dash (challenge 1134) of the daily Spirited Snowdrift Sprint (10449, 10446), Arcterra: the
  Holorings (Creature2 72374) along its way boost a racer, its own spell lies on the racer while it runs, and it lasts
  three minutes. docs/design/designed-values.md, "The rings of Diabolic Drift Dash". Its start by the Iceblood Soulstone
  and the quest's steps are in `quest/level_50_quest_units_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Challenge
  alias BezgelorWorld.Zone.FallDamage

  @moduletag timeout: 180_000

  @world 3335
  @ring 72_374
  @boost 83_358
  # "Snowdrift Sprinter - Race Music and Phasing"
  @race_spell 83_359
  @race 1134
  # WorldZone "Ruins of Milug"
  @milug 4770
  # WorldLocation2 51158 and 51157.
  @start {-415.4, -955.6, -589.4}
  @goal {-977.3, -915.6, -1380.7}

  setup_all do
    instance = 620_000 + System.unique_integer([:positive])

    {:ok, pid} =
      BezgelorWorld.Zone.InstanceSupervisor.start_instance(@world, instance, %{
        id: @world,
        scripts: []
      })

    on_exit(fn -> BezgelorWorld.Zone.InstanceSupervisor.stop_instance(@world, instance) end)
    _ = :sys.get_state(pid, 60_000)
    {:ok, zone: {@world, instance}}
  end

  setup %{zone: zone} do
    id = 94_000 + System.unique_integer([:positive])

    guid =
      enter(zone, connection(),
        id: id,
        position: @start,
        character: [level: 50, faction_id: 166, world_zone_id: @milug],
        health: 100_000
      )

    {:ok, guid: guid}
  end

  test "the rings lead from the start to the goal", %{zone: zone} do
    rings = zone |> creatures_of(@ring, @start, 3_000.0) |> Enum.map(& &1.entity.position)
    assert length(rings) == 42

    places = [@start, @goal | rings]
    reached = reach([@start], places -- [@start], 75.0)
    assert @goal in reached
    assert length(reached) == length(places)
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
    [ring | _] = creatures_of(zone, @ring, @start, 200.0)
    run_through(zone, guid, ring)
    _ = Instance.info(zone)
    assert stacks(zone, guid) == 0
  end

  test "the race lasts three minutes", %{zone: zone, guid: guid} do
    race(zone, guid)
    assert Challenge.duration_ms(@race) == 180_000
    now = System.system_time(:millisecond)
    left = Challenge.summary(challenges(zone, guid), now).active[@race].remaining_ms
    assert_in_delta left, 180_000, 3_000
  end

  test "the race's own spell lies on the racer until the race ends, and a leap costs nothing", %{
    zone: zone,
    guid: guid
  } do
    refute worn?(zone, guid)
    assert falling_damage(zone, guid) == 1.0

    race(zone, guid)
    assert eventually(fn -> worn?(zone, guid) end, 3_000), "the race's spell is not on the racer"
    assert falling_damage(zone, guid) == 0.0

    Instance.player_moved(zone, guid, @goal, nil)
    assert eventually(fn -> not is_map_key(challenges(zone, guid).active, @race) end, 5_000)
    assert eventually(fn -> not worn?(zone, guid) end, 3_000), "the race's spell stayed"
    assert falling_damage(zone, guid) == 1.0
  end

  test "the race's own spell goes when the race is given up", %{zone: zone, guid: guid} do
    race(zone, guid)
    assert eventually(fn -> worn?(zone, guid) end, 3_000)

    assert :ok = activity(zone, {:challenge, guid, :abandon, @race, 1})
    assert eventually(fn -> not worn?(zone, guid) end, 3_000), "the race's spell stayed"
  end

  # -- helpers ----------------------------------------------------------------------

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp race(zone, guid) do
    assert :ok = activity(zone, {:challenge, guid, :unlock, @race, 1})
    assert :ok = activity(zone, {:challenge, guid, :activate, @race, 1})
    assert is_map_key(challenges(zone, guid).active, @race)
  end

  # Along the ground, straight through the ring.
  defp run_through(zone, guid, ring) do
    {x, y, z} = ring.entity.position
    Instance.player_moved(zone, guid, {x - 9.0, y, z}, nil)
    Instance.player_moved(zone, guid, {x + 9.0, y, z}, nil)
  end

  defp auras(zone, guid), do: Instance.spell_state(zone, guid)[:auras] || []

  defp worn?(zone, guid), do: Enum.any?(auras(zone, guid), &(&1.spell4_id == @race_spell))

  defp falling_damage({world, instance}, guid) do
    state = :sys.get_state(Instance.via_tuple(world, instance), 30_000)
    FallDamage.multiplier(state.player_info[guid], 50)
  end

  defp stacks(zone, guid) do
    zone
    |> auras(guid)
    |> Enum.filter(&(&1.spell4_id == @boost))
    |> Enum.map(& &1.stacks)
    |> Enum.max(fn -> 0 end)
  end

  defp reach(reached, left, step) do
    case Enum.split_with(left, fn p -> Enum.any?(reached, &(flat(&1, p) <= step)) end) do
      {[], _} -> reached
      {next, left} -> reach(reached ++ next, left, step)
    end
  end

  defp flat({x1, _, z1}, {x2, _, z2}), do: :math.sqrt((x1 - x2) ** 2 + (z1 - z2) ** 2)
end
