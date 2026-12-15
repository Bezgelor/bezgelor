defmodule BezgelorWorld.Zone.OsiricTotemScansTest do
  @moduledoc """
  "ANALYSIS: Totems of Osiric" (PathMission 3159, Scan, PathScientistCreatureInfo 716), Exile Scientist
  episode 50, Galeras (world 51, WorldZone 29). Player report 2745 (#2276): no totems at the mission.

  The mission wants the Osiric Totem (Creature2 53082 "Osiric Totem - Galeras - Scientist - Raw Scan"). The
  captured world data places 23 of them, some in each of the mission's four areas (WorldLocation2 41779 to
  41782). The report was filed outside them, about 120 units below the nearest and 214 from it.

  The totem has uiFlags 0xAF: like the Celestion totems (#1016) the client's mouse pick skips it until
  ServerPathScientistUnitScanParameters says it is scannable, so it must be told that to be scanned.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  @world 51
  @galeras 29
  @scientist 2
  @mission 3159
  @info 716
  @totem 53_082

  # WorldLocation2 41779 to 41782, the mission's areas: centre and radius.
  @areas [
    {{6607.1, -741.44, -2490.28}, 137.31},
    {{6602.59, -769.75, -2726.96}, 155.47},
    {{6682.45, -836.07, -2869.57}, 159.19},
    {{6291.45, -866.9, -3079.64}, 153.28}
  ]

  # Five captured totems of the last area.
  @places [
    {6311.292, -865.209, -3062.2},
    {6280.94, -868.4004, -3023.918},
    {6339.737, -845.2725, -3020.208},
    {6355.012, -839.9637, -3109.501},
    {6321.353, -836.2414, -3110.25}
  ]

  defp galeras,
    do: start_zone(world_id: @world, instance_id: 830_000 + System.unique_integer([:positive]))

  defp totem_at(zone, place) do
    totem =
      eventually(fn -> zone |> creatures_of(@totem, place, 5.0) |> List.first() end, 10_000)

    assert totem, "no Osiric Totem at #{inspect(place)}"
    totem.entity.guid
  end

  # The next ServerPathScientistUnitScanParameters for `unit`: is it scannable? nil when none comes.
  defp await_scannable(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_unit_scan_parameters, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, _flags, r} = PacketReader.read_bits(r, 32)
        {:ok, scannable, _} = PacketReader.read_bits(r, 1)
        if id == unit, do: scannable == 1, else: await_scannable(unit, timeout)
    after
      timeout -> nil
    end
  end

  defp await_marker(unit, timeout) do
    receive do
      {:sent, :server_path_scientist_add_creature_info_to_creature, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, info, _} = PacketReader.read_bits(r, 14)
        if id == unit, do: info, else: await_marker(unit, timeout)
    after
      timeout -> nil
    end
  end

  defp await_mission(timeout) do
    r = PacketReader.new(await_packet(:server_path_mission_update, timeout))
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)
    if id == @mission, do: {completed == 1, flags}, else: await_mission(timeout)
  end

  defp scientist(zone, id) do
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    guid =
      enter(zone, connection(),
        id: id,
        position: hd(@places),
        character: [active_path: @scientist, world_zone_id: @galeras, level: 26]
      )

    _ = collect_packets(300)
    guid
  end

  test "Osiric Totems stand in each of the mission's four areas" do
    zone = galeras()

    for {centre, radius} <- @areas do
      found =
        eventually(
          fn ->
            case creatures_of(zone, @totem, centre, radius) do
              [] -> nil
              totems -> totems
            end
          end,
          10_000
        )

      assert found, "no Osiric Totem within #{radius} units of #{inspect(centre)}"
    end
  end

  test "an Osiric Totem is marked and made scannable when the scanbot is out" do
    zone = galeras()
    guid = scientist(zone, 9_101_276)
    totem = totem_at(zone, hd(@places))

    Instance.path_mission(zone, guid, {:request_scanbot, 1})

    assert await_marker(totem, 30_000) == @info
    assert await_scannable(totem, 5_000) == true, "the client cannot select the totem"
  end

  @tag timeout: 300_000
  test "five scans complete the mission" do
    zone = galeras()
    guid = scientist(zone, 9_101_277)
    Instance.path_mission(zone, guid, {:request_scanbot, 1})

    progress =
      for {x, y, z} = place <- @places do
        totem = totem_at(zone, place)
        Instance.player_moved(zone, guid, {x + 3.0, y, z}, nil)
        Instance.set_target(zone, guid, totem)
        await_mission(60_000)
      end

    assert [{false, 20}, {false, 40}, {false, 60}, {false, 80}, {true, _}] = progress
  end
end
