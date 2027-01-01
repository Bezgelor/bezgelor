defmodule BezgelorWorld.Zone.ProsperityCavernsTunnelTest do
  @moduledoc """
  A player report on 1.1.1 (level 12): the Abandoned Protostar Tunnel of "Undermining Operation" 8785 in Ellevar
  (Creature2 47912, an Explorer door's alternate entrance, Activate only) did nothing, and every open step of the
  quest is inside Prosperity Caverns. It lands on the caverns' exit marker (WorldLocation2 37695); the caverns'
  'Tunnel' (45987) has no activate spell but a prompt, so the client presses it with ClientActivateUnit, and it
  lands on the tunnel's marker (47590). Exit units of `objective_teleports.json` (`BezgelorWorld.ObjectiveTeleports`).

  Issue 4629: the Explorer's own way in, the Mining Drill (47856) of "Troubling Rumblings" (path mission 3044), led
  nowhere, so its press completed the mission on the spot.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Path.MemoryStore, as: PathStore
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 22

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  test "the Abandoned Protostar Tunnel takes a player of Undermining Operation into Prosperity Caverns",
       %{id: id} do
    MemoryStore.save_quest(id, %{
      id: 8785,
      state: 1,
      flags: 2,
      objectives: [3, 3, 0, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-2055.5, -658.3, -2823.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 12], health: 10_000)
    collect_packets(200)

    # ClientActivateUnitCast: the tunnel's activate spell (Spell4 1817) has a 2 s cast and no prompt.
    Instance.activate_unit(zone, guid, unit(zone, 47_912, at), :cast, 1)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, {-2829.27, -1175.31, -2713.22}) < 0.5
  end

  test "the Mining Drill takes an Explorer into Prosperity Caverns, where Troubling Rumblings is done",
       %{id: id} do
    PathStore.reset(id)
    on_exit(fn -> PathStore.reset(id) end)
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-2050.7, -657.7, -2842.5}

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 12, faction_id: 166, active_path: 3, world_zone_id: 37],
        health: 10_000
      )

    collect_packets(200)

    # The Explorer's click on a door without an activate spell: ClientActivateUnit.
    Instance.activate_unit(zone, guid, unit(zone, 47_856, at), :plain, 0)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, {-2829.27, -1175.31, -2713.22}) < 0.5
    refute rumblings_done?(id)

    # The caverns (zone 2519), as the client reports them on arrival.
    Instance.path(zone, guid, {:zone, 2519})
    assert eventually(fn -> rumblings_done?(id) end, 3_000)
  end

  defp rumblings_done?(id),
    do: match?(%{missions: %{3044 => %{completed: true}}}, PathStore.dump(id))

  test "the Prosperity Caverns 'Tunnel' (no activate spell, pressed with F) takes the player back out",
       %{id: id} do
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-2831.0, -1174.8, -2713.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 12], health: 10_000)
    collect_packets(200)

    # ClientActivateUnit
    Instance.activate_unit(zone, guid, unit(zone, 45_987, at), :plain, 0)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, {-2056.66, -658.27, -2824.75}) < 0.5
  end
end
