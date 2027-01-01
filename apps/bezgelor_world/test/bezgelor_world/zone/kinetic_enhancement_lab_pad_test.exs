defmodule BezgelorWorld.Zone.KineticEnhancementLabPadTest do
  @moduledoc """
  The Eldan Teleporter of Exo-Lab 729 (Northern Wastes) in a running zone (issue 3940): stepping onto the pad at the end
  of the upper hall carries a player down into the Kinetic Enhancement Lab, where the units of "Timely Observations"
  (7090, 7091) and of the lab's six other quests stand, and the pad they land on carries them back up. A recording of
  the live game shows both ways (https://www.youtube.com/watch?v=ZkX6_zUPNNc, 8:55 and 13:29).
  """
  use BezgelorWorld.ScriptCase, async: false
  @moduletag :no_client_data

  alias BezgelorWorld.Zone.Instance

  # The markers on top of the two pads: WorldLocation2 26637 (the upper hall) and 43408 (the lab).
  @hall {-28_700.035, -686.622, -29_594.979}
  @lab {-28_718.658, -833.941, -29_653.527}

  setup do
    {:ok,
     zone: start_zone(world_id: 1658, instance_id: 800_000 + System.unique_integer([:positive]))}
  end

  test "the pad in the upper hall carries the player into the lab", %{zone: zone} do
    assert carried(zone, @hall) == @lab
  end

  test "the pad in the lab carries the player back up", %{zone: zone} do
    assert carried(zone, @lab) == @hall
  end

  # Where a player lands who walks onto the pad at `pad` from 12 m away.
  defp carried(zone, {x, y, z} = pad) do
    guid =
      enter(zone, connection(),
        id: 70_000 + System.unique_integer([:positive]),
        position: {x + 12.0, y, z},
        character: [level: 50],
        health: 10_000
      )

    collect_packets(200)
    Instance.player_moved(zone, guid, {x + 9.0, y, z}, nil)
    _ = Instance.info(zone)
    refute_received {:teleport_to, _}

    Instance.player_moved(zone, guid, pad, nil)
    assert_receive {:teleport_to, location}, 3_000
    location.position
  end
end
