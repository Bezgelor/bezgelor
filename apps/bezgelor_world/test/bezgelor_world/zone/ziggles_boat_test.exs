defmodule BezgelorWorld.Zone.ZigglesBoatTest do
  @moduledoc """
  Doctor Ziggle (Creature2 22859), the giver of "Collar Retrieval" (Quest2 5419, Whitevale, near Deadrock Prison), stood
  on the water (GitHub #4232). The capture has "Ziggles Boat" (Creature2 23830) under the quest's marker, a Platform unit
  with no path and no map prop, and the zone left it out.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 300_000

  @whitevale 51
  @ziggle 22_859
  @boat 23_830
  # Where the player of the report stood.
  @reporter {1443.9, -1001.4, 327.8}

  test "the boat is in the zone at its captured place, and Doctor Ziggle with it" do
    zone =
      start_zone(
        world_id: @whitevale,
        instance_id: 942_000 + System.unique_integer([:positive]),
        scripts: [],
        load_timeout: 240_000
      )

    assert [boat] = creatures_of(zone, @boat, @reporter, 60.0)
    assert boat.spawn_def.entity_type == 11
    assert boat.spawn_def.keep_height
    {x, y, z} = boat.entity.position
    assert_in_delta x, 1437.7, 0.1
    assert_in_delta y, -1010.1, 0.1
    assert_in_delta z, 314.4, 0.1

    assert [ziggle] = creatures_of(zone, @ziggle, @reporter, 60.0)
    {zx, zy, zz} = ziggle.entity.position
    assert :math.sqrt((zx - x) ** 2 + (zz - z) ** 2) < 20.0
    # The boat is under Ziggle.
    assert zy > y
  end

  test "the boat is a standing platform: no captured path moves it" do
    {:ok, zone} = Store.get_creature_spawns(@whitevale)
    assert [%{position: [x, y, z]}] = Enum.filter(Creatures.placed_platforms(zone), &(&1.creature_id == @boat))
    assert :none == Store.find_entity_spline(@whitevale, @boat, {x, y, z})
  end
end
