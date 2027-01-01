defmodule BezgelorWorld.Quest.UsedPropUnitsTest do
  @moduledoc """
  A used quest unit that stands for a prop of the client's map stays in view once the client draws it done by its own
  checklist bit (#4827).

  The Bio-Mech Power Pylons of "Power It Up" (33051, quest 6917) lie in pieces and rise as they are used. Taken from the
  player's view 2 s later, each left the map's own prop behind, in pieces again.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.CreatureViewers
  alias BezgelorWorld.Quest.{MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Creatures, PlayerQuests}

  @quest 6917
  @pylon 33_051
  @activate 1817
  @prerequisites 0x11
  # The pylon next to which report #4827 was filed.
  @pylon_at {-3124.976, -781.183, -2892.842}
  @beside {-3124.4, -781.0, -2891.5}

  defp info(state, bits, count) do
    quest = %{
      id: @quest,
      state: QuestLog.state(state),
      flags: 0,
      objectives: [count],
      checklist: %{0 => bits},
      reset: nil
    }

    %{quests: QuestLog.new([quest])}
  end

  test "the data: eight pylons, each on a map prop of its own and with a bit of its own" do
    {:ok, defs, _designed} = Creatures.world_spawn_defs(22)
    pylons = Enum.filter(defs, &(&1.creature_id == @pylon))

    assert Enum.sort(for d <- pylons, do: d.quest_checklist_idx) == Enum.to_list(0..7)
    assert length(Enum.uniq(for d <- pylons, d.active_prop_id > 0, do: d.active_prop_id)) == 8
  end

  test "a pylon is drawn done by its own bit, not by another's" do
    refute PlayerQuests.drawn_done_by_bit?(%{}, @pylon, 2)
    refute PlayerQuests.drawn_done_by_bit?(info(:accepted, 0b0011, 2), @pylon, 2)
    assert PlayerQuests.drawn_done_by_bit?(info(:accepted, 0b0111, 3), @pylon, 2)
  end

  describe "a player who uses a pylon" do
    setup do
      id = 64_000 + System.unique_integer([:positive])
      MemoryStore.reset(id)
      on_exit(fn -> MemoryStore.reset(id) end)

      zone = start_zone(world_id: 22, instance_id: 748_000 + System.unique_integer([:positive]))
      assert [%{entity: %{guid: pylon}}] = creatures_of(zone, @pylon, @pylon_at, 1.0)

      conn = connection()
      guid = enter(zone, conn, id: id, position: @beside, character: [level: 14, faction_id: 166])
      {:ok, _} = Instance.quest_command(zone, guid, {:add, @quest})
      CreatureViewers.add(pylon, conn)
      {:ok, zone: zone, guid: guid, pylon: pylon}
    end

    test "keeps it in view, and a second press of it is refused and counts nothing", %{
      zone: zone,
      guid: guid,
      pylon: pylon
    } do
      :ok = Instance.activate_unit(zone, guid, pylon, :cast, 11)
      assert eventually(fn -> count(zone, guid) == 1 end, 6_000), "the use did not count"

      # (A unit with a look of its own for done went 2 s after its use.)
      refute_receive {:connection_message, {:hide_creature, ^pylon}}, 3_000
      refute MapSet.member?(Instance.hidden_units(zone, guid), pylon)

      :ok = Instance.activate_unit(zone, guid, pylon, :cast, 12)
      assert {12, @activate, @prerequisites} in cast_results(collect_packets(1_000))
      assert count(zone, guid) == 1
    end

    test "loses one that stands for no prop", %{zone: zone, guid: guid, pylon: pylon} do
      :ok =
        Instance.update_creature(
          zone,
          pylon,
          &%{&1 | spawn_def: Map.put(&1.spawn_def, :active_prop_id, 0)}
        )

      :ok = Instance.activate_unit(zone, guid, pylon, :cast, 11)
      assert_receive {:connection_message, {:hide_creature, ^pylon}}, 9_000
      assert MapSet.member?(Instance.hidden_units(zone, guid), pylon)
    end
  end

  defp count({world, instance}, guid) do
    log = :sys.get_state(Instance.via_tuple(world, instance)).player_info[guid].quests
    [count | _] = log.quests[@quest].objectives
    count
  end

  defp cast_results(packets) do
    for {:server_spell_cast_result, data} <- packets do
      {:ok, cast_id, r} = PacketReader.read_uint32(PacketReader.new(data))
      {:ok, spell4_id, r} = PacketReader.read_bits(r, 18)
      {:ok, result, _} = PacketReader.read_bits(r, 9)
      {cast_id, spell4_id, result}
    end
  end
end
