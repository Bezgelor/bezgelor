defmodule BezgelorWorld.Zone.IcemawCavernTest do
  @moduledoc """
  Yeti Extermination (4536, GitHub #1068, reports 1563 and 1597): the Icemaw Alpha (16630) stood at the mouth of Icemaw
  Cavern, the marker both kill steps share, with four "Cave Entrance" units (a yellow portal, 16040 to 16042) round it. The
  client's own direction for his step (QuestDirection 107) leads through the cavern to a 30 m circle in its last chamber
  (WorldLocation2 12394), and the units of the other step are the yetis (docs/design/designed-values.md, "An objective
  whose map marker is the way in").
  """
  use BezgelorWorld.ScriptCase, async: false

  @moduletag timeout: 300_000

  @alpha 16_630
  @frostclaw 16_632
  @portals [16_040, 16_041, 16_042]
  # WorldLocation2 19404 and 12394.
  @mouth {2978.994, -819.096, -4975.87}
  @chamber {2660.63, -879.107, -4647.689}

  setup_all do
    {:ok,
     zone: start_zone(world_id: 51, instance_id: 880_000 + System.unique_integer([:positive]))}
  end

  test "the Icemaw Alpha waits in the last chamber of the cavern, not at its mouth", %{zone: zone} do
    assert [alpha] = creatures_of(zone, @alpha, @chamber, 30.0)
    {_x, y, _z} = alpha.entity.position
    assert_in_delta y, -879.1, 1.0
    assert creatures_of(zone, @alpha, @mouth, 100.0) == []
  end

  test "no portal stands in the mouth of the cavern", %{zone: zone} do
    for id <- @portals, do: assert(creatures_of(zone, id, @mouth, 100.0) == [], "creature #{id}")
  end

  test "the cavern has the four yetis the other step counts", %{zone: zone} do
    assert length(creatures_of(zone, @frostclaw, {2822.3, -848.9, -4901.8}, 150.0)) >= 4
  end
end
