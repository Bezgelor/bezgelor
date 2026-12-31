defmodule BezgelorWorld.Zone.MountOverPadsTest do
  @moduledoc """
  A rider who steps onto a teleporter pad rides on where it leads (recordings of the live game, Farside:
  https://www.youtube.com/watch?v=7yKLNXQ9EcU&t=3795s and https://www.youtube.com/watch?v=QSKr3BPWCbw&t=1575s).

  The zone's part, on the pads of Bio-Dome 3 (WorldLocation2 32457 on the floor, 32430 on the ledge): the trip of a
  player on their own mount carries `keep_mount`, the mount moves with its rider, and the pad they land on does not
  carry them back. The move itself: `test/travel/mount_over_pad_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.{Instance, Mounts}

  # Every test loads the world, which can take long on a loaded machine.
  @moduletag timeout: 300_000

  @world 1421
  @floor {1992.581, -936.13, -1230.398}
  @ledge {2027.325, -718.798, -1206.003}
  # [PMOUNT] Summon Spell - Ground Mount - Equivar
  @equivar 2823

  setup do
    id = 75_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {x, y, z} = @floor

    zone =
      start_zone(
        world_id: @world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        load_timeout: 240_000
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 12.0, y, z},
        character: [level: 31],
        health: 1_000_000
      )

    collect_packets(200)
    {:ok, zone: zone, guid: guid}
  end

  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp mount_of(zone, guid), do: :sys.get_state(pid(zone)).player_info[guid].mount

  defp mount_up(zone, guid, spell4_id \\ @equivar) do
    Instance.cast_spell(zone, guid, %{spell4_id: spell4_id})
    assert_receive {:connection_message, {:control_unit, mount, :mount}}, 8_000
    mount
  end

  defp walk(zone, guid, path) do
    for p <- path do
      Instance.player_moved(zone, guid, p, nil)
      _ = Instance.info(zone)
    end
  end

  defp onto({x, y, z} = pad), do: [{x + 12.0, y, z}, {x + 6.5, y, z}, {x + 1.0, y, z}, pad]

  test "a player on their own mount takes it along, and is not carried back", %{
    zone: zone,
    guid: guid
  } do
    process = pid(zone)
    mount = mount_up(zone, guid)

    walk(zone, guid, onto(@floor))
    assert_receive {:teleport_to, %{keep_mount: true, position: landed}}, 8_000
    assert landed == @ledge
    # The pad's own effect does not set the rider on foot.
    assert %{guid: ^mount} = mount_of(zone, guid)

    # The connection's move, as `Teleport` makes it.
    Instance.player_relocated(zone, guid, landed, nil)
    {x, y, z} = landed
    walk(zone, guid, [landed, {x + 1.0, y, z}, landed])
    refute_receive {:teleport_to, _}, BezgelorWorld.Teleporters.carry_delay_ms() + 500

    assert %{guid: ^mount, position: ^landed} = mount_of(zone, guid)
    assert pid(zone) == process
  end

  test "a ride that is not the player's own does not go along", %{zone: zone, guid: guid} do
    # Arctic Shredder, the ride of a story instance: the mounts' class, a type of its own
    mount_up(zone, guid, 84_405)
    walk(zone, guid, onto(@floor))
    assert_receive {:teleport_to, location}, 8_000
    refute Map.has_key?(location, :keep_mount)
  end

  test "a player on foot takes nothing along", %{zone: zone, guid: guid} do
    walk(zone, guid, onto(@floor))
    assert_receive {:teleport_to, location}, 8_000
    refute Map.has_key?(location, :keep_mount)
  end
end
