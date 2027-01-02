defmodule BezgelorWorld.Zone.ProsperityCavernsTunnelTest do
  @moduledoc """
  A player report on 1.1.1 (level 12): the Abandoned Protostar Tunnel of "Undermining Operation" 8785 in Ellevar
  (Creature2 47912, an Explorer door's alternate entrance, Activate only) did nothing, and every open step of the
  quest is inside Prosperity Caverns. It lands on the caverns' exit marker (WorldLocation2 37695); the caverns'
  'Tunnel' (45987) has no activate spell but a prompt, so the client presses it with ClientActivateUnit, and it
  lands on the tunnel's marker (47590). Exit units of `objective_teleports.json` (`BezgelorWorld.ObjectiveTeleports`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 22

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  test "the Abandoned Protostar Tunnel takes a player of Undermining Operation into Prosperity Caverns",
       %{id: id} do
    MemoryStore.save_quest(id, %{
      id: 8785,
      state: 1,
      flags: 2,
      objectives: [3, 3, 0, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-2055.5, -658.3, -2823.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 12], health: 10_000)
    collect_packets(200)

    # ClientActivateUnitCast: the tunnel's activate spell (Spell4 1817) has a 2 s cast and no prompt.
    Instance.activate_unit(zone, guid, unit(zone, 47_912, at), :cast, 1)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, {-2829.27, -1175.31, -2713.22}) < 0.5
  end

  test "the Prosperity Caverns 'Tunnel' (no activate spell, pressed with F) takes the player back out",
       %{id: id} do
    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    at = {-2831.0, -1174.8, -2713.0}
    guid = enter(zone, connection(), id: id, position: at, character: [level: 12], health: 10_000)
    collect_packets(200)

    # ClientActivateUnit
    Instance.activate_unit(zone, guid, unit(zone, 45_987, at), :plain, 0)

    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, {-2056.66, -658.27, -2824.75}) < 0.5
  end

  # Each station: its place, the conduits every player without the quest sees (captured), those the quest's
  # step counts (Creature2 "Personal", gate 22777: the quest held), and the step's index.
  @stations [
    {{-2990.0, -1171.4, -2862.0}, 45_720, 52_373, 0},
    {{-2765.0, -1154.6, -2467.0}, 52_383, 52_384, 1}
  ]

  # GitHub #1961, report 3361: the personal conduits stood on the surface, at the quest's way in.
  test "the Power Conduits of the quest stand at Stations Alpha and Beta, in the place of the world's, and count",
       %{id: id} do
    MemoryStore.save_quest(id, %{
      id: 8785,
      state: 1,
      flags: 2,
      objectives: [0, 0, 0, 0, 0, 0],
      reset: nil
    })

    zone = start_zone(world_id: @world, instance_id: 800_000 + System.unique_integer([:positive]))
    [{alpha, _, _, _} | _] = @stations
    here = [position: alpha, character: [level: 14, faction_id: 166], health: 10_000]
    guid = enter(zone, connection(), [id: id] ++ here)
    other = enter(zone, connection(), here)

    for {at, world, personal, index} <- @stations do
      theirs = creatures_of(zone, world, at, 12.0)
      ours = creatures_of(zone, personal, at, 12.0)
      assert length(theirs) == 3
      assert length(ours) == 3

      for %{entity: %{position: p}} <- ours,
          do: assert(Enum.any?(theirs, &(distance(&1.entity.position, p) < 0.1)))

      hidden = Instance.hidden_units(zone, guid)
      assert Enum.all?(theirs, &MapSet.member?(hidden, &1.entity.guid))
      refute Enum.any?(ours, &MapSet.member?(hidden, &1.entity.guid))

      hidden = Instance.hidden_units(zone, other)
      assert Enum.all?(ours, &MapSet.member?(hidden, &1.entity.guid))
      refute Enum.any?(theirs, &MapSet.member?(hidden, &1.entity.guid))

      for %{entity: %{guid: unit}} <- ours, do: damage(zone, unit, guid, 1_000_000)

      assert eventually(
               fn -> Enum.at(MemoryStore.dump(id).quests[8785].objectives, index) == 3 end,
               5_000
             )
    end
  end
end
