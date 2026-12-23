defmodule BezgelorWorld.Zone.TransferPodsTest do
  @moduledoc """
  Player reports 2377 and 2435 (#1797), "Reclaiming the Lower Levels" 5349 in the Abandoned XAS Research Cave:
  the power controls the quest repairs stand in the sealed part, and the Localized Matter Transfer Pods on its
  two sides (Creature2 22819 and 22820, both captured) did nothing, as their activate spell is Activate only. Each
  pod now lands on the other's map marker (`objective_teleports.json`, WorldLocation2 16492 and 16491).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  @world 51
  @quest 5349
  @outer_pod 22_819
  @inner_pod 22_820
  @controls 22_858
  # Where the player of report 2377 stood, and the markers of the two pods.
  @reported {2850.0, -1012.1, -175.0}
  @outer_marker {2851.167, -1011.674, -176.161}
  @inner_marker {2850.874, -1011.879, -164.547}
  @at_controls {2858.5, -1010.5, -160.0}

  setup do
    id = 76_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp enter_cave(id, at, level, objectives) do
    if objectives,
      do:
        MemoryStore.save_quest(id, %{
          id: @quest,
          state: 1,
          flags: 2,
          objectives: objectives,
          reset: nil
        })

    zone = start_zone(world_id: @world, instance_id: 840_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: level, faction_id: 166],
        health: 100_000
      )

    collect_packets(200)
    {zone, guid}
  end

  # ClientActivateUnitCast; a ClientSideInteraction prompt, if the spell has one, answered as the client does.
  defp press(zone, guid, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 15.0)
    Instance.activate_unit(zone, guid, creature.entity.guid, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> :instant
    end
  end

  defp assert_lands(marker) do
    assert_receive {:teleport_to, location}, 8_000
    assert location.world_id == @world
    assert distance(location.position, marker) < 0.5
    refute_receive {:teleport_to, _}, 1_000
    location
  end

  defp distance({x1, y1, z1}, {x2, y2, z2}),
    do: :math.sqrt((x1 - x2) ** 2 + (y1 - y2) ** 2 + (z1 - z2) ** 2)

  test "the outer pod takes a player with the repair still to do to the controls' side", %{id: id} do
    {zone, guid} = enter_cave(id, @reported, 25, [1, 0])
    press(zone, guid, @outer_pod, @reported)
    location = assert_lands(@inner_marker)

    # There, the power controls finish the quest's last step: a cast, then the repair.
    Instance.update_entity_position(zone, guid, location.position)
    Instance.update_entity_position(zone, guid, @at_controls)
    press(zone, guid, @controls, @at_controls)
    # (Their activate spell is a 4 s cast.)
    collect_packets_for(7_000)
    press(zone, guid, @controls, @at_controls)

    assert eventually(
             fn -> match?(%{objectives: [1, 1]}, MemoryStore.dump(id).quests[@quest]) end,
             8_000
           )
  end

  test "the inner pod takes the player back, repaired or not", %{id: id} do
    {zone, guid} = enter_cave(id, @inner_marker, 25, [1, 0])
    press(zone, guid, @inner_pod, @inner_marker)
    assert_lands(@outer_marker)
  end

  test "the pods serve a player without the quest", %{id: id} do
    {zone, guid} = enter_cave(id, {2849.7, -1012.6, -178.1}, 50, nil)
    press(zone, guid, @outer_pod, @reported)
    location = assert_lands(@inner_marker)

    Instance.update_entity_position(zone, guid, location.position)
    press(zone, guid, @inner_pod, @inner_marker)
    assert_lands(@outer_marker)
  end
end
