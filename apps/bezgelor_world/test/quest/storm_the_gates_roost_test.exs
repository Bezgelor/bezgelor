defmodule BezgelorWorld.Quest.StormTheGatesRoostTest do
  @moduledoc """
  "Storm the Gates" (4670, Galeras), GitHub #1735 and #1093, on the world's own spawns (world 51), through the
  normal paths: the Mark IX Rocket Bike at Skywatch (Creature2 17195, activate spell 39310), its Rocket Barrage
  (36177) aimed at the Murgh huts of Mudraker Roost (the script units 17333 of objective 6540, designed spawns at
  WorldLocation2 12818), and getting the bike back after leaving it.

  Objectives: 6492 "Get on the bike" (index 0, type 12 on 17195), 6424 the Murgh (index 1),
  6540 the huts (index 2, TargetGroup 8641).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.TestHelpers

  @quest 4670
  @bike_unit 17_195
  @rocket_barrage 36_177
  @hut_unit 17_333
  # The bike's spawn at Skywatch, and the middle of the four huts.
  @skywatch {5845.908, -892.2783, -2575.536}
  @roost {6335.719, -906.0, -2666.344}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp progress(id), do: (id |> MemoryStore.dump() |> get_in([:quests, @quest]))[:objectives]

  # Galeras loads some 30,000 spawns: on a test box that takes longer than `start_zone/1`'s wait.
  defp galeras do
    instance_id = 841_000 + System.unique_integer([:positive])

    try do
      start_zone(world_id: 51, instance_id: instance_id)
    catch
      :exit, {:timeout, _} ->
        _ = GenServer.call(Instance.via_tuple(51, instance_id), :info, 120_000)
        {51, instance_id}
    end
  end

  defp player_info({world_id, instance_id}, guid) do
    state = GenServer.call(Instance.via_tuple(world_id, instance_id), :get_state)
    state.player_info[guid]
  end

  defp mount_of(zone, guid), do: player_info(zone, guid)[:mount]

  defp hidden?(zone, guid, unit) do
    MapSet.member?(player_info(zone, guid)[:hidden_units] || MapSet.new(), unit)
  end

  defp quest(id, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: @quest,
        state: 1,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  # The player stands by the bike at Skywatch and uses it (ClientActivateUnitCast: its activate spell
  # 39310, a SummonVehicle of Creature2 22404), which does "Get on the bike" (6492).
  defp mount_at_skywatch(zone, id) do
    [%{entity: %{guid: bike, position: {x, y, z}}}] =
      creatures_of(zone, @bike_unit, @skywatch, 10.0)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x + 2.0, y, z},
        character: [level: 20, faction_id: 167],
        health: 100_000
      )

    collect_packets(200)

    Instance.activate_unit(zone, guid, bike)
    assert TestHelpers.wait_until(fn -> mount_of(zone, guid) != nil end, 6_000)
    assert eventually(fn -> hd(progress(id)) == 1 end, 3_000)
    {guid, bike}
  end

  test "the barrage aimed at a hut in Mudraker Roost destroys it for 6540", %{id: id} do
    quest(id, [0, 0, 0])
    zone = galeras()
    {guid, _bike} = mount_at_skywatch(zone, id)

    # Ride to the Roost, 20 m from a hut, and fire at it.
    [%{entity: %{position: {x, y, z} = hut}} | _] = creatures_of(zone, @hut_unit, @roost, 30.0)
    Instance.player_moved(zone, guid, {x + 20.0, y, z}, nil)
    Process.sleep(300)

    Instance.cast_spell(zone, guid, %{
      spell4_id: @rocket_barrage,
      target_id: 0,
      client_cast_id: 2,
      ground_position: hut
    })

    assert eventually(fn -> Enum.at(progress(id), 2) == 1 end, 8_000)
  end

  # The four huts each count once: the 1.2.4 test burned all four and got 1/4 (T2-Q-STORM-HUTS).
  # The rider aims at the wall of the hut that faces them, 6 m from its middle, as a player does: the
  # hut (17332, model 3073 hitRadius 8) burns there, and its script unit must count too. The barrage
  # (36177) has a 2 s cooldown: a shot sooner is refused (CastResult 0xF), so the shots are 3 s apart.
  test "each of the four huts in Mudraker Roost counts for 6540", %{id: id} do
    quest(id, [0, 0, 0])
    zone = galeras()
    {guid, _bike} = mount_at_skywatch(zone, id)

    huts = zone |> creatures_of(@hut_unit, @roost, 30.0) |> Enum.sort_by(& &1.entity.position)
    assert length(huts) == 4

    for {%{entity: %{guid: hut, position: {x, y, z} = at}}, n} <- Enum.with_index(huts, 1) do
      Instance.player_moved(zone, guid, {x + 20.0, y, z}, nil)
      Process.sleep(300)
      refute MapSet.member?(Instance.hidden_units(zone, guid), hut),
             "hut #{n} at #{inspect(at)} is hidden from the pilot; indices " <>
               inspect(for(h <- huts, do: get_in(h, [:spawn_def, :quest_checklist_idx])))

      Instance.cast_spell(zone, guid, %{
        spell4_id: @rocket_barrage,
        target_id: 0,
        client_cast_id: n + 1,
        ground_position: {x + 6.0, y, z}
      })

      assert eventually(fn -> Enum.at(progress(id), 2) == n end, 8_000),
             "hut #{n} at #{inspect(at)}: progress #{inspect(progress(id))}"

      Process.sleep(3_000)
    end
  end

  # The client offers the bike only while objective 0 is open (Creature2 questAnimStateId 4670, index 0;
  # WildStar64 0x14046c4d0 -> 0x1405a8b30, and 0x140479560 sets no activation for a unit whose quest step
  # is closed). A tester whose quest is at step 2 who types `/c quest step 4670 0` must get step 0 open.
  test "quest step 0 on a quest past it opens Get on the bike again", %{id: id} do
    quest(id, [1, 12, 0])
    # (the command needs no Galeras spawns: a plain zone)
    zone = start_zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: @skywatch,
        character: [level: 20, faction_id: 167]
      )

    collect_packets(200)

    assert {:ok, {:stepped, @quest, 0}} = Instance.quest_command(zone, guid, {:step, @quest, 0})
    assert eventually(fn -> progress(id) == [0, 0, 0] end, 3_000)
  end

  # The bike's step is open again for a player who is off it, so the client offers the bike (see above); the
  # Murgh and the huts done so far stay done (#2418).
  test "a pilot who left the bike can take it again at Skywatch, time after time", %{id: id} do
    quest(id, [0, 7, 2])
    zone = galeras()

    {guid, bike} = mount_at_skywatch(zone, id)
    assert progress(id) == [1, 7, 2]

    for take <- 1..2 do
      collect_packets(200)
      Instance.dismount(zone, guid)
      assert TestHelpers.wait_until(fn -> mount_of(zone, guid) == nil end, 3_000)
      assert eventually(fn -> progress(id) == [0, 7, 2] end, 3_000), "take #{take}"

      data = await_packet(:server_quest_objective_update)
      {:ok, @quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, 0, r} = PacketReader.read_uint32(r)
      assert {:ok, 0, _} = PacketReader.read_uint32(r)

      # The bike still stands for the pilot, and takes them aboard again.
      refute hidden?(zone, guid, bike)
      Instance.activate_unit(zone, guid, bike, :cast, take + 2)
      assert TestHelpers.wait_until(fn -> mount_of(zone, guid) != nil end, 6_000)
      assert eventually(fn -> progress(id) == [1, 7, 2] end, 3_000), "take #{take}"
    end

    # On the bike a change of area leaves the step alone.
    Instance.zone_entered(zone, guid, 980)
    _ = Instance.info(zone)
    assert progress(id) == [1, 7, 2]
  end

  # A player who logged out on the bike comes back without it, as those whose bike was gone before did.
  test "a player who comes into the zone without the bike has its step open again", %{id: id} do
    quest(id, [1, 7, 2])
    zone = start_zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: @skywatch,
        character: [level: 20, faction_id: 167]
      )

    Instance.zone_entered(zone, guid, 979)
    assert eventually(fn -> progress(id) == [0, 7, 2] end, 3_000)
  end

  test "a quest that is ready to hand in stays so for a player off the bike", %{id: id} do
    MemoryStore.save_quest(id, %{
      id: @quest,
      state: 2,
      flags: 2,
      objectives: [1, 12, 4],
      reset: nil
    })

    zone = start_zone()

    guid =
      enter(zone, connection(),
        id: id,
        position: @skywatch,
        character: [level: 20, faction_id: 167]
      )

    Instance.zone_entered(zone, guid, 979)
    _ = Instance.info(zone)
    assert progress(id) == [1, 12, 4]
  end
end
