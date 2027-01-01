defmodule BezgelorWorld.Zone.TravelConsolesTest do
  @moduledoc """
  Consoles between zones that asked "are you sure?" and then did nothing (player reports 157, 1157,
  1217, 1306, 1317):

    * the ship controls between the starting zones (Everstar Grove to the Northern Wilds 70663 and back 70172,
      Crimson Isle to Levian Bay 70173 and back 70174) are instance portals whose rows name no map:
      `transport_ships.json` now gives each the other zone's arrival;
    * the Escape Tunnel of First Strike Mine (69892) and the zone exits that only a quest step used
      (the Navigation Controls of Levian Bay 46980, the Ship Controls of Crimson Isle 39962 and of
      Camp Icefury 27196) move anyone through `objective_teleports.json`, while a player on the
      step is moved by the step alone, once.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorProtocol.Teleport
  alias BezgelorWorld.{Instances, ObjectiveTeleports}
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.Zone.Instance

  setup do
    id = 72_000 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  defp unit(zone, creature_id, near) do
    assert [creature | _] = creatures_of(zone, creature_id, near, 30.0)
    creature.entity.guid
  end

  # ClientActivateUnitCast; a yes/no activate spell is answered yes as the client's window would. The
  # character is of the unit's faction (Exile 167, Dominion 166), so the place's guards leave it be.
  defp use_unit(world, creature_id, at, id, level, faction) do
    zone = start_zone(world_id: world, instance_id: 820_000 + System.unique_integer([:positive]))

    guid =
      enter(zone, connection(),
        id: id,
        position: at,
        character: [level: level, faction_id: faction],
        health: 10_000
      )

    collect_packets(200)
    target = unit(zone, creature_id, at)

    Instance.activate_unit(zone, guid, target, :cast, 1)

    receive do
      {:sent, :server_spell_start, <<cast_id::little-32, _::binary>>, _} ->
        Instance.client_side_interaction(zone, guid, cast_id, 3)
        Instance.client_side_interaction(zone, guid, cast_id, 1)
    after
      2_000 -> flunk("no spell start")
    end

    target
  end

  describe "the ship controls between the starting zones" do
    for {name, world, creature, at, faction, to_world} <- [
          {"Everstar Grove to the Northern Wilds", 990, 70_663, {-772.9, -904.6, -2273.5}, 167,
           426},
          {"the Northern Wilds to the Everstar Grove", 426, 70_172, {4139.2, -662.8, -5174.5},
           167, 990},
          {"Crimson Isle to Levian Bay", 870, 70_173, {-8263.0, -994.6, -233.0}, 166, 1387},
          {"Levian Bay to Crimson Isle", 1387, 70_174, {-3841.0, -980.2, -6050.0}, 166, 870}
        ] do
      test "#{name} (Creature2 #{creature}) takes the player there through the portal", %{id: id} do
        assert {:ok, %{direction: :travel, to: to}} = Instances.portal(unquote(creature))
        assert to.world_id == unquote(to_world)
        assert Teleport.valid_position?(to.position)

        ship =
          use_unit(
            unquote(world),
            unquote(creature),
            unquote(Macro.escape(at)),
            id,
            4,
            unquote(faction)
          )

        assert_receive {:connection_message, {:use_portal, ^ship}}, 8_000
        refute_receive {:teleport_to, _}, 500
      end
    end

    test "each lands at the arrival of the other starting zone, beside that zone's console back" do
      # Levian Bay: the Teleport effect of the Ellevar console's own spell (Spell4 44223).
      assert {:ok, levian} = Teleport.world_location(18_987)
      assert {:ok, %{to: ^levian}} = Instances.portal(70_173)

      assert {:ok, %{to: crimson}} = Instances.portal(70_174)
      assert crimson.world_id == 870
      assert_in_delta dist(crimson.position, {-8266.39, -994.5895, -230.465}), 13.0, 1.0

      assert {:ok, %{to: wilds}} = Instances.portal(70_663)
      assert wilds.world_id == 426
      assert wilds.position == {4110.71, -658.6249, -5145.48}

      # Where a new Aurin or Mordesh starts, beside the console to the Northern Wilds.
      assert {:ok, grove} = Teleport.world_location(37_015)
      assert {:ok, %{to: ^grove}} = Instances.portal(70_172)
      assert dist(grove.position, {-776.62, -904.57, -2274.66}) < 10.0
    end
  end

  test "First Strike Mine's Escape Tunnel takes the player out to Gallow Fields", %{id: id} do
    # Alpha Strike done: the client offers the tunnel then.
    MemoryStore.save_quest(id, %{
      id: 3939,
      state: 3,
      flags: 2,
      objectives: [1, 3, 1, 1],
      reset: nil
    })

    # Where the player of report 1317 stood.
    use_unit(51, 69_892, {4095.8, -1076.2, -3587.6}, id, 12, 167)

    assert_receive {:teleport_to, location}, 6_000
    assert {:ok, landing} = Teleport.world_location(49_555)
    assert location.world_id == 51
    assert location.position == landing.position
    # 8.7 m from the tunnel's outside end (Creature2 69891).
    assert dist(location.position, {3932.531, -1031.379, -3907.465}) < 10.0
  end

  describe "the Navigation Controls of Levian Bay (46980)" do
    # Where the player of report 1217 stood, on the ship's deck.
    @deck {-2542.0, -952.0, -4964.6}

    test "take a player without A Daring Escape to Ellevar (report 1217)", %{id: id} do
      use_unit(1387, 46_980, @deck, id, 5, 166)

      assert_receive {:teleport_to, location}, 6_000
      assert location.world_id == 22
      assert {:ok, landing} = Teleport.world_location(24_957)
      assert location.position == landing.position
    end

    test "take a player who completed A Daring Escape to Ellevar", %{id: id} do
      MemoryStore.save_quest(id, %{id: 5866, state: 3, flags: 2, objectives: [1, 1], reset: nil})
      use_unit(1387, 46_980, @deck, id, 5, 166)

      assert_receive {:teleport_to, %{world_id: 22}}, 6_000
    end

    test "move a player at the quest's step once, and credit the step", %{id: id} do
      MemoryStore.save_quest(id, %{id: 5866, state: 1, flags: 2, objectives: [1, 0], reset: nil})
      use_unit(1387, 46_980, @deck, id, 5, 166)

      assert_receive {:teleport_to, %{world_id: 22}}, 6_000
      refute_receive {:teleport_to, _}, 1_500
      assert get_in(MemoryStore.dump(id), [:quests, 5866, :objectives]) == [1, 1]
    end

    test "take a player who did the step and has not handed the quest in to Ellevar (retest A7 step 3)",
         %{id: id} do
      # A Daring Escape achieved: both steps done, the hand-in waits in Ellevar (Artemis Zin), as for
      # the tester who had ridden the controls on 12-03 and came back (vm1 12-06 19:43, no move).
      MemoryStore.save_quest(id, %{id: 5866, state: 2, flags: 2, objectives: [1, 1], reset: nil})
      use_unit(1387, 46_980, @deck, id, 5, 166)

      assert_receive {:teleport_to, %{world_id: 22}}, 6_000
      refute_receive {:teleport_to, _}, 1_500
    end

    test "do not move a player on the quest whose step before is not done", %{id: id} do
      MemoryStore.save_quest(id, %{id: 5866, state: 1, flags: 2, objectives: [0, 0], reset: nil})
      use_unit(1387, 46_980, @deck, id, 5, 166)

      # The yes went through and the cast went off; nothing moves the player.
      assert_receive {:sent, :server_spell_go, _, _}, 6_000
      refute_receive {:teleport_to, _}, 1_500
    end
  end

  test "Crimson Isle's Ship Controls take a player who completed Last Resistance to Deradune",
       %{id: id} do
    MemoryStore.save_quest(id, %{id: 5594, state: 3, flags: 2, objectives: [1, 1, 1], reset: nil})
    # On the dock, where the player of report 7 stood.
    use_unit(870, 39_962, {-8021.9, -926.6, -1277.7}, id, 6, 166)

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 22
    assert location.world_zone == 484
    refute_receive {:teleport_to, _}, 1_500
  end

  test "Camp Icefury's Ship Controls take a player who completed More Important Than Revenge to Algoroc",
       %{id: id} do
    MemoryStore.save_quest(id, %{id: 3963, state: 3, flags: 2, objectives: [1], reset: nil})
    use_unit(426, 27_196, {4516.0, -694.9, -5162.0}, id, 6, 167)

    assert_receive {:teleport_to, location}, 6_000
    assert location.world_id == 51
    assert {:ok, landing} = Teleport.world_location(12_354)
    assert location.position == landing.position
  end

  describe "Camp Icefury's Ship Controls, as retest A7 step 7 reaches them" do
    # `/c teleport location 45401`: the controls' own WorldLocation2 (objective 5201's indicator), 6.3 m above
    # the ground the controls were lowered to (designed_spawn_moves.json); the player lands at their foot.
    @foot {4518.0, -701.1, -5164.1}

    test "move a player on More Important Than Revenge (`quest setup 3963 prep add`) and credit the step",
         %{id: id} do
      MemoryStore.save_quest(id, %{id: 3963, state: 1, flags: 2, objectives: [0], reset: nil})
      use_unit(426, 27_196, @foot, id, 6, 167)

      assert_receive {:teleport_to, location}, 6_000
      assert location.world_id == 51
      refute_receive {:teleport_to, _}, 1_500
      assert get_in(MemoryStore.dump(id), [:quests, 3963, :objectives]) == [1]
    end

    test "move a Dominion character too (the exit for anyone)", %{id: id} do
      use_unit(426, 27_196, @foot, id, 6, 166)

      assert_receive {:teleport_to, %{world_id: 51}}, 6_000
    end

    test "move a Dominion character given the quest by a GM (`quest setup 3963 prep add`)", %{id: id} do
      MemoryStore.save_quest(id, %{id: 3963, state: 1, flags: 2, objectives: [0], reset: nil})
      use_unit(426, 27_196, @foot, id, 6, 166)

      assert_receive {:teleport_to, %{world_id: 51}}, 6_000
      refute_receive {:teleport_to, _}, 1_500
    end
  end

  test "the exit for anyone gives way to a quest's step only while the step is still to do, in the table" do
    log = fn state, objectives ->
      %{quests: %{5866 => %{state: state, objectives: objectives}}}
    end

    assert %{quest: nil} = ObjectiveTeleports.exit_unit(46_980, nil)
    assert ObjectiveTeleports.exit_unit(46_980, log.(1, [1, 0])) == nil
    assert ObjectiveTeleports.exit_unit(46_980, log.(1, [0, 0])) == nil
    # The step done (achieved, not handed in): nothing else moves the player, the exit does.
    assert %{quest: nil} = ObjectiveTeleports.exit_unit(46_980, log.(2, [1, 1]))
    assert %{quest: nil} = ObjectiveTeleports.exit_unit(46_980, log.(3, [1, 1]))
  end

  defp dist({ax, ay, az}, {bx, by, bz}),
    do: :math.sqrt((ax - bx) ** 2 + (ay - by) ** 2 + (az - bz) ** 2)
end
