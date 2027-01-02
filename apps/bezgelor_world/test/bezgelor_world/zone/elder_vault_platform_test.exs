defmodule BezgelorWorld.Zone.ElderVaultPlatformTest do
  @moduledoc """
  "SURVEILLANCE: Hacking the Grid" (Explorer Vista 1340, Levian Bay, The Elder Vault, world 1387), player report
  2515: using the Platform Control Panel (Creature2 48259) brought no platform, so the vista on the upper floor
  (WorldLocation2 20055, about 21 m above the panel) could not be reached.

  The panel's activate spell (Spell4 46659) is an Activate, two SetBusy rows and a RavelSignal: nothing in it
  brings a platform; retail's server did. The platform is Creature2 48235 ("Eldan Platform - ... m1340 - Explorer
  Vista"), a Platform unit no capture has, and its path is the client's Spline2 14767 (world 1387), which starts on
  the floor beside the panel and ends on the upper floor. It is a lift of `Zone.Lifts` that the panel sends.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Paths, as: PathData
  alias BezgelorData.Store
  alias BezgelorWorld.Path.{Explorer, MemoryStore, Missions}
  alias BezgelorWorld.Scripts.ElderVaultDoor
  alias BezgelorWorld.Zone.{Creatures, Instance, Lifts}

  @world 1387
  @panel 48_259
  @platform 48_235
  @spline 14_767
  @activate_spell 46_659
  # The capture of the panel, and the vista mission's place (WorldLocation2 20055).
  @panel_at {-2746.737, -1330.5, -6122.9}
  @vista 20_055
  @mission 1340
  # "Star-Comm Station Door - Levian Bay - Act 2 - m1340 - Explorer Vista": captured as a Door (entity type 4) on the
  # map prop 2675 of the layout STR_Exolab_010 (placement word 0x00112FD0, dressing 2), whose model is
  # PRP_Door_IrisEldanMicro_000.m3 at the capture's place (read from the client's layout .2.dgn).
  @door 48_216
  @door_prop 2675 * 4_294_967_296 + 0x00112FD0

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)

  defp node_position(n), do: {n.position0, n.position1, n.position2}

  describe "what the client data says" do
    test "the panel's activate spell brings no platform: Activate, SetBusy, SetBusy, RavelSignal" do
      {:ok, panel} = BezgelorData.get_creature(@panel)
      assert panel.description =~ "Platform Control Panel"
      assert panel.description =~ "m1340"

      types = for e <- Store.get_spell4_effects(@activate_spell), do: Map.get(e, :effectType)
      assert types == [0x07, 0x6B, 0x6B, 0x51]
    end

    test "the platform is a Platform unit of the same mission, and no capture has it" do
      {:ok, platform} = BezgelorData.get_creature(@platform)
      assert platform.description =~ "Eldan Platform"
      assert platform.description =~ "m1340"
      assert Map.get(platform, :creation_type) == 11

      {:ok, zone} = Store.get_creature_spawns(@world)

      captured =
        for k <- [:creature_spawns, :object_spawns],
            s <- Map.get(zone, k, []),
            s.creature_id == @platform,
            do: s

      assert captured == []
    end

    test "spline 14767 runs from the floor beside the panel to the upper floor by the vista" do
      assert {:ok, spline} = Store.get_spline(@spline)
      assert spline.world_id == @world

      first = spline.nodes |> hd() |> node_position()
      last = spline.nodes |> List.last() |> node_position()

      assert dist(first, @panel_at) < 12.0
      assert elem(last, 1) - elem(first, 1) > 19.0

      {:ok, vista} = Store.get_world_location(@vista)
      vista_at = {vista.position0, vista.position1, vista.position2}
      assert abs(elem(last, 1) - elem(vista_at, 1)) < 2.0
    end
  end

  describe "the zone" do
    test "the world's spawn definitions carry the platform as a lift on spline 14767 that the panel sends" do
      {:ok, defs, designed} = Creatures.world_spawn_defs(@world)
      assert [lift_def] = for(d <- defs, d.creature_id == @platform, do: d)
      assert lift_def in designed
      assert lift_def.entity_type == 11
      assert lift_def.lift["spline"] == @spline
      assert @panel in lift_def.lift["controls"]
    end

    test "using the panel sends the platform up" do
      zone =
        start_zone(world_id: @world, instance_id: 860_000 + System.unique_integer([:positive]))

      # At the panel, out of the platform's reach: only the panel can send it.
      guid =
        enter(zone, connection(),
          position: {-2744.0, -1330.5, -6121.5},
          character: [level: 5, faction_id: 166],
          health: 100_000
        )

      collect_packets(200)

      assert [%{entity: %{guid: panel}}] = creatures_of(zone, @panel, @panel_at, 3.0)

      lift = fn ->
        zone
        |> state()
        |> Lifts.lifts()
        |> Map.values()
        |> Enum.find(&(&1.creature_id == @platform))
      end

      assert %{at: :bottom, moving: nil} = lift.()

      Instance.activate_unit(zone, guid, panel)

      assert eventually(fn -> match?(%{moving: %{to: :top}}, lift.()) end, 8_000)
    end
  end

  describe "the way from the top of the ride to the vista" do
    defp top_of_ride do
      {:ok, spline} = Store.get_spline(@spline)
      spline.nodes |> List.last() |> node_position()
    end

    defp captured_door do
      {:ok, zone} = Store.get_creature_spawns(@world)
      [door] = for s <- Map.get(zone, :object_spawns, []), s.creature_id == @door, do: s
      door
    end

    test "the mission's door is captured on its map prop, on the line from the top of the ride to the vista" do
      door = captured_door()
      assert door.entity_type == 4
      assert door.active_prop_id == @door_prop

      [dx, dy, dz] = door.position
      {tx, ty, tz} = top_of_ride()
      {:ok, vista} = Store.get_world_location(@vista)

      # The three stand on one line (x -2712), the door halfway, at the floor's height.
      assert abs(dx - tx) < 0.5 and abs(dx - vista.position0) < 0.5
      assert (tz - dz) * (dz - vista.position2) > 0
      assert abs(dy - ty) < 2.5
    end

    test "the zone spawns the door on its map prop, shut" do
      {:ok, defs, _designed} = Creatures.world_spawn_defs(@world)
      assert [door_def] = for(d <- defs, d.creature_id == @door, do: d)
      assert door_def.entity_type == 4
      assert door_def.active_prop_id == @door_prop

      {zone, _guid} = vault(at_panel())
      door = unit(zone, @door, door_at())
      refute open?(zone, door)
    end

    test "using the panel opens the door; it shuts when its timer fires" do
      {zone, guid} = vault(at_panel())
      door = unit(zone, @door, door_at())
      hold_timers(zone, script(zone, "ElderVaultDoor").id)

      Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at))
      assert eventually(fn -> open?(zone, door) end, 8_000)

      trigger(zone, "ElderVaultDoor", :on_timer, [:close, 1])
      assert eventually(fn -> not open?(zone, door) end, 3_000)
    end

    test "the door's script is bound to Levian Bay and keeps the door open 60 s from the last use" do
      assert {ElderVaultDoor, nil} in BezgelorWorld.Script.Registry.lookup(:map, @world)

      near_door =
        for {module, _} <- BezgelorWorld.Script.Registry.lookup(:creature, @door), do: module

      assert ElderVaultDoor.Near in near_door and ElderVaultDoor.Doorway in near_door
      assert ElderVaultDoor.open_ms() == 60_000
    end

    test "a player who rode to the top and passes the open door gets the vista's credit" do
      id = 9_133_400 + rem(System.unique_integer([:positive]), 1000)
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      {zone, guid} =
        vault(at_panel(), id: id, character: [active_path: 3, world_zone_id: 1304])

      Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at))
      door = unit(zone, @door, door_at())
      assert eventually(fn -> open?(zone, door) end, 8_000)

      # Off the platform at the top: not there yet.
      Instance.player_moved(zone, guid, top_of_ride(), nil)
      Process.sleep(300)
      refute vista_done?(id)

      # Through the door to the vista.
      {:ok, vista} = Store.get_world_location(@vista)
      Instance.player_moved(zone, guid, {vista.position0, vista.position1, vista.position2}, nil)
      assert eventually(fn -> vista_done?(id) end, 8_000)
    end

    test "the vista counts past the door, not at the top of the ride nor in the doorway on its side" do
      row = PathData.mission(@mission)
      progress = Missions.new(row)
      {:ok, vista} = Store.get_world_location(@vista)
      at_vista = {vista.position0, vista.position1, vista.position2}
      [dx, dy, dz] = captured_door().position

      assert [{0, %{world: @world}}] = Explorer.nodes(row)
      assert Explorer.reached(row, progress, at_vista) == [0]
      assert Explorer.reached(row, progress, top_of_ride()) == []
      # A step short of the door on the ride's side.
      assert Explorer.reached(row, progress, {dx, dy + 2.0, dz + 0.5}) == []
    end
  end

  describe "the lab's side of the door (a retail video of 2014: it opens from inside, and the achievement comes)" do
    @secret 3_507

    # On the doorway's floor, `dz` m from the door: below 0 in the lab, above 0 towards the platform.
    defp by_door(dz) do
      {x, y, z} = door_at()
      {x, y + ElderVaultDoor.floor_height(), z + dz}
    end

    defp awards(zone), do: for({_, {:award, guid, @secret}} <- actions(zone), do: guid)

    test "achievement 3507 is the locked lab's, and its type is one only a script can award" do
      {:ok, row} = Store.get_achievement(@secret)
      assert row.worldZoneId == 1304
      assert {:script, _} = BezgelorData.AchievementTypes.status(row.achievementTypeId)
    end

    test "a player who walks up from inside opens it, and gets the achievement in the doorway, not before" do
      {zone, guid} = vault(by_door(-20.0))
      door = unit(zone, @door, door_at())
      Process.sleep(600)
      refute open?(zone, door)

      Instance.player_moved(zone, guid, by_door(-6.0), nil)
      assert eventually(fn -> open?(zone, door) end, 3_000)
      assert awards(zone) == []

      Instance.player_moved(zone, guid, by_door(0.0), nil)
      assert eventually(fn -> awards(zone) == [guid] end, 3_000)
      assert script_errors(zone) == []
    end

    test "from the platform's side it stays shut without the panel, and a shut door gives nothing" do
      {zone, guid} = vault(by_door(20.0))
      door = unit(zone, @door, door_at())

      Instance.player_moved(zone, guid, by_door(1.5), nil)
      Process.sleep(1_000)
      refute open?(zone, door)
      assert awards(zone) == []
    end

    test "a player who came by the platform gets the achievement going in through the open door" do
      {zone, guid} = vault(at_panel())
      Instance.activate_unit(zone, guid, unit(zone, @panel, @panel_at))
      assert eventually(fn -> open?(zone, unit(zone, @door, door_at())) end, 8_000)

      Instance.player_moved(zone, guid, by_door(0.5), nil)
      assert eventually(fn -> awards(zone) == [guid] end, 3_000)
    end

    test "it does not shut on a player who waits by it inside, and shuts once they have gone" do
      {zone, guid} = vault(by_door(-20.0))
      door = unit(zone, @door, door_at())
      hold_timers(zone, script(zone, "ElderVaultDoor").id)

      Instance.player_moved(zone, guid, by_door(-6.0), nil)
      assert eventually(fn -> open?(zone, door) end, 3_000)

      trigger(zone, "ElderVaultDoor", :on_timer, [:close, 1])
      Process.sleep(500)
      assert open?(zone, door)

      Instance.player_moved(zone, guid, by_door(-20.0), nil)
      trigger(zone, "ElderVaultDoor", :on_timer, [:close, 1])
      assert eventually(fn -> not open?(zone, door) end, 3_000)
    end
  end

  defp at_panel, do: {-2744.0, -1330.5, -6121.5}

  defp door_at do
    [x, y, z] = captured_door().position
    {x, y, z}
  end

  defp vault(position, opts \\ []) do
    zone =
      start_zone(
        world_id: @world,
        instance_id: 860_000 + System.unique_integer([:positive]),
        scripts: [
          {:map, :all, ElderVaultDoor, nil},
          {:creature, [@door], ElderVaultDoor.Near, nil},
          {:creature, [@door], ElderVaultDoor.Doorway, nil}
        ]
      )

    guid =
      enter(
        zone,
        connection(),
        [
          position: position,
          character: [level: 5, faction_id: 166] ++ Keyword.get(opts, :character, []),
          health: 100_000
        ] ++ Keyword.take(opts, [:id])
      )

    collect_packets(200)
    {zone, guid}
  end

  defp unit(zone, creature_id, at) do
    assert [%{entity: %{guid: guid}}] = creatures_of(zone, creature_id, at, 3.0)
    guid
  end

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  defp vista_done?(id) do
    case MemoryStore.dump(id).missions[@mission] do
      %{completed: true} -> true
      _ -> false
    end
  end

  defp state({world_id, instance_id}),
    do: :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
end
