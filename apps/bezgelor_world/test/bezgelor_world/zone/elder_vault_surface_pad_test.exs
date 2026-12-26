defmodule BezgelorWorld.Zone.ElderVaultSurfacePadTest do
  @moduledoc """
  Issue 3248: the pad at the north end of The Elder Vault (Levian Bay, world 1387) worked once. Only the
  step "Use the Eldan Teleporter to access the cave to the surface" (9255) of "Lost in the Fog" (5865)
  moved a player, when it completed. A player who went back into the vault stood on the pad and stayed
  there, with the rest of the quest on the other side.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Teleporters
  alias BezgelorWorld.Zone.Instance

  # The step's marker on the pad (WorldLocation2 20585) and two spots south of it, in the
  # hall, both outside the step's 15 m area: the step and the pad are reached by one update.
  @marker {-2712.3, -1326.6, -6200.9}
  @beside {-2712.3, -1326.6, -6180.0}
  @closer {-2712.3, -1326.6, -6183.0}
  # The top of the Surfskitter Cave pad (WorldLocation2 19336).
  @cave {-2229.484, -978.953, -5188.834}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 1387, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "a player whose teleporter step is done is carried again", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, quest(5865, 1, [1, 0]))
    step_on_the_pad(zone, id)
    assert_carried()
  end

  test "a player who has finished Lost in the Fog is carried", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, quest(5865, 3, [1, 3]))
    step_on_the_pad(zone, id)
    assert_carried()
  end

  test "the step itself is credited and moves the player once", %{id: id, zone: zone} do
    MemoryStore.save_quest(id, quest(5865, 1, [0, 0]))
    step_on_the_pad(zone, id)

    assert_receive {:teleport_to, location}, 3_000
    assert location.source == :objective
    assert close?(location.position, @cave)
    refute_receive {:teleport_to, _}, Teleporters.carry_delay_ms() + 500
    assert get_in(MemoryStore.dump(id), [:quests, 5865, :objectives]) |> Enum.at(0) == 1
  end

  test "the way back in: the cave's pad leads into the vault, and landing on it does not fire it" do
    pads = Teleporters.for_world(1387)
    {nil, state} = Teleporters.step(pads, @cave, nil)
    {x, y, z} = @cave
    {nil, state} = Teleporters.step(pads, {x, y, z + 12.0}, state)
    assert {%{to: %{world_zone: 2599}}, _} = Teleporters.step(pads, @cave, state)
  end

  defp step_on_the_pad(zone, id) do
    guid =
      enter(zone, connection(), id: id, position: @beside, character: [level: 5], health: 10_000)

    collect_packets(200)

    # The first update after entering only disarms the pads the player stands in.
    Instance.player_moved(zone, guid, @closer, nil)
    _ = Instance.info(zone)
    Instance.player_moved(zone, guid, @marker, nil)
  end

  defp assert_carried do
    assert_receive {:teleport_to, location}, 3_000
    assert location.source == :teleporter
    assert location.world_id == 1387
    assert location.world_zone == 1311
    assert close?(location.position, @cave)
  end

  defp close?({x1, y1, z1}, {x2, y2, z2}),
    do: abs(x1 - x2) < 0.1 and abs(y1 - y2) < 0.1 and abs(z1 - z2) < 0.1

  defp quest(id, state, objectives),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}
end
