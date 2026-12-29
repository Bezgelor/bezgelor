defmodule BezgelorWorld.Zone.NurseryTowerTest do
  @moduledoc """
  Issue 1200 ("Scorched Wings", 9229, Blighthaven): the doors to the teleporter room do not open, and nothing
  leads on to Scorchwing's Landing.

  The Nursery Tower's Eldan Door (Creature2 54035, prop 3524396) was never spawned, so the client kept the
  map's shut prop. The teleporter behind it (WorldLocation2 45553) and its twin in Scorchwing's Landing (45554)
  are teleporter pods of the client's map with no unit on them, and moved nobody.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World.ServerEntityCreate
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Scripts.{NurseryTowerDoor, Scorchwing, WorldBoss}
  alias BezgelorWorld.Zone.Instance

  @quest 9229
  @door 54_035
  @door_at {2319.313, -918.2028, -6385.148}
  @outside {2323.2, -918.3, -6382.9}
  @tower_pod 45_553
  @cave_pod 45_554
  @scorchwing 53_918

  setup do
    id = 74_000 + System.unique_integer([:positive])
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

  defp accept(id, objectives \\ [0, 0]),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp blighthaven(opts \\ []) do
    start_zone(
      [world_id: 1061, instance_id: 850_000 + System.unique_integer([:positive])] ++ opts
    )
  end

  defp arrive(zone, id, position) do
    guid =
      enter(zone, connection(),
        id: id,
        position: position,
        character: [level: 50],
        health: 1_000_000
      )

    collect_packets(200)
    guid
  end

  # The player walks the straight line `from` -> `to` in steps of about 3 m.
  defp walk(zone, guid, {x1, y1, z1} = from, {x2, y2, z2} = to) do
    steps = max(ceil(distance(from, to) / 3), 1)

    for i <- 0..steps, f = i / steps do
      Instance.player_moved(
        zone,
        guid,
        {x1 + (x2 - x1) * f, y1 + (y2 - y1) * f, z1 + (z2 - z1) * f},
        nil
      )

      _ = Instance.info(zone)
    end
  end

  defp open?(zone, door), do: Instance.get_creature(zone, door)[:door_open] == true

  test "the tower's door stands shut on its prop, opens when it is used, and shuts again", %{
    id: id
  } do
    zone = blighthaven(scripts: [{:creature, [@door], NurseryTowerDoor, nil}])
    guid = arrive(zone, id, @outside)

    assert [%{entity: %{guid: door}} = unit] = creatures_of(zone, @door, @door_at, 1.0)
    create = ServerEntityCreate.from_creature(unit)
    assert create.entity_type == ServerEntityCreate.door_type()
    assert create.active_prop_id == 3_524_396
    refute open?(zone, door)

    Instance.activate_unit(zone, guid, door)
    assert eventually(fn -> open?(zone, door) end, 6_000)

    # A timer of an earlier use finds a newer one and does nothing.
    trigger(zone, "NurseryTowerDoor", :on_timer, [:close, 0])
    Process.sleep(200)
    assert open?(zone, door)

    trigger(zone, "NurseryTowerDoor", :on_timer, [:close, 1])
    assert eventually(fn -> not open?(zone, door) end, 3_000)
    assert NurseryTowerDoor.open_ms() == 600_000
    assert {NurseryTowerDoor, nil} in Registry.lookup(:creature, @door)
  end

  test "walking from the door onto the tower's pod does the step and leads to Scorchwing's Landing",
       %{id: id} do
    accept(id)
    zone = blighthaven()
    guid = arrive(zone, id, @door_at)
    walk(zone, guid, @door_at, marker(@tower_pod))

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(@cave_pod)) < 0.5
    assert get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [1, 0]
  end

  test "the pod in the cave leads back to the tower, for anyone", %{id: id} do
    {x, y, z} = pod = marker(@cave_pod)
    zone = blighthaven()
    start = {x - 12.0, y - 2.0, z - 14.0}
    guid = arrive(zone, id, start)
    walk(zone, guid, start, {x, y, z})

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == 1061
    assert distance(location.position, marker(@tower_pod)) < 0.5
    assert distance(location.position, pod) > 300
  end

  test "a player who has just landed on a pod is not sent back", %{id: id} do
    {x, y, z} = marker(@cave_pod)
    zone = blighthaven()
    guid = arrive(zone, id, {x, y, z})
    walk(zone, guid, {x, y, z}, {x + 2.0, y, z})
    refute_receive {:teleport_to, _}, 1_500
  end

  test "Scorchwing's defeat finishes the quest", %{id: id} do
    accept(id, [1, 0])
    boss = Map.fetch!(Registry.world_bosses(), "scorchwing")
    encounter = %{boss.encounter | abilities: []}
    boss = %{boss | arrival_ms: 200, encounter: encounter}

    zone =
      blighthaven(
        scripts: [
          {:map, :all, WorldBoss, boss},
          {:creature, [@scorchwing], Scorchwing, encounter}
        ]
      )

    {x, y, z} = boss.position
    guid = arrive(zone, id, {x + 6.0, y, z})
    :ok = trigger(zone, "WorldBoss(scorchwing)", :on_signal, [:summon, nil])

    assert eventually(fn -> creatures_of(zone, @scorchwing, boss.position) != [] end, 5_000)
    [wing] = creatures_of(zone, @scorchwing, boss.position)
    {:ok, :killed, _} = damage(zone, wing.entity.guid, guid, 2_000_000_000)

    assert eventually(
             fn -> get_in(MemoryStore.dump(id), [:quests, @quest, :objectives]) == [1, 1] end,
             5_000
           )
  end
end
