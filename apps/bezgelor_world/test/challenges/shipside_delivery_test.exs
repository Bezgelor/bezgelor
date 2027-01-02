defmodule BezgelorWorld.Challenges.ShipsideDeliveryTest do
  @moduledoc """
  GitHub #982: "Shipside Delivery" (challenge 958, Spaceport Alpha, world 22) could not be played. Its
  Delivery Plans (Creature2 45557) did nothing when used, none of its goods stood in the port, and being
  in the port was taken for its goal. Two retail recordings show the plans start it with 0/3, which
  stays 0/3 in the port. Where a good goes is a guess (docs/design/designed-values.md).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Scripts.ShipsideDelivery

  @challenge 958
  @plans 45_557
  @plans_at {-3554.25, -878.0894, -822.8124}
  # In the port and out of the plans' reach.
  @beside {-3554.25, -878.0894, -832.0}
  @at_plans {-3554.25, -878.0894, -825.0}
  @away {-3590.0, -878.0894, -830.0}

  @moduletag timeout: 240_000

  setup do
    # (`scripts: nil`: the scripts of a live zone)
    zone =
      start_zone(
        world_id: 22,
        instance_id: 851_000 + System.unique_integer([:positive]),
        scripts: nil,
        load_timeout: 120_000
      )

    guid =
      enter(zone, connection(),
        id: 79_500 + System.unique_integer([:positive]),
        position: @beside,
        character: [level: 50, faction_id: 166, world_zone_id: 2193]
      )

    assert activity(zone, {:challenge, guid, :unlock, @challenge, 1}) == :ok
    {:ok, zone: zone, guid: guid}
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@challenge] do
      %{count: n} -> n
      nil -> nil
    end
  end

  defp use_plans(zone, guid) do
    [plans] = creatures_of(zone, @plans, @plans_at, 5.0)
    move(zone, guid, @at_plans)
    Instance.activate_unit(zone, guid, plans.entity.guid)
    assert eventually(fn -> count(zone, guid) != nil end, 10_000), "the plans did not start it"
  end

  defp goods(zone, creature), do: creatures_of(zone, creature, @plans_at, 200.0)

  # (the walk there takes longer than the zone's look at who stands by the plans)
  defp pick_up(zone, guid, good) do
    move(zone, guid, good.entity.position)
    Process.sleep(600)
    Instance.activate_unit(zone, guid, good.entity.guid, :plain, 0)
    _ = Instance.info(zone)
  end

  defp move(zone, guid, position) do
    Instance.player_moved(zone, guid, position, nil)
    _ = Instance.info(zone)
  end

  defp carried(zone, guid) do
    auras = Enum.map(Instance.spell_state(zone, guid)[:auras] || [], & &1.spell4_id)
    Enum.filter(Map.values(ShipsideDelivery.goods()), &(&1 in auras))
  end

  defp hidden?(zone, guid, good),
    do: MapSet.member?(Instance.hidden_units(zone, guid), good.entity.guid)

  test "the plans start it at 0, and being in the port or at the plans empty-handed counts nothing",
       %{zone: zone, guid: guid} do
    use_plans(zone, guid)
    assert count(zone, guid) == 0

    move(zone, guid, @away)
    refute eventually(fn -> count(zone, guid) != 0 end, 2_500)
    move(zone, guid, @at_plans)
    refute eventually(fn -> count(zone, guid) != 0 end, 1_500)
  end

  test "each good is picked up, carried to the plans and counted once", %{zone: zone, guid: guid} do
    use_plans(zone, guid)

    for {{creature, aura}, n} <- Enum.with_index(ShipsideDelivery.goods(), 1) do
      [good, other | _] = goods(zone, creature)
      pick_up(zone, guid, good)
      assert eventually(fn -> carried(zone, guid) == [aura] end, 2_000), "#{creature} not carried"
      assert hidden?(zone, guid, good)

      # One at a time: the next stays where it is.
      pick_up(zone, guid, other)
      refute hidden?(zone, guid, other)
      assert count(zone, guid) == n - 1

      move(zone, guid, @at_plans)
      assert eventually(fn -> count(zone, guid) == n end, 3_000), "#{creature} did not count"
      assert eventually(fn -> carried(zone, guid) == [] end, 2_000)

      # Going to the plans again without a good counts nothing more.
      move(zone, guid, @away)
      Process.sleep(600)
      move(zone, guid, @at_plans)
      refute eventually(fn -> count(zone, guid) != n end, 1_000)
    end
  end

  test "a good is taken only in a run, and is back when the run ends", %{zone: zone, guid: guid} do
    [good | _] = goods(zone, 45_444)
    pick_up(zone, guid, good)
    assert carried(zone, guid) == []
    refute hidden?(zone, guid, good)

    use_plans(zone, guid)
    pick_up(zone, guid, good)
    assert hidden?(zone, guid, good)

    assert activity(zone, {:challenge, guid, :abandon, @challenge, 1}) == :ok
    assert eventually(fn -> not hidden?(zone, guid, good) end, 5_000), "the good stayed away"
    assert eventually(fn -> carried(zone, guid) == [] end, 5_000), "still carried after the run"
  end

  test "three of each good stand in the port, level with the plans and away from them", %{
    zone: zone
  } do
    {px, py, pz} = @plans_at

    for {creature, _aura} <- ShipsideDelivery.goods() do
      goods = goods(zone, creature)
      assert length(goods) == 3

      for %{entity: %{position: {x, y, z}}} <- goods do
        assert_in_delta y, py, 0.1
        assert :math.sqrt((x - px) ** 2 + (z - pz) ** 2) > 30.0
      end
    end
  end
end
