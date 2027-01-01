defmodule BezgelorWorld.Zone.WurmTunnelWayOutTest do
  @moduledoc """
  The way out of a Wurm Tunnel (GitHub #2645): the Escape Rope hangs so low that players could not use it at some
  landings. The Escape Rope Hole (67442) beside each landing is walked into (`wurm_tunnels.json`, `Zone.PortalPads`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Instances
  alias BezgelorWorld.Zone.PortalPads

  @hole 67_442
  # The Celestion tunnel and its first start, WorldLocation2 48262, 6 m above the floor.
  @tunnel 3_159
  @start {-34.8, -1206.5, 132.3}
  @landing {-34.8, -1212.8, 132.3}

  test "a player who lands in the tunnel stays, and leaves by walking into the burrow beside the landing" do
    zone =
      start_zone(world_id: @tunnel, instance_id: 868_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: 26_450 + System.unique_integer([:positive]),
        position: @start,
        character: [level: 50],
        health: 1_000_000
      )

    assert [hole] = creatures_of(zone, @hole, @landing, 8.0)
    {x, y, z} = hole.entity.position
    unit = hole.entity.guid

    for p <- [@start, @landing], do: Instance.player_moved(zone, guid, p, nil)
    refute_receive {:connection_message, {:use_portal, _}}, 500

    Instance.player_moved(zone, guid, {x + 0.5, y, z}, nil)
    assert_receive {:connection_message, {:use_portal, ^unit}}, 3_000
  end

  test "the burrow is an exit, a little wider than its unit" do
    assert {:ok, %{direction: :exit}} = Instances.portal(@hole)
    assert PortalPads.walk_in?(@hole)
    assert PortalPads.radius_of(@hole) == 1.5
  end
end
