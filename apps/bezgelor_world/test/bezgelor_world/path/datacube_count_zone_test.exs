defmodule BezgelorWorld.Path.DatacubeCountZoneTest do
  @moduledoc """
  "DATACUBE DECRYPTION: Whitevale" (path mission 3103) counts the datacubes the character has read: those from before
  this stay too, and one that is read again only once.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.TestHelpers, only: [wait_until: 2]

  alias BezgelorCore.Telegraph
  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Path.{MemoryStore, Scientist}
  alias BezgelorWorld.Progress.PlayerCache
  alias BezgelorWorld.Zone.Creatures

  @moduletag timeout: 240_000

  @mission 3103
  @scientist 2
  @exile 167

  test "a datacube counts once, with those read before" do
    row = PathData.mission(@mission)
    {:ok, episode} = Store.get(:path_episodes, row.pathEpisodeId)
    cubes = Scientist.zone_datacubes(row.objectId, @exile)
    holders = Map.new(PathData.datacube_creatures())
    {:ok, units, _} = Creatures.world_spawn_defs(episode.worldId)

    unit =
      Enum.find(units, fn u ->
        holders[u.creature_id] in cubes and
          match?({:ok, %{spell4IdActivate00: 0}}, Store.get_creature_full(u.creature_id))
      end)

    assert unit, "no datacube of Whitevale is opened without a spell"
    cube = holders[unit.creature_id]
    before = cubes |> List.delete(cube) |> Enum.take(2)

    zone =
      start_zone(
        world_id: episode.worldId,
        instance_id: 830_000 + System.unique_integer([:positive])
      )

    [%{entity: %{guid: object, position: {x, y, z} = at}} | _] =
      creatures_of(zone, unit.creature_id, List.to_tuple(unit.position), 3.0)

    id = 71_000 + System.unique_integer([:positive])

    on_exit(fn ->
      PlayerCache.delete(id)
      MemoryStore.reset(id)
    end)

    near = {x + 1.0, y, z}

    come = fn ->
      guid =
        enter(zone, connection(),
          id: id,
          position: near,
          character: [
            level: 25,
            active_path: @scientist,
            faction_id: @exile,
            world_zone_id: episode.worldZoneId
          ]
        )

      Instance.player_moved(zone, guid, near, {Telegraph.angle_to(near, at), 0.0, 0.0})
      _ = collect_packets(300)
      guid
    end

    guid = come.()
    assert counted(zone, guid) == 0
    PlayerCache.put_datacubes(id, Map.new(before, &{{:datacube, &1}, 1}))
    Instance.activate_unit(zone, guid, object, :plain, 1)
    wait_until(fn -> counted(zone, guid) == 3 end, 6_000)

    # The next day
    PlayerCache.put_datacubes(id, Map.new([cube | before], &{{:datacube, &1}, 1}))
    {:ok, _} = Instance.leave(zone, guid)
    guid = come.()
    assert counted(zone, guid) == 3
    Instance.activate_unit(zone, guid, object, :plain, 2)
    Process.sleep(1_500)
    assert counted(zone, guid) == 3
  end

  defp counted({world_id, instance_id}, guid) do
    state = :sys.get_state(Instance.via_tuple(world_id, instance_id))

    case state.player_info[guid].path.missions[@mission] do
      nil -> 0
      progress -> progress.objective_flags
    end
  end
end
