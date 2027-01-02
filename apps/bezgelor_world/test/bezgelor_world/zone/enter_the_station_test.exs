defmodule BezgelorWorld.Zone.EnterTheStationTest do
  @moduledoc """
  Production report 17 (bez-6d35): in "Enter the Station" (5868, Levian Bay world 1387), stepping
  onto the surface teleporter completed "Use the Teleporter to follow ... into Star-Comm Station"
  (9206) and moved nobody. The step now moves the player to the Elder Vault's hub pad
  (`BezgelorWorld.ObjectiveTeleports`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  # The objective's marker (WorldLocation2 19318) on the surface pad, and a spot beside it.
  @marker {-2682.5, -1027.1, -5874.5}
  @beside {-2672.0, -1027.1, -5874.5}
  # Outside the step's 15 m area.
  @outside {-2662.0, -1027.1, -5874.5}
  @arrival {-2712.117, -1322.585, -5896.122}

  setup do
    id = 70_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    zone = start_zone(world_id: 1387, instance_id: 800_000 + System.unique_integer([:positive]))
    {:ok, id: id, zone: zone}
  end

  test "stepping onto the surface teleporter moves the player into the Elder Vault", %{
    id: id,
    zone: zone
  } do
    # At the teleporter step: the Star-Comm power is on (9205 done).
    MemoryStore.save_quest(id, quest(5868, 1, [1, 0, 0]))

    step_onto_pad(zone, id, level: 3)

    assert_receive {:teleport_to, location}, 3_000
    assert location.world_id == 1387
    assert location.position == @arrival
    assert location.world_zone == 2599

    # The step itself was credited.
    assert get_in(MemoryStore.dump(id), [:quests, 5868, :objectives]) |> Enum.at(1) == 1
  end

  # Reports after 1.1.0: the move above fires once, when 9206 completes. A player who did the step on
  # 1.0 (9206 already done, reports 31, 32 and 37) or who comes back later stood on the pad and nothing
  # happened. The surface pad is a standing teleporter into the vault now (eldan_teleporters.json,
  # wl19318-wl20473:in).
  describe "the surface pad into the Elder Vault" do
    # Report 1497: the terminal is used (9045), but the Power Cores (8784) are still at 0/6.
    for {state, cores} <- [{1, 0}, {2, 6}] do
      test "stays off until Eldan Insecurity is handed in (#{cores}/6 Power Cores)", %{
        id: id,
        zone: zone
      } do
        MemoryStore.save_quest(id, quest(5857, unquote(state), [1, unquote(cores)]))
        guid = step_onto_pad(zone, id, level: 3, faction_id: 166)

        assert {:ok, %{position: @marker}} = Instance.get_entity(zone, guid)
        refute_receive {:teleport_to, _}, BezgelorWorld.Teleporters.carry_delay_ms() + 500
      end
    end

    test "a player whose teleporter step is already done", %{id: id, zone: zone} do
      MemoryStore.save_quest(id, quest(5857, 3, [1, 6]))
      MemoryStore.save_quest(id, quest(5868, 1, [1, 1, 0]))
      assert_pad_carries(zone, id)
    end

    test "a player past Enter the Station who left the vault (Lost in the Fog in the log)", %{
      id: id,
      zone: zone
    } do
      MemoryStore.save_quest(id, quest(5868, 3, [1, 1, 1]))
      MemoryStore.save_quest(id, quest(5865, 1, [1, 0]))
      assert_pad_carries(zone, id)
    end
  end

  # The step's move (9206, at the edge of its 15 m area) and the surface pad (4 m) both lead to the
  # hub pad. A movement update that completes the step and reaches the pad together (11 m or more
  # between two updates, or the step's earlier objective done while standing just off the pad) moved
  # the player twice: the step's move at once, the pad's 500 ms later. Later updates need no test
  # here: the connection ignores the client's movement after a move until the client acknowledges it
  # (BezgelorProtocol.Teleport.relocate/2).
  describe "the step's move and the surface pad move a player once" do
    test "an update that completes the step on the pad", %{id: id, zone: zone} do
      MemoryStore.save_quest(id, quest(5868, 1, [1, 0, 0]))

      guid =
        enter(zone, connection(),
          id: id,
          position: @outside,
          character: [level: 3],
          health: 10_000
        )

      collect_packets(200)

      # (The first update after entering only disarms the pads the player stands in.)
      Instance.player_moved(zone, guid, {-2663.0, -1027.1, -5874.5}, nil)
      _ = Instance.info(zone)
      Instance.player_moved(zone, guid, @marker, nil)
      assert_one_move(id)
    end
  end

  defp assert_one_move(id) do
    assert_receive {:teleport_to, location}, 3_000
    assert location.source == :objective
    assert location.position == @arrival
    refute_receive {:teleport_to, _}, BezgelorWorld.Teleporters.carry_delay_ms() + 500
    assert get_in(MemoryStore.dump(id), [:quests, 5868, :objectives]) |> Enum.at(1) == 1
  end

  defp quest(id, state, objectives),
    do: %{id: id, state: state, flags: 2, objectives: objectives, reset: nil}

  defp step_onto_pad(zone, id, character) do
    guid =
      enter(zone, connection(), id: id, position: @beside, character: character, health: 10_000)

    collect_packets(200)

    Instance.player_moved(zone, guid, {-2677.0, -1027.1, -5874.5}, nil)
    _ = Instance.info(zone)
    Instance.player_moved(zone, guid, @marker, nil)
    guid
  end

  defp assert_pad_carries(zone, id) do
    step_onto_pad(zone, id, level: 5)

    assert_receive {:teleport_to, location}, 3_000
    assert location.world_id == 1387
    assert location.position == @arrival
    assert location.world_zone == 2599
    assert location.source == :teleporter
  end
end
