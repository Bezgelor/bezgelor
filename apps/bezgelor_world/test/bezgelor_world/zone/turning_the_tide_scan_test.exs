defmodule BezgelorWorld.Zone.TurningTheTideScanTest do
  @moduledoc """
  ANALYSIS: Turning the Tide (path mission 42, Scientist episode 28, Northern Wilds, Camp Icefury):
  "Hack the Dominion Turrets and the Secure Dominion Database". A Scan mission (type 2) whose scan
  data is PathScientistCreatureInfo 34; Jabbithole records the Inactive Dominion Turret (Creature2
  18680) as its target, captured seven times around Camp Icefury (NexusForever NorthernWilds.sql:
  NonPlayer, faction 219 "Friendly To All").

  Reports (#1003): the turrets cannot be targeted or scanned. Creature2 18680 has uiFlags 0x80. For
  such a unit the client's 0x14046c6a0 answers "inert" unless the unit's AnimState prerequisite passed
  or one of its path activations is set (the indices at 0x140c593f0: 2, 28-35, 89 ScientistScannable,
  90 ScientistRawScannable). For an inert creature 0x1403a2290 (read as the check whether a unit
  under the cursor can be picked; its callers are not traced) returns 0, and 0x1403ebcd0 gives no
  scan cursor. The Scientist activations come from the scan info the server sends
  (ServerPathScientistAddCreatureInfoToCreature; 0x140570c90 sets entry 89 at +0x321c when an open
  Scan mission names the info). So a turret can be targeted only once it is marked, and the scan
  counts only once it is the player's target. Before 5faa97614 (#1611) a turret that came into view
  after the summon was never marked; this test failed there (the marker never came).

  The path a player takes: summon the scanbot, walk into the camp, target a turret, scan.
  """
  use BezgelorWorld.ScriptCase

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Path.MemoryStore

  @moduletag :path_missions

  defmodule Spawner do
    @moduledoc false
    use BezgelorWorld.Script, name: "TurningTheTideSpawner"

    @impl true
    def on_signal({:spawn, creature_id, position}, _data, _ctx),
      do: [{:spawn, creature_id, position, %{tag: :test}}]

    def on_signal(_name, _data, _ctx), do: :ok
  end

  @northern_wilds 35
  @turning_the_tide 42
  @creature_info 34
  @inactive_turret 18_680
  # Captured spawn of 18680 (creature_spawns.json, spawn 542) and a spot beside it.
  @turret_place {4454.839, -717.8893, -5255.921}
  @camp {4452.0, -718.0, -5262.0}
  # Where the scanbot was summoned: outside view of the camp.
  @far_away {4157.0, -744.0, -5536.0}

  test "a turret that comes into view with the scanbot out is marked, and targeting it counts the scan" do
    id = 9_101_430
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    world_id = 961_000 + System.unique_integer([:positive])
    zone = start_zone(world_id: world_id, scripts: [{:map, [world_id], Spawner, nil}])
    {world, instance} = zone
    pid = GenServer.whereis(Instance.via_tuple(world, instance))

    guid =
      enter(zone, connection(),
        id: id,
        position: @far_away,
        character: [active_path: 2, world_zone_id: @northern_wilds]
      )

    _ = collect_packets(300)

    assert @inactive_turret in BezgelorWorld.Path.Scientist.targets(
             BezgelorData.Paths.mission(@turning_the_tide)
           )

    Instance.path_mission(zone, guid, {:request_scanbot, 1})
    _ = await_packet(:server_path_scientist_scanbot_state, 30_000)

    # The player walks into the camp, and the turret is created for the player's client there.
    :sys.replace_state(pid, fn state -> put_in(state.entities[guid].position, @camp) end)
    [%{id: spawner}] = for s <- script_list(zone), s.name == "TurningTheTideSpawner", do: s

    Instance.scripts(
      zone,
      {:trigger, spawner, :on_signal, [{:spawn, @inactive_turret, @turret_place}, nil]}
    )

    [turret | _] =
      eventually(fn -> creatures_of(zone, @inactive_turret, @turret_place, 5.0) end, 2_000)

    unit = turret.entity.guid

    assert await_marker(unit, 10_000) == @creature_info,
           "the turret was never marked as a scan target of Turning the Tide"

    Instance.set_target(zone, guid, unit)
    hold_scan(zone, guid)

    assert %{completed: false, flags: 20} = await_mission(@turning_the_tide, 60_000)
    assert MemoryStore.dump(id).missions[@turning_the_tide].objective_flags == 20
  end

  # ServerPathScientistAddCreatureInfoToCreature for `unit`: its PathScientistCreatureInfo id, or nil.
  defp await_marker(unit, timeout),
    do: marker_until(unit, System.monotonic_time(:millisecond) + timeout)

  defp marker_until(unit, deadline) do
    left = deadline - System.monotonic_time(:millisecond)

    receive do
      {:sent, :server_path_scientist_add_creature_info_to_creature, data, :ok} ->
        {:ok, id, r} = PacketReader.read_bits(PacketReader.new(data), 32)
        {:ok, info, _} = PacketReader.read_bits(r, 14)
        if id == unit, do: info, else: marker_until(unit, deadline)

      {:sent, _op, _data, _verdict} ->
        marker_until(unit, deadline)
    after
      max(left, 0) -> nil
    end
  end

  defp await_mission(mission, timeout) do
    data = await_packet(:server_path_mission_update, timeout)
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, r} = PacketReader.read_bits(r, 1)
    {:ok, flags, _} = PacketReader.read_bits(r, 32)

    if id == mission,
      do: %{completed: completed == 1, flags: flags},
      else: await_mission(mission, timeout)
  end
end
