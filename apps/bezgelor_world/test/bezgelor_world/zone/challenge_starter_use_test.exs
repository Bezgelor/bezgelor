defmodule BezgelorWorld.Zone.ChallengeStarterUseTest do
  @moduledoc """
  Players' reports #3208 and #3210 in the real Illium (world 22): the Collegium Creature Catcher starts
  Experiment Escapees (703), and Drill Sergeant Corvia starts Back to Basic (956) when she is used, not
  when a player walks up to her (`BezgelorWorld.ChallengeStarterTest`).
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ShiphandHelpers, only: [enter_sturdy: 3]

  alias BezgelorWorld.Zone.Instance

  @escapees 703
  @catcher 40_682
  @catcher_at {-3392.937, -887.2487, -456.7525}
  @back_to_basic 956
  @sergeant 56_446
  @sergeant_at {-3009.472, -905.2151, -531.7661}

  @illium 2191
  @course 4429

  setup do
    {:ok,
     zone: start_zone(world_id: 22, instance_id: 703_000 + System.unique_integer([:positive]))}
  end

  defp join(zone, {x, y, z}, world_zone) do
    guid =
      enter_sturdy(zone, connection(),
        id: 79_000 + System.unique_integer([:positive]),
        position: {x + 60.0, y, z},
        character: [level: 15, faction_id: 166, world_zone_id: world_zone]
      )

    # The first check notes where the player stands; then the walk up to the unit.
    assert eventually(
             fn -> activity(zone, {:player_challenges, guid}).challenges.inside != nil end,
             5_000
           )

    Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
    Instance.zone_entered(zone, guid, world_zone)
    guid
  end

  defp challenges(zone, guid), do: activity(zone, {:player_challenges, guid}).challenges

  defp press(zone, guid, creature, at) do
    [unit | _] = creatures_of(zone, creature, at, 5.0)
    Instance.activate_unit(zone, guid, unit.entity.guid, :cast, 0)
    _ = Instance.info(zone)
  end

  test "the Collegium Creature Catcher can be used in Illium and starts Experiment Escapees", %{
    zone: zone
  } do
    guid = join(zone, @catcher_at, @illium)

    # Another challenge of Illium (Spread the Word, 709) is unlocked by now.
    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, guid).records[709]) end,
             5_000
           )

    refute match?(%{unlocked: true}, challenges(zone, guid).records[@escapees])

    press(zone, guid, @catcher, @catcher_at)

    assert eventually(fn -> Map.has_key?(challenges(zone, guid).active, @escapees) end, 5_000)
  end

  test "Drill Sergeant Corvia starts Back to Basic when she is used", %{zone: zone} do
    guid = join(zone, @sergeant_at, @course)

    assert eventually(
             fn -> match?(%{unlocked: true}, challenges(zone, guid).records[@back_to_basic]) end,
             5_000
           )

    # Two checks beside her start nothing (they run once a second).
    Process.sleep(2_500)
    refute Map.has_key?(challenges(zone, guid).active, @back_to_basic)

    press(zone, guid, @sergeant, @sergeant_at)

    assert eventually(
             fn -> Map.has_key?(challenges(zone, guid).active, @back_to_basic) end,
             5_000
           )
  end
end
