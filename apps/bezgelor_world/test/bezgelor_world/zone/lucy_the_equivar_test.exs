defmodule BezgelorWorld.Zone.LucyTheEquivarTest do
  @moduledoc """
  "An Equivar Named Lucy" (5552, Auroria; GitHub #1519): Lucy vanished when the player found her, and the
  player walked back to Camp Reclamation alone. The quest's own summary has the player ride her back, and
  the client has the mount for it (Creature2 13054 on UnitVehicle 192).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Scripts.LucyTheEquivar

  @quest 5552
  @lucy 25_455
  @lucy_at {-2475.696, -882.0876, -813.9681}
  # WorldLocation2 9588, Camp Reclamation.
  @camp {-2381.816, -918.232, -1170.741}
  @mount 13_054

  setup do
    id = 75_950 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)

    zone =
      start_zone(
        world_id: 22,
        instance_id: 858_000 + System.unique_integer([:positive]),
        scripts: [{:map, :all, LucyTheEquivar, nil}]
      )

    guid =
      enter(zone, connection(),
        id: id,
        position: @lucy_at,
        character: [level: 15, faction_id: 166],
        health: 100_000
      )

    {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
    assert eventually(fn -> quest(id)[:state] == 1 end, 3_000)
    {:ok, id: id, zone: zone, guid: guid}
  end

  test "the player who finds Lucy rides her, and gets off at Camp Reclamation", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    assert mount(zone, guid) == nil
    find_lucy(zone, guid)

    assert %{creature_id: @mount, vehicle_id: 192, display_info: 22_400, owner: ^guid} =
             mount(zone, guid)

    await_packet(:server_vehicle_passenger_add)
    assert quest(id).objectives == [1, 0]

    Instance.player_moved(zone, guid, @camp, nil)
    assert eventually(fn -> quest(id).state == 2 end, 3_000)
    assert eventually(fn -> mount(zone, guid) == nil end, 3_000)
    await_packet(:server_vehicle_passenger_remove)
    assert script_errors(zone) == []
  end

  test "a player who got off on the way still brings her back", %{id: id, zone: zone, guid: guid} do
    find_lucy(zone, guid)
    Instance.dismount(zone, guid)
    assert eventually(fn -> mount(zone, guid) == nil end, 3_000)

    Instance.player_moved(zone, guid, @camp, nil)
    assert eventually(fn -> quest(id).state == 2 end, 3_000)
    assert script_errors(zone) == []
  end

  test "giving the quest up ends the ride", %{zone: zone, guid: guid} do
    find_lucy(zone, guid)
    Instance.quest_abandon(zone, guid, @quest)
    assert eventually(fn -> mount(zone, guid) == nil end, 3_000)
  end

  test "a seat in a world vehicle is left before the player sits on Lucy", %{
    zone: zone,
    guid: guid
  } do
    # (boarded where the player stands, as the zone keeps a seat)
    seat = %{
      guid: 990_001,
      seat_type: 1,
      seat_position: 0,
      ride: make_ref(),
      from: {@lucy_at, {0.0, 0.0, 0.0}},
      at: @lucy_at
    }

    :sys.replace_state(pid(zone), &put_in(&1.player_info[guid][:vehicle], seat))

    find_lucy(zone, guid)
    assert :sys.get_state(pid(zone)).player_info[guid].vehicle == nil

    # Out of the one before into the other: the client keeps a seat until it is told.
    ops = for {op, _} <- collect_packets_for(2_000), do: op
    removed = Enum.find_index(ops, &(&1 == :server_vehicle_passenger_remove))
    seated = Enum.find_index(ops, &(&1 == :server_vehicle_passenger_add))
    assert is_integer(removed) and is_integer(seated) and removed < seated
    assert script_errors(zone) == []
  end

  test "a quest completed for the player seats nobody", %{id: id, zone: zone, guid: guid} do
    {:ok, _} = Instance.quest_command(zone, guid, {:complete, @quest})
    assert eventually(fn -> quest(id)[:state] != 1 end, 3_000)
    _ = Instance.info(zone)
    assert mount(zone, guid) == nil
  end

  test "only Lucy is left at the camp, not a mount of the player's own", %{
    id: id,
    zone: zone,
    guid: guid
  } do
    # (nobody's enemy here: a blow takes the rider off an ordinary mount, and there are foes on the way)
    :sys.replace_state(pid(zone), &put_in(&1.player_info[guid].character[:faction_id], 219))
    find_lucy(zone, guid)
    own = 8_725

    :sys.replace_state(pid(zone), fn state ->
      update_in(state.player_info[guid].mount, &%{&1 | creature_id: own})
    end)

    Instance.player_moved(zone, guid, @camp, nil)
    assert eventually(fn -> quest(id).state == 2 end, 3_000)
    state = :sys.get_state(pid(zone))

    assert match?(%{creature_id: ^own}, state.player_info[guid].mount),
           "off the mount, health #{state.entities[guid].health} of #{state.entities[guid].max_health}"
  end

  defp find_lucy(zone, guid) do
    assert [lucy | _] = creatures_of(zone, @lucy, @lucy_at, 5.0)
    Instance.activate_unit(zone, guid, lucy.entity.guid)

    assert eventually(fn -> match?(%{creature_id: @mount}, mount(zone, guid)) end, 5_000),
           "not on Lucy: #{inspect(actions(zone))}"
  end

  defp mount(zone, guid), do: :sys.get_state(pid(zone)).player_info[guid].mount
  defp pid({world, instance}), do: GenServer.whereis(Instance.via_tuple(world, instance))
  defp quest(id), do: get_in(MemoryStore.dump(id), [:quests, @quest]) || %{}
end
