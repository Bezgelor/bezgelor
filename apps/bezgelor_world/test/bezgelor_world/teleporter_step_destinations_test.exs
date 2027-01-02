defmodule BezgelorWorld.TeleporterStepDestinationsTest do
  @moduledoc """
  Where the teleporter steps closed on 2026-12-04 lead (docs/design/designed-values.md, "Teleporter
  steps closed from client markers and portal units"): the drill checks that the player can reach the
  unit or pad; this checks the far end, and that each pad has its way back.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.{Instances, Teleporters}

  # Creature2 portal => {world, arrival WorldLocation2}
  # (World 2173 starts the player on the pod of its entrance, WorldLocation2 38712, which is its way out too: the pad
  # is disarmed under a player who arrives on it.)
  @portals %{
    50_377 => {2173, 38_712},
    50_402 => {2173, 38_712},
    50_431 => {2189, 38_927},
    50_439 => {2189, 38_927},
    50_853 => {2352, 39_878},
    50_854 => {2352, 39_878},
    56_259 => {2967, 41_310},
    56_258 => {2967, 41_310}
  }

  # {step's WorldLocation2, far WorldLocation2}
  @pads [{32_430, 32_457}, {32_435, 32_462}, {28_467, 28_465}]

  test "each portal leads into its instance, at the instance's start" do
    for {creature, {world, arrival}} <- @portals do
      assert {:ok, %{direction: :enter, world_id: ^world}} = Instances.portal(creature),
             "Creature2 #{creature}"

      start = BezgelorData.Instances.start(BezgelorData.Instances.for_world(world), creature)
      assert start.world_location_id == arrival, "world #{world}"
    end
  end

  test "each pad pair carries both ways and lands on the far marker" do
    for {near, far} <- @pads, {id, marker} <- [{":in", far}, {":out", near}] do
      assert %{to: to, rule: "way_out_direction", provenance: "guess"} =
               Teleporters.get("wl#{near}-wl#{far}#{id}")

      assert {:ok, l} = BezgelorData.Store.get_world_location(marker)
      {x, y, z} = to.position
      assert_in_delta x, l.position0, 0.01
      assert_in_delta y, l.position1, 0.01
      assert_in_delta z, l.position2, 0.01
      assert to.world_id == l.worldId
    end
  end
end
