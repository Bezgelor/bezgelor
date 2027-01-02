defmodule BezgelorWorld.Scripts.CelestionFindsTest do
  @moduledoc """
  The Royal Pillows before Queen Myala (Creature2 44859 and 54126, GitHub #3554) asked their question and
  nothing came of a yes; the Mystery Slank of Grimhold (45261, #3519, #4520) could be bandaged again and
  again. Nothing awarded their achievements, 2798 "Royal Respects" and 2805 "Rat-Tag Duo" (type 12).
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Scripts.CelestionFinds

  @pillow 44_859
  @pillow_at {2770.0, -932.8, -2447.3}
  @thayd_pillow 54_126
  @thayd_pillow_at {3618.6, -859.2, -1858.6}
  @pay_respects 44_131
  @royal_respects 2798

  @trap 45_146
  @slank 45_261
  @slank_at {3801.6, -844.2, -2416.0}
  @bandage 47_305
  @rat_tag_duo 2805

  # The client's answers in an interaction window (`BezgelorWorld.Zone.ClientSideInteractions`).
  @failed 0
  @succeeded 1
  @started 3

  describe "the client data" do
    test "each unit's description names its achievement, which is a scripted one" do
      for {creature_id, achievement_id} <- [
            {@pillow, @royal_respects},
            {@thayd_pillow, @royal_respects},
            {@slank, @rat_tag_duo}
          ] do
        assert {:ok, creature} = Store.get_creature_full(creature_id)
        assert creature.description =~ "A#{achievement_id}"
        assert {:ok, %{achievementTypeId: 12}} = Store.get_achievement(achievement_id)
        assert {CelestionFinds, nil} in BezgelorWorld.Script.Registry.lookup(:creature, creature_id)
      end
    end

    # Compared NotEqual (2) with 1: held, the client no longer offers the trap.
    test "the trap is offered, and the slank shown, until 2805 is held" do
      assert {:ok, %{prerequisiteIdAnimState: trap_gate}} = Store.get_creature_full(@trap)

      assert {:ok, %{prerequisiteTypeId1: 7, objectId1: @rat_tag_duo, prerequisiteComparisonId1: 2, value1: 1}} =
               Store.get_prerequisite(trap_gate)

      assert {:ok, %{prerequisiteIdVisibility: slank_gate}} = Store.get_creature_full(@slank)

      assert {:ok, %{prerequisiteTypeId0: 7, objectId0: @rat_tag_duo, prerequisiteComparisonId0: 2, value0: 1}} =
               Store.get_prerequisite(slank_gate)
    end
  end

  describe "a player in Celestion" do
    setup do
      zone =
        start_zone(
          world_id: 51,
          instance_id: 907_000 + System.unique_integer([:positive]),
          scripts: [{:creature, [@pillow, @thayd_pillow, @slank], CelestionFinds, nil}]
        )

      {:ok, zone: zone}
    end

    # One zone for both pillows: world 51 is slow to start.
    test "a yes at a Royal Pillow awards Royal Respects, a no does not", %{zone: zone} do
      pillow = unit(zone, @pillow, @pillow_at)
      guid = player(zone, @pillow_at)

      use_unit(zone, guid, pillow, @pay_respects, @failed)
      refute_receive {:progress, {:scripted_grant, _}}, 1_000

      other = player(zone, @pillow_at)
      use_unit(zone, other, pillow, @pay_respects, @succeeded)
      assert_receive {:progress, {:scripted_grant, @royal_respects}}, 3_000
      refute hidden?(zone, other, pillow)

      in_thayd = player(zone, @thayd_pillow_at)
      use_unit(zone, in_thayd, unit(zone, @thayd_pillow, @thayd_pillow_at), @pay_respects, @succeeded)
      assert_receive {:progress, {:scripted_grant, @royal_respects}}, 3_000
    end

    test "a bandaged slank awards Rat-Tag Duo and leaves that player's view only", %{zone: zone} do
      slank = unit(zone, @slank, @slank_at)
      guid = player(zone, @slank_at)
      refute hidden?(zone, guid, slank)

      use_unit(zone, guid, slank, @bandage, @succeeded)
      assert_receive {:progress, {:scripted_grant, @rat_tag_duo}}, 3_000
      assert eventually(fn -> hidden?(zone, guid, slank) end, 3_000)

      refute hidden?(zone, player(zone, @slank_at), slank)
    end
  end

  defp unit(zone, creature_id, position) do
    assert [%{entity: %{guid: guid}} | _] = creatures_of(zone, creature_id, position, 3.0)
    guid
  end

  defp player(zone, {x, y, z}) do
    id = 9_304_000 + System.unique_integer([:positive])
    {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, id, nil)

    guid =
      enter(zone, connection(),
        id: id,
        position: {x, y, z + 1.0},
        health: 100_000,
        character: [faction_id: 167]
      )

    _ = collect_packets(300)
    guid
  end

  # The unit's window opens (ServerSpellStart of its activate spell) and the client answers it.
  defp use_unit(zone, guid, unit, spell4_id, answer) do
    collect_packets(100)
    Instance.activate_unit(zone, guid, unit)
    {:ok, cast_id, _} = spell4_id |> await_spell_start(3_000) |> PacketReader.new() |> PacketReader.read_uint32()

    Instance.client_side_interaction(zone, guid, cast_id, @started)
    Instance.client_side_interaction(zone, guid, cast_id, answer)
  end

  defp hidden?(zone, player, unit) do
    {world_id, instance_id} = zone
    state = :sys.get_state(GenServer.whereis(Instance.via_tuple(world_id, instance_id)))
    hidden = get_in(state, [Access.key(:player_info), player, :script_hidden]) || MapSet.new()
    unit in hidden
  end
end
