defmodule BezgelorWorld.Zone.VeggieDelightZoneTest do
  @moduledoc """
  Veggie Delight (challenge 294) in the real Auroria, as GitHub #2240 reports it: a level 17 player
  walked up to Sallec Farmstead and the challenge started and ended with a gold medal in the same
  second. Its start location is also its indicator (WorldLocation2 42535, radius 54), and reaching
  the indicator was its goal. Its radishes and carrots are what it counts.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @challenge 294
  @radish 25_444
  @plagued 25_447
  @farmstead 1234
  # 150 m east of the circle, and the middle of it.
  @outside {-2300.0, -920.0, -1364.0}
  @middle {-2451.1, -921.6, -1363.5}

  defp challenges(zone, player), do: activity(zone, {:player_challenges, player}).challenges

  defp use_unit(zone, player, unit) do
    {x, y, z} = unit.entity.position
    Instance.player_moved(zone, player, {x + 1.0, y, z}, nil)
    Instance.activate_unit(zone, player, unit.entity.guid)
  end

  test "walking in wins nothing; each good vegetable counts once and a plagued one does not" do
    zone = start_zone(world_id: 22, instance_id: 294_000 + System.unique_integer([:positive]))

    player =
      enter(zone, connection(),
        position: @outside,
        character: [level: 17, class: 5, faction_id: 166, world_zone_id: @farmstead],
        health: 100_000
      )

    # (The first check records where the player stands; the next one sees the walk in.)
    Process.sleep(1_500)
    Instance.player_moved(zone, player, @middle, nil)
    Instance.zone_entered(zone, player, @farmstead)
    Process.sleep(2_500)

    s = challenges(zone, player)
    assert %{unlocked: true, completion_count: 0, best_tier: 0} = s.records[@challenge]
    assert s.active == %{}

    [plagued | _] = creatures_of(zone, @plagued, @middle, 60.0)
    use_unit(zone, player, plagued)
    Process.sleep(1_500)
    assert challenges(zone, player).active == %{}

    # Units of the farmstead's own zone, near the middle.
    [first, second | _] =
      Enum.sort_by(creatures_of(zone, @radish, @middle, 40.0), & &1.entity.guid)

    use_unit(zone, player, first)

    assert eventually(
             fn -> match?(%{count: 1}, challenges(zone, player).active[@challenge]) end,
             5_000
           )

    use_unit(zone, player, first)
    Process.sleep(1_500)
    assert %{count: 1} = challenges(zone, player).active[@challenge]

    use_unit(zone, player, second)

    assert eventually(
             fn -> match?(%{count: 2}, challenges(zone, player).active[@challenge]) end,
             5_000
           )
  end
end
