defmodule BezgelorWorld.Zone.CrashedShipEscapeTest do
  @moduledoc """
  The end of "Blaze of Glory" aboard the crashed ships of Western Grimvault (`BezgelorWorld.Scripts.CrashedShipEscape`):
  the sealed exit does the escape step, and the Vacant Cryo Pod sets the player down outside, where they see the ship
  blow up.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.CrashedShipEscape, as: Scene
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.CrashedShipEscape

  @cryomere 2751
  @viewer %{guid: 0x2000_0042, position: {804.7, -1044.6, -4141.8}, faction: 167, race: 1}

  # {quest, scene, faction, race, a place far from the exit, one near it, one by the entrance outside, the landing}
  @ships [
    {8099, Scene.Widowmaker, 167, 1, {1906.0, -1535.3, -4100.0}, {2026.0, -1530.8, -4267.0},
     {804.7, -1044.6, -4141.8}, {909.2, -1021.1, -4145.9}},
    {7685, Scene.FistOfAzrion, 166, 1, {1406.0, -1535.3, -4100.0}, {1526.0, -1530.8, -4267.0},
     {691.1, -1009.3, -4120.0}, {587.0, -1037.1, -3993.6}}
  ]

  # The map script and the two that watch the exit consoles.
  @scripts [
    {:map, 1061, CrashedShipEscape, nil},
    {:creature, 46_792, CrashedShipEscape.ExitConsole, nil},
    {:creature, 38_467, CrashedShipEscape.ExitConsole, nil}
  ]

  setup do
    id = 74_900 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "the script owns the escape steps" do
    assert {CrashedShipEscape, nil} in Registry.lookup(:map, 1061)
    for objective <- [14_346, 14_629], do: assert(Registry.owned_objective?(objective))
  end

  for {quest, scene, faction, race, far, near, outside, landing} <- @ships do
    @quest quest
    @scene scene
    @faction faction
    @race race
    @far far
    @near near
    @entrance outside
    @landing landing

    test "#{quest}: the exit console does the escape step", %{id: id} do
      save(id, @quest, [1, 0, 0])
      {zone, guid} = aboard(id, @faction, @race, @far)
      Instance.player_moved(zone, guid, @near, nil)
      assert eventually(fn -> match?([1, 1 | _], quest(id, @quest).objectives) end, 10_000)
    end

    test "#{quest}: before the system is set the exit console does nothing", %{id: id} do
      save(id, @quest, [0, 0, 0])
      {zone, guid} = aboard(id, @faction, @race, @far)
      Instance.player_moved(zone, guid, @near, nil)
      Process.sleep(1_500)
      assert [0, 0 | _] = quest(id, @quest).objectives
    end

    test "#{quest}: standing at the entrance outside does not do the escape step", %{id: id} do
      save(id, @quest, [1, 0, 0])
      {zone, guid} = aboard(id, @faction, @race, @entrance)
      Instance.player_moved(zone, guid, @entrance, nil)
      Process.sleep(1_000)
      assert [1, 0 | _] = quest(id, @quest).objectives
    end

    test "#{quest}: the pod sets the player down outside, and the scene plays there", %{id: id} do
      save(id, @quest, [1, 1, 0])
      {zone, guid} = aboard(id, @faction, @race, @near)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})

      assert_receive {:teleport_to, location}, 5_000
      assert location.world_id == 1061
      assert distance(location.position, @landing) < 0.5
      refute_packet(:server_cinematic_notify, 500)

      Instance.player_relocated(zone, guid, location.position, nil)
      Instance.zone_entered(zone, guid, @cryomere)
      await_packet(:server_cinematic_notify, 5_000)
      await_packet(:server_cinematic_complete)

      # Not a second time.
      Instance.zone_entered(zone, guid, @cryomere)
      refute_packet(:server_cinematic_notify, 9_000)
    end

    test "#{quest}: a rider is off the mount before the pod moves them", %{id: id} do
      save(id, @quest, [1, 1, 0])
      {{world, instance} = zone, guid} = aboard(id, @faction, @race, @near)
      # (Mounted, the move is a full change of world, which would end the scene's wait.)
      mount = %{guid: 0x4000_0001, owner: guid, creature_id: 5, spell4_id: 0, vehicle_id: 411, item_display_id: 0, display_info: 0,
        position: @near, rotation: {0.0, 0.0, 0.0}, faction: @faction}
      :sys.replace_state(Instance.via_tuple(world, instance), &put_in(&1.player_info[guid][:mount], mount))

      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})

      first =
        receive do
          {:control_unit, nil} -> :dismounted
          {:teleport_to, _} -> :moved
        after
          5_000 -> :nothing
        end

      assert first == :dismounted
      assert_receive {:teleport_to, _}, 5_000
    end

    test "#{quest}: a move that enters no zone brings the scene all the same", %{id: id} do
      save(id, @quest, [1, 1, 0])
      {zone, guid} = aboard(id, @faction, @race, @near)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      assert_receive {:teleport_to, _}, 5_000
      await_packet(:server_cinematic_notify, 12_000)
    end

    test "#{quest}: a player who leaves the world at once gets no scene when they are back", %{id: id} do
      save(id, @quest, [1, 1, 0])
      {zone, guid} = aboard(id, @faction, @race, @near)
      {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
      assert_receive {:teleport_to, _}, 5_000
      Instance.leave(zone, guid)

      ^guid = enter(zone, connection(), id: id, position: @entrance, character: [level: 48, faction_id: @faction, race: @race])
      Instance.zone_entered(zone, guid, @cryomere)
      refute_packet(:server_cinematic_notify, 9_000)
    end

    test "#{quest}: the scene's camera path is the client's, and its actors exist" do
      packets = Cinematic.packets(@scene.build(@viewer), @viewer)

      assert [%World.ServerCinematicCameraSpline{spline_id: spline, speed: 1.0}] =
               for(%World.ServerCinematicCameraSpline{} = c <- packets, do: c)

      assert spline == %{8099 => 19_811, 7685 => 12_652}[@quest]

      actors = for %World.ServerCinematicActorAdd{} = a <- packets, do: a
      assert length(actors) == 4
      for a <- actors, do: assert({:ok, _} = Store.get_creature_full(a.creature2_id))
    end
  end

  test "every effect starts within the scene, and the pod shows as its dust does" do
    packets = Cinematic.packets(Scene.Widowmaker.build(@viewer), @viewer)
    effects = for %World.ServerCinematicVisualEffectAdd{} = e <- packets, do: e
    assert length(effects) == length(Scene.flashes()) + 2
    assert Enum.all?(effects, &(&1.delay >= 0 and &1.delay < Scene.duration_ms()))

    [pod] = for %World.ServerCinematicActorAdd{creature2_id: 50_725} = a <- packets, do: a.unit_id
    dust = for %{unit_id: ^pod, delay: at} <- effects, uniq: true, do: at
    assert dust == [Scene.pod_lands_ms()]

    shown =
      for %World.ServerCinematicActorVisibility{unit_id: ^pod, hide: false, delay: at} <- packets,
          do: at

    assert shown == dust
  end

  test "7685: Nerissa Artan and Ringo Hax are gone from the exit once the system is set", %{id: id} do
    save(id, 7685, [0, 0, 0])
    {zone, guid} = aboard(id, 166, 1, {1500.0, -1530.0, -4262.0})
    at = {1532.0, -1530.3, -4271.7}
    people = for who <- [38_380, 39_804], unit <- creatures_of(zone, who, at, 5.0), do: unit.entity.guid
    assert length(people) == 2
    gone? = fn -> Enum.all?(people, &MapSet.member?(Instance.hidden_units(zone, guid), &1)) end
    refute gone?.()
    fire = fn -> creatures_of(zone, 42_017, {1520.0, -1530.3, -4285.0}, 3.0) end
    assert fire.() == []

    {:ok, _} = Instance.quest_command(zone, guid, {:step, 7685, 1})
    assert eventually(gone?, 5_000)
    assert [%{spawn_def: %{only_for: ^guid}}] = eventually(fn -> fire.() != [] && fire.() end, 5_000)
    Instance.quest_abandon(zone, guid, 7685)
    assert eventually(fn -> fire.() == [] end, 5_000)
    assert eventually(fn -> not Enum.any?(people, &MapSet.member?(Instance.hidden_units(zone, guid), &1)) end, 5_000)
  end

  defp aboard(id, faction, race, at) do
    zone =
      start_zone(world_id: 1061, instance_id: 865_000 + System.unique_integer([:positive]), scripts: @scripts)

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: 48, faction_id: faction, race: race],
        health: 1_000_000
      )

    collect_packets(300)
    {zone, guid}
  end

  defp save(id, quest, objectives) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: 1,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)
end
