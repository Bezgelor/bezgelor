defmodule BezgelorWorld.Travel.RoadKillHoverbikeTest do
  @moduledoc """
  Reports 475, 741, 989, 1858: "Road Kill" (5722, Dominion, Whitevale) asks to "Borrow a Hoverbike from the
  $(creature=35234) at Inception's Hold" (QuestObjective 15785, ActivateEntity, TargetGroup 6403, marker
  WorldLocation2 37761 at (3400.64, -962.59, 363.64)); "the Bike does not appear to steal", "No Hoverbike to
  interact with" (1858, on 1.1.4). All four reporters stand on that marker with 15785 open.

  TargetGroup 6403 holds the two Corpse Rider hoverbikes, Creature2 24340 ("Q5535 - Corpse Rider - Exile") and
  46129 ("Q5722 - Corpse Rider - Dominion"), Vehicles (CreationTypeEnum 3, UnitVehicle 346, one pilot seat).
  The designed spawns placed both at the Exile twin quest's marker (5535's 15786, WorldLocation2 37755 at
  Genesis Installation, 826 m away) and, the group having live units, none at 5722's own marker. Each stands on its own
  quest's marker now, where Jabbithole's users saw it. The ride itself: `test/quest/road_kill_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.VehicleSeats

  @quest 5722
  @dominion_bike 46_129
  @exile_bike 24_340
  # 15785's marker, WorldLocation2 37761, Inception's Hold.
  @marker {3400.63623, -962.591919, 363.64386}
  # 5535's marker, WorldLocation2 37755, Genesis Installation.
  @exile_marker {4226.262207, -943.063904, 330.165833}

  setup do
    id = 74_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    MemoryStore.save_quest(id, %{id: @quest, state: 1, flags: 2, objectives: [0, 0], reset: nil})
    zone = start_zone(world_id: 51, instance_id: 840_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "reports 475, 741, 989, 1858: a Dominion hoverbike stands at Inception's Hold", %{zone: zone} do
    assert [bike] = creatures_of(zone, @dominion_bike, @marker, 5.0)
    assert VehicleSeats.vehicle_spawn?(bike.spawn_def)
    assert %{entity_type: 3, unit_vehicle_id: 346} = VehicleSeats.vehicle(@dominion_bike)
  end

  test "getting on it there is the borrow (15785)", %{id: id, zone: zone} do
    assert [bike] = creatures_of(zone, @dominion_bike, @marker, 5.0)
    {x, y, z} = bike.entity.position

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 26],
        health: 1_000
      )

    collect_packets(300)
    Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
    _ = Instance.info(zone)
    assert objectives(id) == [1, 0]
  end

  # GitHub #2963. The bike is the player's own from where the parked one stood, and its pilot gets off where it is.
  describe "getting off" do
    setup %{id: id, zone: zone} do
      assert [bike] = creatures_of(zone, @dominion_bike, @marker, 5.0)
      {x, y, z} = bike.entity.position
      beside = {x + 2.0, y, z}

      guid =
        enter(zone, connection(),
          id: id,
          position: beside,
          character: [level: 26],
          health: 1_000
        )

      collect_packets(300)
      Instance.board_vehicle(zone, guid, bike.entity.guid, 3, 0)
      await_packet(:server_vehicle_passenger_add)
      {:ok, guid: guid, at: {x, y, z}, driven: {x + 40.0, y, z + 10.0}}
    end

    test "without a drive: where the bike stood", %{zone: zone, guid: guid, at: at} do
      Instance.dismount(zone, guid)
      assert {:ok, %{position: ^at}} = Instance.get_entity(zone, guid)
    end

    test "after a drive: where the pilot drove to", %{zone: zone, guid: guid, driven: driven} do
      Instance.player_moved(zone, guid, driven, {1.0, 0.0, 0.0})
      Instance.dismount(zone, guid)
      assert {:ok, %{position: ^driven}} = Instance.get_entity(zone, guid)
    end

    test "a logout after a drive saves where the pilot drove to", %{
      zone: zone,
      guid: guid,
      driven: driven
    } do
      Instance.player_moved(zone, guid, driven, {1.0, 0.0, 0.0})
      assert {:ok, %{position: ^driven}, _airborne} = Instance.leave_status(zone, guid)
    end
  end

  test "the step after it, 'Run over Squirg Zombies' (8537), counts a Squirg Zombie's kill (as before)" do
    {:ok, info} = BezgelorWorld.Quest.Info.get(@quest)
    run_over = Enum.find(info.objectives, &(&1.id == 8_537))

    for zombie <- [24_039, 24_040, 24_041, 24_042, 54_033] do
      groups = BezgelorWorld.Quest.Relations.target_groups(zombie)
      assert BezgelorWorld.Quest.ObjectiveRules.matches?(run_over, {:kill, zombie}, groups), "#{zombie}"
    end
  end

  test "one bike for each faction, on its own quest's marker", %{zone: zone} do
    assert [_] = creatures_of(zone, @exile_bike, @exile_marker, 10.0)
    assert [] = creatures_of(zone, @dominion_bike, @exile_marker, 10.0)
    assert [] = creatures_of(zone, @exile_bike, @marker, 10.0)
  end

  defp objectives(id),
    do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]) || %{})[:objectives]
end
