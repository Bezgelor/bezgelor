defmodule BezgelorWorld.Zone.StakingClaimSwitchTest do
  @moduledoc """
  "STAKING CLAIM: Celestion" (Explorer mission 1872, GitHub #4077): the claim of Exo-Site N22 is on top of a pillar, and the
  Energy Switch across from it did nothing. The switches carry the player over and back (`objective_teleports.json`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store

  @moduletag timeout: 300_000

  @world 51
  @ledge_switch 34_620
  @pillar_switch 35_863
  @ledge {3039.0, -889.0, -1599.2}
  @pillar {2962.0, -895.0, -1639.1}
  # PathExplorerNode 412.
  @claim 26_901

  defp use_switch(creature_id, at) do
    zone =
      start_zone(world_id: @world, instance_id: 867_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: 40_770 + System.unique_integer([:positive]),
        position: at,
        character: [level: 13, faction_id: 167, path: 3],
        health: 50_000
      )

    assert [switch] = creatures_of(zone, creature_id, at, 6.0)
    Instance.activate_unit(zone, guid, switch.entity.guid, :cast, 1)
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    location.position
  end

  defp distance({a, b, c}, {x, y, z}),
    do: :math.sqrt((a - x) ** 2 + (b - y) ** 2 + (c - z) ** 2)

  test "the switch on the ledge carries an explorer onto the claim" do
    {:ok, claim} = Store.get_world_location(@claim)

    assert distance(
             use_switch(@ledge_switch, @ledge),
             {claim.position0, claim.position1, claim.position2}
           ) < claim.radius
  end

  test "the switch on the pillar carries the player back to the ledge" do
    assert distance(use_switch(@pillar_switch, @pillar), @ledge) < 1.0
  end
end
