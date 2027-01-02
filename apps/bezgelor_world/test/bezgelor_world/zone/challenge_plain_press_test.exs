defmodule BezgelorWorld.Zone.ChallengePlainPressTest do
  @moduledoc """
  "Record Time" (315, issue #982, reports 887, 1620, 1664): its reward pane (5336) holds the Data
  Beacon (33085) alone, a CollectableUnit (creation type 8) with no activate spell, activation prompt
  or datacube, so the server counted neither a press nor a run into one. A press also starts the
  unlocked challenge, as on retail.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Zone.Instance

  @record_time 315
  @beacon 33_085
  # Among the captured beacons in Feraplain Park (world 22).
  @park {-4852.2, -901.4, -1259.6}

  setup do
    zone = start_zone(world_id: 22, instance_id: 849_000 + System.unique_integer([:positive]))
    [beacon | _] = creatures_of(zone, @beacon, @park, 10.0)
    {:ok, zone: zone, beacon: beacon}
  end

  defp join(zone, position, start? \\ true, id \\ nil) do
    guid =
      enter(zone, connection(),
        id: id || 78_000 + System.unique_integer([:positive]),
        position: position,
        character: [level: 12, faction_id: 166]
      )

    assert activity(zone, {:challenge, guid, :unlock, @record_time, 1}) == :ok

    if start?,
      do: assert(activity(zone, {:challenge, guid, :activate, @record_time, 1}) == :ok)

    guid
  end

  defp count(zone, guid) do
    case activity(zone, {:player_challenges, guid}).challenges.active[@record_time] do
      %{count: n} -> n
      nil -> nil
    end
  end

  # 15 m from the beacon: out of its reach, and a step short enough to count as movement.
  defp beside(beacon) do
    {x, y, z} = beacon.entity.position
    {x, y, z - 15.0}
  end

  test "pressing a Data Beacon counts for Record Time, once", %{zone: zone, beacon: beacon} do
    guid = join(zone, beside(beacon))

    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1, "pressing the beacon did not count"

    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1
  end

  # ("Collect" sends ClientLootItem naming the unit: `ObjectiveRules.collected_unit?/1`)
  test "the client's Collect at a Data Beacon counts for Record Time, once", %{zone: zone, beacon: beacon} do
    guid = join(zone, beside(beacon))

    for _ <- 1..2 do
      Instance.loot(zone, guid, {:loot_item, beacon.entity.guid})
      _ = Instance.info(zone)
      assert count(zone, guid) == 1, "the client's Collect did not count"
    end
  end

  test "running into a Data Beacon counts for Record Time, once", %{zone: zone, beacon: beacon} do
    far = beside(beacon)
    guid = join(zone, far)

    Instance.player_moved(zone, guid, far, nil)
    _ = Instance.info(zone)
    assert count(zone, guid) == 0

    Instance.player_moved(zone, guid, beacon.entity.position, nil)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1, "running into the beacon did not count"

    Instance.player_moved(zone, guid, far, nil)
    Instance.player_moved(zone, guid, beacon.entity.position, nil)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1
  end

  # (GitHub #4499; the consoles of Temple Consolation Prize in a recording: `PlayerChallenges.give_units_back/4`.)
  test "a beacon used in a run that ends without a medal is back for the next, one of a run with a medal is not", %{
    zone: zone,
    beacon: beacon
  } do
    guid = join(zone, beside(beacon))
    use_beacon = fn -> Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0) end
    hidden? = fn -> MapSet.member?(Instance.hidden_units(zone, guid), beacon.entity.guid) end
    use_beacon.()
    assert eventually(hidden?, 2_000)

    assert activity(zone, {:challenge, guid, :abandon, @record_time, 1}) == :ok
    assert eventually(fn -> not hidden?.() end, 2_000), "the beacon did not come back"
    assert activity(zone, {:challenge, guid, :activate, @record_time, 1}) == :ok
    use_beacon.()
    _ = Instance.info(zone)
    assert count(zone, guid) == 1

    assert activity(zone, {:challenge, guid, :advance, @record_time, 50}) == :ok
    assert count(zone, guid) == nil
    Process.sleep(500)
    assert hidden?.()
  end

  test "who leaves the zone in a run finds its beacon again in the next one", %{zone: zone, beacon: beacon} do
    id = 78_000 + System.unique_integer([:positive])

    for _ <- 1..2 do
      guid = join(zone, beside(beacon), true, id)
      Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0)
      _ = Instance.info(zone)
      assert count(zone, guid) == 1
      assert {:ok, _} = Instance.leave(zone, guid)
    end
  end

  # The retail recording (FlamingGnats, 2018-10-19, 19:50-19:51): the first beacon pressed brings up
  # Record Time with its full timer and 1/5.
  test "pressing a beacon starts an unlocked Record Time, and the press counts", %{
    zone: zone,
    beacon: beacon
  } do
    guid = join(zone, beside(beacon), false)
    assert count(zone, guid) == nil

    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1, "the press did not start Record Time"

    # The press is the run's: the beacon is spent for it, as for a run already going (it leaves
    # the player's view, and a second press counts nothing).
    assert MapSet.member?(Instance.hidden_units(zone, guid), beacon.entity.guid)
    Instance.activate_unit(zone, guid, beacon.entity.guid, :plain, 0)
    _ = Instance.info(zone)
    assert count(zone, guid) == 1
  end
end
