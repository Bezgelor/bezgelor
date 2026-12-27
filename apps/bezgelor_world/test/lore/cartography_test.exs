defmodule BezgelorWorld.Lore.CartographyTest do
  @moduledoc """
  An Explorer's cartography mission (PathMission type 16, ExploreZone) is the
  zone map of its `objectId` (a MapZone): it completes when that map is fully
  revealed, the moment the client's own tracker reaches 100% (its
  GetNumCompleted reads the revealed share of that map). Driven through a real
  zone instance and a real progress tracker, which holds the zone map.

  Northern Wilds (world zone 35, MapZone 1): Exile Explorer episode 9, whose
  cartography mission is 1254 (objectId 1).
  """
  use ExUnit.Case, async: false

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @character_id 4546
  @northern_wilds 35
  @northern_wilds_map 1
  @whitevale_map 2
  @cartography 1254
  @halon_ring 2047
  @halon_ring_subzone 2048
  @halon_ring_cartography 2414
  @position {4125.596, -686.9635, -5246.481}

  setup do
    world_id = 960_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    reset_stores()

    on_exit(fn ->
      Progress.stop(@character_id)
      InstanceSupervisor.stop_instance(world_id, 1)
      reset_stores()
    end)

    {:ok, zone: {world_id, 1}, world_id: world_id}
  end

  defp reset_stores do
    BezgelorWorld.Progress.MemoryStore.reset(@character_id)
    BezgelorWorld.Path.MemoryStore.reset(@character_id)
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # An Exile Explorer in Northern Wilds with a tracker; attached to the zone unless `attach: false`.
  defp join(zone, world_id, conn, opts \\ []) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Mapper",
      level: 3,
      position: @position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: @character_id,
      name: "Mapper",
      class: 1,
      race: 1,
      level: 3,
      total_xp: 0,
      faction_id: 167,
      active_path: 3,
      world_id: world_id,
      world_zone_id: @northern_wilds,
      title: 0
    }

    :ok = Instance.enter(zone, player, character, conn)
    {:ok, _} = Progress.start_tracker(conn, character)

    if Keyword.get(opts, :attach, true),
      do: Progress.attach_zone(@character_id, zone, player.guid)

    player.guid
  end

  # The next ServerPathMissionUpdate for `mission` (checked by the client's parser when it is here).
  defp await_mission(mission, timeout \\ 5_000) do
    assert_receive {:sent, :server_path_mission_update, data}, timeout

    if ClientOracle.available?(),
      do: assert(:ok = ClientOracle.accepts?(:server_path_mission_update, data))

    case mission_update(data) do
      %{id: ^mission} = update -> update
      _ -> await_mission(mission, timeout)
    end
  end

  defp mission_update(data) do
    r = PacketReader.new(data)
    {:ok, id, r} = PacketReader.read_bits(r, 15)
    {:ok, completed, _} = PacketReader.read_bits(r, 1)
    %{id: id, completed: completed == 1}
  end

  defp completed?(zone, mission \\ @cartography) do
    {:ok, %{missions: missions}} = Instance.path_admin(zone, @character_id, :state)
    match?(%{completed: true}, missions[mission])
  end

  test "revealing the whole zone map completes the episode's cartography mission", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    _guid = join(zone, world_id, conn)
    refute completed?(zone)

    assert :ok = Progress.command(@character_id, {:reveal_map, @northern_wilds_map})

    assert %{completed: true} = await_mission(@cartography)
    assert completed?(zone)
  end

  test "a map revealed before is credited when the player enters the zone", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    guid = join(zone, world_id, conn, attach: false)

    # The tracker doesn't know the zone yet: the map completes, the mission can't hear of it.
    assert :ok = Progress.command(@character_id, {:reveal_map, @northern_wilds_map})
    refute_receive {:sent, :server_path_mission_update, _}, 300
    refute completed?(zone)

    Progress.attach_zone(@character_id, zone, guid)
    Instance.zone_entered(zone, guid, @northern_wilds)

    assert %{completed: true} = await_mission(@cartography)
    assert completed?(zone)
  end

  test "another zone's map, fully revealed, leaves the mission open", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    _guid = join(zone, world_id, conn)

    # MapZone 2 (Whitevale) is the map of another episode's cartography (1266).
    assert :ok = Progress.command(@character_id, {:reveal_map, @whitevale_map})

    refute_receive {:sent, :server_path_mission_update, _}, 500
    refute completed?(zone)
  end

  test "entering the zone with the map not complete leaves the mission open", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    guid = join(zone, world_id, conn)

    Instance.zone_entered(zone, guid, @northern_wilds)

    refute_receive {:sent, :server_path_mission_update, _}, 500
    refute completed?(zone)
  end

  # What the connection does when its player enters a WorldZone: the report, then the episode.
  defp cross_into({world_id, instance_id}, guid, world_zone_id) do
    session = %{world_id: world_id, instance_id: instance_id, entity_guid: guid, character: nil}
    BezgelorProtocol.WorldZone.entered(%{session_data: session}, world_zone_id)
  end

  # Halon Ring (world zone 2047, MapZone 48) has no hex groups: its map can never be revealed.
  test "Halon Ring's cartography, whose map has nothing to reveal, completes in its subzone", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    guid = join(zone, world_id, conn)

    cross_into(zone, guid, @halon_ring)
    refute_receive {:sent, :server_path_mission_update, _}, 300

    cross_into(zone, guid, @halon_ring_subzone)
    assert %{completed: true} = await_mission(@halon_ring_cartography)
    assert completed?(zone, @halon_ring_cartography)
  end

  test "the subzone counts too when the player first enters Halon Ring there", %{
    zone: zone,
    world_id: world_id
  } do
    conn = fake_connection()
    guid = join(zone, world_id, conn)

    cross_into(zone, guid, @halon_ring_subzone)
    assert %{completed: true} = await_mission(@halon_ring_cartography)
    refute completed?(zone)
  end
end
