defmodule BezgelorWorld.Scripts.WeaverWardTest do
  @moduledoc """
  The Ward of the Weaver (public event 702): what the client's tables say of the Coherence Fragments, which the
  definition and `BezgelorWorld.Scripts.WeaverWard` rest on, and the round in its real zone. The event is played to its
  end with the quest in `quest/level_50_quest_units_test.exs`.
  """
  use BezgelorWorld.ScriptCase, async: false

  import BezgelorWorld.ClientGate, only: [assert_offered: 3, refute_offered: 3]

  alias BezgelorData.Store
  alias BezgelorWorld.ClientGate
  alias BezgelorWorld.PublicEvent.Definitions
  alias BezgelorWorld.Quest.QuestLog
  alias BezgelorWorld.Scripts.WeaverWard
  alias BezgelorWorld.Spell.Prerequisite

  @fragment 68_282
  @rift 68_283
  @archon_rift 68_231
  @take 77_585
  @essence 77_359
  @lightspire 4427

  describe "the client's tables" do
    test "a fragment is open while the return runs and its user carries none; the Archon's rift never is here" do
      weaver = %{
        quests: QuestLog.new(),
        auras: [],
        public_event_objectives: %{4532 => 1, 4533 => 1}
      }

      assert ClientGate.read(@fragment, weaver) == :offered
      assert {:closed, _} = ClientGate.read(@fragment, %{weaver | auras: [@essence]})
      assert {:closed, _} = ClientGate.read(@fragment, %{weaver | public_event_objectives: %{}})

      # what event 702 spawned and counted before
      assert {:closed, _} = ClientGate.read(@archon_rift, weaver)
    end

    test "taking one puts the essence on the player, which stays in the Promenade of Light only" do
      {:ok, creature} = Store.get_creature_full(@fragment)
      assert creature.spell4IdActivate00 == @take

      assert Enum.any?(
               Store.get_spell4_effects(@take),
               &(&1.effectType == 26 and &1.dataBits00 == @essence)
             )

      kept = Store.get_spell4_aura(@essence).prerequisiteIdTargetPersistence
      assert Prerequisite.met?(kept, %{world_zone_id: @lightspire})
      refute Prerequisite.met?(kept, %{world_zone_id: 4461})
    end

    test "both steps are open from the start, and six fragments are asked for" do
      d = Definitions.get(702)
      objectives = Map.new(BezgelorData.PublicEvents.template(702).objectives, &{&1.id, &1})
      assert objectives[4533].count == 6
      assert [%{creature_id: @fragment, count: count, radius: radius}] = d.objective_spawns[4533]
      assert count >= objectives[4533].count
      # no fragment is taken within the rift's own reach: the player always comes to it
      assert radius > WeaverWard.touch_range() + 5.0
    end
  end

  describe "in the zone" do
    setup do
      d = Definitions.get(702)

      zone =
        start_zone(
          world_id: 1061,
          instance_id: 910_000 + System.unique_integer([:positive]),
          public_events: [d],
          scripts: [{:creature, [@rift], WeaverWard, nil}]
        )

      {x, y, z} = d.anchor
      guid = enter(zone, connection(), position: {x + 8.0, y, z}, health: 100_000_000)
      Instance.zone_entered(zone, guid, @lightspire)

      assert eventually(
               fn -> length(creatures_of(zone, @fragment, d.anchor, 30.0)) == 12 end,
               8_000
             )

      {:ok, zone: zone, guid: guid, at: d.anchor}
    end

    defp auras(zone, guid) do
      {:ok, %{unit: unit}} = Instance.command_snapshot(zone, guid)
      unit.auras
    end

    defp count(zone, objective), do: public_events(zone)[702].objectives[objective]

    defp take(zone, guid, at) do
      [fragment | _] = creatures_of(zone, @fragment, at, 30.0)
      {x, y, z} = fragment.entity.position
      Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)
      assert_offered(zone, guid, fragment)
      Instance.activate_unit(zone, guid, fragment.entity.guid, :cast, 1)
      assert eventually(fn -> @essence in auras(zone, guid) end, 8_000)
      fragment
    end

    defp to_rift(zone, guid, {x, y, z}),
      do: Instance.player_moved(zone, guid, {x + 2.0, y, z}, nil)

    test "coming to the rift counts only with a fragment, and once for each", %{
      zone: zone,
      guid: guid,
      at: at
    } do
      {x, y, z} = at
      to_rift(zone, guid, at)
      collect_packets_for(1_500)
      assert count(zone, 4533) == 0

      taken = take(zone, guid, at)
      assert count(zone, 4532) == 1
      left = creatures_of(zone, @fragment, at, 30.0)
      refute taken.entity.guid in Enum.map(left, & &1.entity.guid)
      refute_offered(zone, guid, hd(left))

      # the essence outlasts the zone's own checks
      collect_packets_for(2_500)
      assert @essence in auras(zone, guid)

      to_rift(zone, guid, at)
      assert eventually(fn -> count(zone, 4533) == 1 end, 5_000)
      assert eventually(fn -> @essence not in auras(zone, guid) end, 3_000)

      Instance.player_moved(zone, guid, {x + 10.0, y, z}, nil)
      collect_packets_for(500)
      to_rift(zone, guid, at)
      collect_packets_for(1_500)
      assert count(zone, 4533) == 1
      assert script_errors(zone) == []
    end

    test "the rift itself is closed until the ward has been defended", %{
      zone: zone,
      guid: guid,
      at: at
    } do
      assert [rift] = creatures_of(zone, @rift, at, 5.0)
      refute_offered(zone, guid, rift)
      assert creatures_of(zone, @archon_rift, at, 100.0) == []
    end

    test "a fragment carried out of the Promenade of Light is lost", %{
      zone: zone,
      guid: guid,
      at: at
    } do
      take(zone, guid, at)
      Instance.zone_entered(zone, guid, 4461)
      assert eventually(fn -> @essence not in auras(zone, guid) end, 5_000)
      assert count(zone, 4533) == 0
    end
  end
end
