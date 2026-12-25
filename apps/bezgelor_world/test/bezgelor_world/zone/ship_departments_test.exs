defmodule BezgelorWorld.Zone.ShipDepartmentsTest do
  @moduledoc """
  The departments behind the sick bays of the crashed ships of Western Grimvault
  (`BezgelorWorld.Scripts.ShipDepartments`): finding Department 5150, and the paddock that opens for "The Weapon".
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Cinematic
  alias BezgelorWorld.Cinematic.DepartmentWeapon
  alias BezgelorWorld.Quest.MemoryStore

  @pad {977.9, -1345.5, -3707.2}
  @department 2310
  @viewer %{guid: 0x2000_0042, position: {978.0, -1345.5, -3745.0}, faction: 167, race: 1}

  setup do
    id = 75_300 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  test "arriving in Department 5150 finds it", %{id: id} do
    save(id, 8102, 1, [0])
    {zone, guid} = inside(id, 167, {1754.6, -1426.3, -4137.4})
    # On the pad of the entry console the step is still open.
    Instance.player_moved(zone, guid, {1754.3, -1426.3, -4134.5}, nil)
    Process.sleep(500)
    assert [0 | _] = quest(id, 8102).objectives

    Instance.player_moved(zone, guid, @pad, nil)
    assert eventually(fn -> match?([1 | _], quest(id, 8102).objectives) end, 5_000)
  end

  # {quest, the quest before it, faction, field, beast, the player's place}
  for {quest, before, faction, field, boss, at} <- [
        {8105, 8104, 167, 46_982, 40_386, {978.0, -1345.5, -3745.0}},
        {7691, 7690, 166, 42_455, 38_871, {978.0, -1345.5, -3955.0}}
      ] do
    test "#{quest}: the field opens with the scene, and closes when the winner is out", %{id: id} do
      save(id, unquote(before), 3, [1])
      at = unquote(Macro.escape(at))
      {zone, guid} = inside(id, unquote(faction), at)
      refute open?(zone, unquote(field), at)

      {:ok, _} = Instance.quest_command(zone, guid, {:add, unquote(quest)})
      await_packet(:server_cinematic_notify, 5_000)
      await_packet(:server_cinematic_complete)
      assert eventually(fn -> open?(zone, unquote(field), at) end, 3_000)

      # Beaten in the paddock: the field stays out while the player is in there.
      assert [beast] = creatures_of(zone, unquote(boss), at, 80.0)
      Instance.player_moved(zone, guid, beast.entity.position, nil)
      Instance.damage_creature(zone, beast.entity.guid, guid, 1_000_000_000)
      assert eventually(fn -> quest(id, unquote(quest)).state == 2 end, 5_000)
      Process.sleep(4_000)
      assert open?(zone, unquote(field), at)

      Instance.player_moved(zone, guid, at, nil)
      assert eventually(fn -> not open?(zone, unquote(field), at) end, 8_000)
    end

    test "#{quest}: back in the world with the beast alive, or inside the paddock, the field is out", %{id: id} do
      at = unquote(Macro.escape(at))
      save(id, unquote(quest), 1, [0])
      {zone, guid} = inside(id, unquote(faction), at)
      Instance.zone_entered(zone, guid, @department)
      assert eventually(fn -> open?(zone, unquote(field), at) end, 5_000)
      refute_packet(:server_cinematic_notify, 500)
      Instance.leave(zone, guid)
      assert eventually(fn -> not open?(zone, unquote(field), at) end, 8_000)

      [beast] = creatures_of(zone, unquote(boss), at, 80.0)
      winner = id + 1
      MemoryStore.reset(winner)
      on_exit(fn -> MemoryStore.reset(winner) end)
      save(winner, unquote(quest), 2, [1])
      guid = enter_as(zone, winner, unquote(faction), beast.entity.position)
      Instance.zone_entered(zone, guid, @department)
      assert eventually(fn -> open?(zone, unquote(field), at) end, 5_000)
      Instance.player_moved(zone, guid, at, nil)
      assert eventually(fn -> not open?(zone, unquote(field), at) end, 8_000)
    end
  end

  test "the field stays out while another player still has the beast to kill", %{id: id} do
    at = {978.0, -1345.5, -3745.0}
    other = id + 1
    MemoryStore.reset(other)
    on_exit(fn -> MemoryStore.reset(other) end)
    for character <- [id, other], do: save(character, 8105, 1, [0])
    {zone, first} = inside(id, 167, at)
    second = enter_as(zone, other, 167, at)
    for guid <- [first, second], do: Instance.zone_entered(zone, guid, @department)
    assert eventually(fn -> open?(zone, 46_982, at) end, 5_000)

    {:ok, _} = Instance.quest_command(zone, first, {:complete, 8105})
    Process.sleep(4_000)
    assert open?(zone, 46_982, at)

    Instance.leave(zone, second)
    assert eventually(fn -> not open?(zone, 46_982, at) end, 8_000)
  end

  test "the field goes out within the scene" do
    for {scene, field} <- [
          {DepartmentWeapon.BigBaby, 46_982},
          {DepartmentWeapon.XPeriment, 42_455}
        ] do
      packets = Cinematic.packets(scene.build(@viewer), @viewer)

      [unit] =
        for %World.ServerCinematicActorAdd{creature2_id: ^field} = a <- packets, do: a.unit_id

      # (The recordings show it go out 2 s in.)
      assert [2_000] ==
               for(
                 %World.ServerCinematicActorVisibility{unit_id: ^unit, hide: true} = v <- packets,
                 do: v.delay
               )
    end
  end

  defp open?(zone, field, at) do
    assert [door] = creatures_of(zone, field, at, 120.0)
    Map.get(door, :door_open, false)
  end

  defp inside(id, faction, at) do
    zone =
      start_zone(
        world_id: 1061,
        instance_id: 866_000 + System.unique_integer([:positive]),
        scripts: [{:map, 1061, BezgelorWorld.Scripts.ShipDepartments, nil}]
      )

    guid = enter_as(zone, id, faction, at)
    collect_packets(300)
    {zone, guid}
  end

  defp enter_as(zone, id, faction, at) do
    enter(zone, connection(),
      id: id,
      position: at,
      character: [level: 48, faction_id: faction, race: 1],
      health: 1_000_000
    )
  end

  defp save(id, quest, state, objectives) do
    MemoryStore.save_quest(id, %{
      id: quest,
      state: state,
      flags: 2,
      objectives: objectives,
      reset: nil
    })
  end

  defp quest(id, quest), do: get_in(MemoryStore.dump(id), [:quests, quest])
end
