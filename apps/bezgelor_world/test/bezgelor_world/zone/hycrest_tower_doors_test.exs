defmodule BezgelorWorld.Zone.HycrestTowerDoorsTest do
  @moduledoc """
  The tower of Hycrest in Auroria has a door at its foot and one at its top (Creature2 13290 and 13298, "Hycrest Tower
  Door (Bottom)" and "(Top)", both captured). Their activate spell (Spell4 1817) is Activate only, so a player used
  them and stayed where they were (GitHub #922). Each now leads to the client's marker in front of the other
  (`objective_teleports.json`, WorldLocation2 9383 and 9389).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 22
  @bottom_door 13_290
  @top_door 13_298
  @bottom_marker 9389
  @top_marker 9383

  setup do
    id = 77_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp marker(id) do
    {:ok, l} = BezgelorData.Store.get_world_location(id)
    {l.position0 / 1, l.position1 / 1, l.position2 / 1}
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  # The door beside the marker is used as the client does it (ClientActivateUnitCast), and leads to the other one.
  defp use_door(zone, guid, creature_id, here, there) do
    assert [door | _] = creatures_of(zone, creature_id, marker(here), 5.0)
    Instance.activate_unit(zone, guid, door.entity.guid, :cast, 1)
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, marker(there)) < 0.5
    location
  end

  test "the door at the foot leads to the top, and the one at the top back down", %{id: id} do
    zone = start_zone(world_id: @world, instance_id: 850_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: marker(@bottom_marker),
        character: [level: 20, faction_id: 166],
        health: 100_000
      )

    collect_packets(200)

    top = use_door(zone, guid, @bottom_door, @bottom_marker, @top_marker)
    assert elem(top.position, 1) - elem(marker(@bottom_marker), 1) > 60.0

    Instance.update_entity_position(zone, guid, top.position)
    use_door(zone, guid, @top_door, @top_marker, @bottom_marker)
  end
end
