defmodule BezgelorWorld.Scripts.EldanStatueTest do
  @moduledoc """
  The Northern Wilds' Eldan Statue (37219) could not be scanned: no mission names it, and nothing
  gave its raw scan's Eldan Infusion (49501) or the statue's Eldan Power (40380)
  (`Path.LoreScans`, `Scripts.EldanStatue`).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorWorld.Path.{LoreScans, MemoryStore, Scientist}
  alias BezgelorWorld.Scripts.EldanStatue

  @statue 37_219
  @statue_at {4579.226, -669.0076, -5776.649}
  @beside {4582.5, -669.0, -5776.6}

  test "the statue is a repeatable lore target with its own raw scan info, whose buff is the Eldan Infusion" do
    assert %{creature_info: 497, repeatable: true} = LoreScans.target(426, @statue)
    assert Scientist.info_buff(497) == 49_501
    assert {:ok, _} = BezgelorData.get_spell(EldanStatue.power())
    refute LoreScans.target?(870, @statue)
  end

  describe "a Scientist in the Northern Wilds" do
    setup do
      id = 9_309_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone =
        start_zone(
          world_id: 426,
          instance_id: 912_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@statue], EldanStatue, nil}]
        )

      guid =
        enter(zone, connection(),
          id: id,
          position: @beside,
          health: 10_000,
          character: [level: 8, active_path: 2, world_zone_id: 597]
        )

      _ = collect_packets(300)
      assert [statue | _] = creatures_of(zone, @statue, @statue_at, 2.0)
      {:ok, zone: zone, guid: guid, statue: statue.entity.guid}
    end

    defp auras(zone, guid) do
      {world_id, instance_id} = zone
      state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
      get_in(state, [Access.key(:player_info), guid, :auras]) || %{}
    end

    defp spells(zone, guid),
      do: for({_, %{spell4_id: s}} <- auras(zone, guid), into: MapSet.new(), do: s)

    defp casts(zone), do: for({"EldanStatue", {:cast, :self, 40_380, _}} <- actions(zone), do: 1)

    test "the scanbot scans the statue: the Eldan Power on the scanner, and it can be scanned again",
         %{zone: zone, guid: guid, statue: statue} do
      Instance.path_mission(zone, guid, {:request_scanbot, 1})
      _ = await_packet(:server_path_scientist_scanbot_state, 30_000)
      Instance.set_target(zone, guid, statue)
      hold_scan(zone, guid)

      assert eventually(fn -> length(casts(zone)) >= 1 end, 60_000)
      assert eventually(fn -> 40_380 in spells(zone, guid) end, 15_000)

      # A raw scan stays scannable: the scanbot scans it again after its cooldown.
      assert eventually(fn -> length(casts(zone)) >= 2 end, 90_000)
    end
  end
end
