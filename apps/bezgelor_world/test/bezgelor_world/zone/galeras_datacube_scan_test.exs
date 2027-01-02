defmodule BezgelorWorld.Zone.GalerasDatacubeScanTest do
  @moduledoc """
  A Scientist and a datacube of Galeras (Creature2 22154, Datacube 50, its captured spawn in Crosswind Fields).
  Player report 2688 (#2159): the scan (G, or the Scan button) does nothing on a datacube although it shows the
  Scientist icon.

  A datacube is used, not scanned. The client gives an unread one the "Datacube" activation (entry 38 of its
  activation table, set by 0x140479560), which is an ordinary use in reach, and for a Scientist also sets that
  entry's `bUsePlayerPath`: the Scientist icon on the same use. The scan is another activation
  ("ScientistScannable", entry 89), which a unit has only with scan info of a Scan, ScanChecklist, FieldStudy or
  SpecimenSurvey mission (0x140570c90), and none of those names a datacube there. "DATACUBE DECRYPTION: Galeras"
  (PathMission 2167, DatacubeDiscovery) counts the use.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @world 51
  @galeras 29
  @scientist 2
  @decryption 2167
  @datacube 22_154
  @place {5818.906, -875.8188, -2169.771}

  defp await_mission(mission, timeout) do
    receive do
      {:sent, :server_path_mission_update, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
        {:ok, _completed, r} = PacketReader.read_bits(r, 1)
        {:ok, flags, _} = PacketReader.read_bits(r, 32)
        if id == mission, do: flags, else: await_mission(mission, timeout)
    after
      timeout -> nil
    end
  end

  test "scanning it counts for nothing; using it counts for DATACUBE DECRYPTION: Galeras" do
    id = 9_101_159
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    instance = 840_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: @world, instance_id: instance)
    {x, y, z} = @place

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [active_path: @scientist, world_zone_id: @galeras, level: 23]
      )

    cube =
      eventually(fn -> zone |> creatures_of(@datacube, @place, 5.0) |> List.first() end, 10_000)

    assert cube, "no datacube at #{inspect(@place)}"

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
    Instance.set_target(zone, guid, cube.entity.guid)

    # What the client sends for the path action while the scanbot is out (0x015F).
    session = %{session_data: %{entity_guid: guid, world_id: @world, instance_id: instance}}
    handler = BezgelorWorld.Handler.PathMissionHandler.DismissScanbotPathAction
    assert {:ok, _} = handler.handle(<<0>>, session)

    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(@world, instance)))
    assert %{scan: nil} = state.path_hooks.scanbots[guid]
    assert await_mission(@decryption, 5_000) == nil

    Instance.activate_unit(zone, guid, cube.entity.guid, :plain)
    assert await_mission(@decryption, 30_000) == 1
  end
end
