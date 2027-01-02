defmodule BezgelorWorld.Quest.MutuallyAssuredDestructionTest do
  @moduledoc """
  "Mutually Assured Destruction" (Whitevale: 5707, Exile; 5727, Dominion; #3349, report 3745): the fallen soldier's jetpack
  gives its action bar, the thrust works in the Blasted Fields, the climb is done on the platform and not beside the
  soldier, and the escape is the throw, the cutscene and the move to the camp
  (`BezgelorWorld.Scripts.MutuallyAssuredDestruction`). Times are of two recordings of the Dominion quest.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.{Challenge, Cinematic}
  alias BezgelorWorld.Cinematic.TerraformerSelfDestruct
  alias BezgelorWorld.{DesignedSpawns, ObjectiveTeleports}
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, TagAuras}
  alias BezgelorWorld.Script.{Context, Registry}
  alias BezgelorWorld.Scripts.MutuallyAssuredDestruction, as: Script
  alias BezgelorWorld.Spell.{Caster, Prerequisite}
  alias BezgelorWorld.Zone.PlayerChallenges

  @pathfinder 67_573
  @pack 44_437
  @thrust 44_428
  @throw 39_262
  # SpellEffectType
  @forced_move 3
  @ravel_signal 81
  @console 24_943
  @warning 344_984
  @ended 3
  @at {100.0, 0.0, 100.0}

  # {quest, faction, jetpack, soldier's marker, climb step, escape step}
  @sides [
    {5707, 167, 45_445, 37_311, 13_421, 13_691},
    {5727, 166, 45_446, 37_309, 13_414, 13_692}
  ]

  setup do
    id = 76_800 + System.unique_integer([:positive])
    MemoryStore.reset(id)
    on_exit(fn -> MemoryStore.reset(id) end)
    {:ok, id: id}
  end

  describe "the client's data" do
    test "the units that hand over the spell they are hidden under" do
      givers = TagAuras.givers()

      for {quest, _faction, jetpack, _marker, _climb, _escape} <- @sides,
          do: assert(givers[jetpack] == [{quest, @pack}])

      # The Medspray Dispenser and the Shock Paddles of 4760, whose patients ask for the tag.
      assert givers[17_478] == [{4760, 26_710}]
      assert givers[17_602] == [{4760, 26_711}]
      # 4745's farmers: nothing here takes their tag off as the farmer arrives.
      refute Map.has_key?(givers, 17_419)
      refute Map.has_key?(givers, 17_420)
    end

    test "each fallen soldier lies at his step's marker" do
      spawns = DesignedSpawns.for_world(51)

      for {quest, _faction, jetpack, marker, _climb, _escape} <- @sides do
        {:ok, at} = Store.get_world_location(marker)
        assert [spawn] = Enum.filter(spawns, &(&1.creature_id == jetpack))
        [x, y, z] = spawn.position
        assert spawn.quest_id == quest

        assert abs(x - at.position0) < 0.1 and abs(y - at.position1) < 0.1 and
                 abs(z - at.position2) < 0.1
      end
    end

    test "the thrust's two conditions: in the Blasted Fields and its places, and not in them" do
      # 1242 the Blasted Fields, 1247 the Eldan Terraformer in them, 1249 Inception's Stand; 2194 is in Illium.
      for zone <- [1242, 1247, 1249] do
        assert Prerequisite.met?(18_259, %{world_zone_id: zone}), "#{zone}"
        refute Prerequisite.met?(18_260, %{world_zone_id: zone}), "#{zone}"
      end

      # Outside: in Illium, and in the two zones of Whitevale the Blasted Fields are part of.
      for zone <- [2194, 1907, 143] do
        refute Prerequisite.met?(18_259, %{world_zone_id: zone}), "#{zone}"
        assert Prerequisite.met?(18_260, %{world_zone_id: zone}), "#{zone}"
      end
    end
  end

  test "the thrust throws the player up in the Blasted Fields, and only sends its signal outside" do
    for zone <- [1242, 1247, 1249] do
      types = landed(@thrust, zone)
      assert @forced_move in types, "#{zone}"
      refute @ravel_signal in types, "#{zone}"
    end

    for zone <- [2194, 1907, 143] do
      types = landed(@thrust, zone)
      refute @forced_move in types, "#{zone}"
      assert @ravel_signal in types, "#{zone}"
    end
  end

  describe "Get to the top of the Terraformer" do
    test "is done on either platform, not beside the soldier and not in the air" do
      for {quest, _faction, _jetpack, marker, climb, _escape} <- @sides do
        step = objective(quest, climb)
        {:ok, soldier} = Store.get_world_location(marker)

        refute ObjectiveRules.at_location?(
                 step,
                 51,
                 {soldier.position0, soldier.position1, soldier.position2}
               )

        for z <- [313.1, 215.9] do
          assert ObjectiveRules.at_location?(step, 51, {3736.2, -916.9, z})
          assert ObjectiveRules.at_location?(step, 51, {3731.0, -915.5, z})
          refute ObjectiveRules.at_location?(step, 51, {3736.2, -910.0, z}), "in the air"
          refute ObjectiveRules.at_location?(step, 51, {3736.2, -925.0, z}), "under it"
        end
      end
    end

    test "falling past a platform is not getting to the top" do
      for {quest, _faction, _jetpack, _marker, climb, _escape} <- @sides,
          middle <- [27_839, 27_840] do
        step = objective(quest, climb)
        {x, y, z} = place(middle)
        assert ObjectiveRules.at_location?(step, 51, {x + 7.0, y, z})
        refute ObjectiveRules.at_location?(step, 51, {x + 9.0, y, z})
        refute ObjectiveRules.at_location?(step, 51, {x, y, z - 12.0})
      end
    end

    test "another designed area keeps its reach" do
      {:ok, info} = Info.get(3930)

      refute Enum.any?(
               info.objectives,
               &(Map.has_key?(&1, :area_height) or Map.has_key?(&1, :area_radius))
             )
    end
  end

  describe "in the zone" do
    setup %{id: id} do
      world_id = 963_000 + System.unique_integer([:positive])
      zone = start_zone(world_id: world_id, scripts: [{:map, :all, Script, nil}])
      {:ok, zone: zone, id: id}
    end

    for {quest, faction, jetpack, _marker, _climb, _escape} <- @sides do
      test "#{quest}: the same soldier offers the jetpack again after Remove Jetpack",
           %{zone: zone, id: id} do
        save(id, unquote(quest), 1, [0, 0, 0])
        guid = player(zone, id, unquote(faction))
        soldier = spawn_unit(zone, unquote(jetpack))

        Instance.activate_unit(zone, guid, soldier, :cast, 1)
        assert eventually(fn -> @pack in auras(zone, guid) end, 6_000)
        assert {0, 408, ^guid} = bar(await_packet(:server_show_action_bar))
        assert pack_effects(zone, guid) == [102_519, 102_523, 102_543]

        cast(zone, guid, 44_478)
        assert eventually(fn -> @pack not in auras(zone, guid) end, 3_000)
        assert {0, 0, 0} = bar(await_packet(:server_show_action_bar))

        Instance.activate_unit(zone, guid, soldier, :cast, 1)
        assert eventually(fn -> @pack in auras(zone, guid) end, 6_000)
        assert {0, 408, ^guid} = bar(await_packet(:server_show_action_bar))
        assert pack_effects(zone, guid) == [102_519, 102_523, 102_543]
        assert quest(id, unquote(quest)).objectives == [0, 0, 0]
        assert script_errors(zone) == []
      end

      test "#{quest}: the soldier's jetpack gives the bar, and dropping the quest takes it",
           ctx do
        %{zone: zone, id: id} = ctx
        save(id, unquote(quest), 1, [0, 0, 0])
        guid = player(zone, id, unquote(faction))
        refute @pack in auras(zone, guid)

        Instance.activate_unit(zone, guid, spawn_unit(zone, unquote(jetpack)), :cast, 1)
        assert eventually(fn -> @pack in auras(zone, guid) end, 6_000)

        # The bar of two buttons in the action bar's place (ActionBarShortcutSet 408, slot 0).
        assert {0, 408, ^guid} = bar(await_packet(:server_show_action_bar))

        Instance.quest_abandon(zone, guid, unquote(quest))
        assert eventually(fn -> @pack not in auras(zone, guid) end, 3_000)
        assert script_errors(zone) == []
      end
    end

    test "without the quest the jetpack gives nothing", %{zone: zone, id: id} do
      guid = player(zone, id, 166)
      Instance.activate_unit(zone, guid, spawn_unit(zone, 45_446), :cast, 1)
      Process.sleep(2_600)
      refute @pack in auras(zone, guid)
    end

    test "Remove Jetpack takes the bar off", %{zone: zone, id: id} do
      guid = player(zone, id, 166)
      cast(zone, guid, @pack)
      assert eventually(fn -> @pack in auras(zone, guid) end, 3_000)
      cast(zone, guid, 44_478)
      assert eventually(fn -> @pack not in auras(zone, guid) end, 3_000)
    end

    test "the bar's first button casts the thrust", %{zone: zone, id: id} do
      guid = player(zone, id, 166)
      Instance.zone_entered(zone, guid, 1242)
      cast(zone, guid, @pack)
      assert eventually(fn -> @pack in auras(zone, guid) end, 3_000)

      press = %{set: 0, index: 0, target: guid, position: nil, client_cast_id: 91}
      assert :cast = Instance.bar_button(zone, guid, press)
      await_spell_start(@thrust, 3_000)
      assert script_errors(zone) == []
    end

    test "the console: the warning at once, the throw, then the cutscene and the step", ctx do
      %{zone: zone, id: id} = ctx
      guid = hack(zone, id)

      <<@warning::little-32, _::binary>> = await_packet(:server_story_panel_custom_show, 1_000)
      await_spell_start(@throw, 3_000)
      assert quest(id).objectives == [1, 1, 0]

      await_packet(:server_cinematic_notify, 4_000)
      assert quest(id).objectives == [1, 1, 0]
      assert @pack in auras(zone, guid)

      # The tower breaks for the player as the step is done, in the middle of the cutscene.
      assert eventually(fn -> quest(id).state == 2 end, 5_000)
      assert eventually(fn -> @pack not in auras(zone, guid) end, 2_000)
      refute_receive {:teleport_to, _}, 500

      Instance.cinematic_state(zone, guid, @ended)
      assert_receive {:teleport_to, %{world_id: 51}}, 3_000
      refute_receive {:teleport_to, _}, 500
      assert script_errors(zone) == []
    end

    test "5707: back in the Blasted Fields with the escape to do, the scene ends in one move",
         ctx do
      %{zone: zone, id: id} = ctx
      save(id, 5707, 1, [1, 1, 0])
      guid = player(zone, id, 167)
      Instance.zone_entered(zone, guid, 1242)

      await_packet(:server_cinematic_complete, 5_000)
      assert eventually(fn -> quest(id, 5707).state == 2 end, 6_000)
      refute_receive {:teleport_to, _}, 500
      Instance.cinematic_state(zone, guid, @ended)
      assert_receive {:teleport_to, %{world_id: 51}}, 3_000
      refute_receive {:teleport_to, _}, 1_000
      assert script_errors(zone) == []
    end

    test "a cutscene skipped before the tower breaks ends the step and the scene", ctx do
      %{zone: zone, id: id} = ctx
      guid = hack(zone, id)
      await_packet(:server_cinematic_complete, 5_000)
      Instance.cinematic_state(zone, guid, @ended)
      assert_receive {:teleport_to, %{world_id: 51}}, 3_000
      assert quest(id).state == 2
      refute_receive {:teleport_to, _}, 4_000
      assert script_errors(zone) == []
    end

    test "dropping the quest in the scene ends it", %{zone: zone, id: id} do
      guid = hack(zone, id)
      Instance.quest_abandon(zone, guid, 5727)
      refute_packet(:server_cinematic_notify, 4_000)
      assert script_errors(zone) == []
    end

    test "a test command's cutscene moves nobody", %{zone: zone, id: id} do
      guid = player(zone, id, 166)
      :ok = Instance.scripts(zone, {:cinematic, guid, TerraformerSelfDestruct})
      await_packet(:server_cinematic_complete)
      Instance.cinematic_state(zone, guid, @ended)
      refute_receive {:teleport_to, _}, 1_000
    end
  end

  describe "the script alone" do
    test "it owns both escapes, and the console no longer does the Dominion's" do
      assert {Script, nil} in Registry.lookup(:map, 51)

      for {quest, _faction, _jetpack, _marker, _climb, escape} <- @sides do
        assert Registry.owned_objective?(escape)
        refute ObjectiveRules.follow_up_stand_in?(objective(quest, escape))
        assert ObjectiveTeleports.for_objective(escape)
      end
    end

    test "the times after the console, for both quests" do
      for {quest, _faction, _jetpack, _marker, _climb, _escape} <- @sides do
        {actions, state} =
          Script.on_objective_update(%{guid: 7}, quest, 1, 1, ctx(%{}, quest, 1, [1, 1, 0]))

        assert [{:packet, 7, %World.ServerStoryPanelCustomShow{text_id: @warning}} | timers] =
                 actions

        assert timers == [{:timer, {:throw, 7}, 1_100}, {:timer, {:cutscene, 7}, 3_000}]

        actions = Script.on_timer({:cutscene, 7}, nil, ctx(state, quest, 1, [1, 1, 0]))
        assert {:cinematic, 7, TerraformerSelfDestruct} in actions
        assert {:timer, {:broken, 7}, 3_000} in actions

        # The console once more in the scene does nothing.
        assert Script.on_objective_update(
                 %{guid: 7},
                 quest,
                 1,
                 1,
                 ctx(state, quest, 1, [1, 1, 0])
               ) == :ok
      end
    end

    test "who comes back elsewhere in the world gets no cutscene there" do
      for zone <- [2194, 1907, 143],
          do: assert(Script.on_enter_zone(%{guid: 7}, zone, ctx(%{}, 5707, 1, [1, 1, 0])) == :ok)

      for zone <- [1242, 1247],
          do:
            assert(
              {[{:timer, {:cutscene, 7}, _}], _} =
                Script.on_enter_zone(%{guid: 7}, zone, ctx(%{}, 5707, 1, [1, 1, 0]))
            )
    end

    test "who comes back with the escape still to do gets the cutscene, once" do
      ctx = ctx(%{}, 5707, 1, [1, 1, 0])
      assert {[{:timer, {:cutscene, 7}, _}], state} = Script.on_enter_zone(%{guid: 7}, 1242, ctx)
      assert state == %{7 => 5707}
      assert Script.on_enter_zone(%{guid: 7}, 1247, %{ctx | state: state}) == :ok

      for {state, objectives} <- [{1, [1, 0, 0]}, {2, [1, 1, 1]}, {3, [1, 1, 1]}],
          do:
            assert(
              Script.on_enter_zone(%{guid: 7}, 1242, ctx(%{}, 5707, state, objectives)) == :ok
            )
    end

    test "a client that never reports the end leaves hold_ms after the start" do
      assert Script.hold_ms() > TerraformerSelfDestruct.duration_ms()
      actions = Script.on_timer({:cutscene, 7}, nil, ctx(%{7 => 5727}, 5727, 1, [1, 1, 0]))
      assert {:timer, {:over, 7}, Script.hold_ms()} in actions

      {actions, _} =
        Script.on_timer({:over, 7}, nil, ctx(%{7 => 5727}, 5727, 2, [1, 1, 1]))

      assert {:objective_teleport, 7, 13_692} in actions
      refute Enum.any?(actions, &match?({:advance_objective, _, _, _}, &1))
    end

    test "who leaves the map in the scene is not moved later" do
      {actions, state} =
        Script.on_remove_from_map(%{guid: 7}, ctx(%{7 => 5727}, 5727, 1, [1, 1, 0]))

      assert {:cancel_timer, {:over, 7}} in actions
      assert state == %{}
      assert Script.on_cinematic_end(7, TerraformerSelfDestruct, ctx(state, 5727, 2, [])) == :ok
    end
  end

  describe "Doing Things The Hard Way (979 Dominion, 981 Exile), the climb without a jetpack" do
    # 979 starts on the walk into its start place. 981 starts on the use of its Pathfinder, who stands there for the
    # Exiles; the Dominion's (67572) stands nowhere, see `Challenge.starters/1`.
    test "does not start for who wears the pack, and starts without it" do
      assert Challenge.starters(979) == []
      assert Challenge.starters(981) == [@pathfinder]

      for {id, start} <- [{979, 48_373}, {981, 48_372}] do
        at = place(start)
        away = put_elem(at, 0, elem(at, 0) + 60.0)

        for {spells, started} <- [{[@pack], false}, {[], true}, {[1], true}] do
          {s, _} = Challenge.unlock(%Challenge{}, id, 0)
          {s, _} = Challenge.arrived(s, 1_000, where(away, spells))
          {s, _} = Challenge.arrived(s, 2_000, where(at, spells))

          assert Map.has_key?(s.active, id) == (started and id == 979),
                 "#{id} under #{inspect(spells)}"

          {s, _} = Challenge.event(s, {:activate, @pathfinder, []}, 3_000, where(at, spells))

          assert Map.has_key?(s.active, id) == started,
                 "#{id} under #{inspect(spells)}, the Pathfinder used"
        end
      end
    end

    test "cannot be started from the log with the pack on, and no other challenge is given up for it" do
      other =
        Enum.find(
          BezgelorData.Store.list(:challenges),
          &(&1.challengeTypeEnum == 2 and &1.id not in [979, 981])
        )

      running = %{id: other.id, type: 2, count: 0, tier: 0, started_at: 0, duration: 600_000}
      {s, _} = Challenge.unlock(%Challenge{active: %{other.id => running}}, 979, 0)

      {refused, _} = Challenge.activate(s, 979, 1_000, where(place(48_373), [@pack]))
      assert Map.keys(refused.active) == [other.id]
      {started, _} = Challenge.activate(s, 979, 1_000, where(place(48_373), []))
      assert Map.has_key?(started.active, 979)
    end

    test "fails when the pack is taken on the way, and goes on without" do
      at = place(48_373)
      {s, _} = Challenge.unlock(%Challenge{}, 979, 0)
      {s, _} = Challenge.arrived(s, 1_000, where(put_elem(at, 0, elem(at, 0) + 60.0), []))
      {s, _} = Challenge.arrived(s, 2_000, where(at, []))
      {s, _} = Challenge.tick(s, 3_000, where(at, []))
      assert Map.has_key?(s.active, 979)
      {s, out} = Challenge.tick(s, 4_000, where(at, [@pack]))
      refute Map.has_key?(s.active, 979)
      assert {:log, :info, "failed 979 (generic_fail)"} in out
    end

    test "the zone tells the challenges what the player is under", %{id: id} do
      {world, instance} = zone = start_zone()
      guid = player(zone, id, 166)
      at = place(48_373)
      {x, y, z} = at

      # The zone's own state, put into Alizar and at the start, before and after the pack.
      started? = fn ->
        state = GenServer.call(Instance.via_tuple(world, instance), :get_state)
        {s, _} = Challenge.unlock(%Challenge{}, 979, 0)
        s = %{s | inside: MapSet.new()}
        p = %{challenges: s, character_id: id, zones: [1242, 1907, 143, 137]}

        state
        |> Map.merge(%{zone_id: 51, player_challenges: %{guid => p}})
        |> put_in([Access.key(:entities), guid, Access.key(:position)], {x, y, z})
        |> PlayerChallenges.tick(fn state, _effect -> state end)
        |> PlayerChallenges.active?(guid, 979)
      end

      assert started?.()
      cast(zone, guid, @pack)
      assert eventually(fn -> @pack in auras(zone, guid) end, 3_000)
      refute started?.()
    end
  end

  test "each side's camp: the marker of its zone" do
    for {escape, location} <- [{13_691, 17_772}, {13_692, 17_771}] do
      assert %{to: %{world_id: 51, position: position}} = ObjectiveTeleports.for_objective(escape)
      assert position == place(location)
    end
  end

  test "the cutscene: once round the tower, with the world in view" do
    viewer = %{guid: 0x2000_0042, position: @at, faction: 166, race: 1}
    packets = Cinematic.packets(TerraformerSelfDestruct.build(viewer), viewer)

    assert [%{spline_id: 10_703}] =
             Enum.filter(packets, &is_struct(&1, World.ServerCinematicCameraSpline))

    refute Enum.any?(packets, &is_struct(&1, World.ServerCinematicActorAdd))
    assert TerraformerSelfDestruct.broken_ms() < TerraformerSelfDestruct.duration_ms()
  end

  # -- helpers ---------------------------------------------------------------------------

  # The effect rows of `spell` that land on a player who casts it on itself in WorldZone `zone`.
  defp landed(spell, zone) do
    {:ok, spell4} = Store.get(:spells, spell)

    player = %{
      guid: 7,
      type: :player,
      faction: 167,
      level: 25,
      reputation: %{},
      auras: [],
      properties: %{},
      position: {0.0, 0.0, 0.0},
      rotation: {0.0, 0.0, 0.0},
      world_zone_id: zone
    }

    target = %{flags: 0x03, unit: player, effects: []}

    {[%{effects: effects}], _actions, _proxies} =
      Enum.reduce(Store.get_spell4_effects(spell), {[target], [], []}, fn row, acc ->
        Caster.run_effect(row, spell4, player, acc, %{effect_id: fn -> 1 end}, %{})
      end)

    for %{entry: row} <- effects, do: row.effectType
  end

  defp place(location) do
    {:ok, l} = Store.get_world_location(location)
    {l.position0, l.position1, l.position2}
  end

  # A player in the Blasted Fields (Whitevale 137, its middle 143).
  defp where(position, spells),
    do: %{zones: [1242, 1907, 143, 137], world_id: 51, position: position, spells: spells}

  # The Dominion's player, with the pack, uses the console.
  defp hack(zone, id) do
    save(id, 5727, 1, [1, 0, 0])
    guid = player(zone, id, 166)
    cast(zone, guid, @pack)
    assert eventually(fn -> @pack in auras(zone, guid) end, 3_000)
    Instance.activate_unit(zone, guid, spawn_unit(zone, @console), :cast, 1)
    assert eventually(fn -> quest(id).objectives == [1, 1, 0] end, 6_000)
    guid
  end

  defp cast(zone, guid, spell),
    do:
      Instance.cast_spell(zone, guid, %{spell4_id: spell, target_id: guid, user_initiated: false})

  defp player(zone, id, faction) do
    guid =
      enter(zone, connection(),
        id: id,
        position: @at,
        character: [level: 25, faction_id: faction, race: 1],
        health: 10_000
      )

    collect_packets(200)
    guid
  end

  defp spawn_unit(zone, creature_id) do
    {:ok, guid} = Instance.spawn_creature(zone, 1, @at)

    :ok =
      Instance.update_creature(zone, guid, fn c ->
        c
        |> Map.put(:entity, %{c.entity | creature_id: creature_id, health: 100, position: @at})
        |> Map.put(:spawn_def, %{faction1: 219, faction2: 219, entity_type: 10})
      end)

    guid
  end

  # One application has three Spell4Effects rows, including the action bar (102519).
  defp pack_effects(zone, guid) do
    for(a <- spell_auras(zone, guid), a.spell4_id == @pack, do: a.effect_id)
    |> Enum.sort()
  end

  defp spell_auras(zone, guid), do: (Instance.spell_state(zone, guid) || %{})[:auras] || []
  defp auras(zone, guid), do: Enum.map(spell_auras(zone, guid), & &1.spell4_id)

  # ServerShowActionBar: the slot, the ActionBarShortcutSet and the unit.
  defp bar(data) do
    {:ok, slot, r} = PacketReader.read_bits(PacketReader.new(data), 4)
    {:ok, set, r} = PacketReader.read_bits(r, 14)
    {:ok, unit, _} = PacketReader.read_uint32(r)
    {slot, set, unit}
  end

  defp objective(quest, id) do
    {:ok, info} = Info.get(quest)
    Enum.find(info.objectives, &(&1.id == id))
  end

  defp save(id, quest, state, objectives),
    do:
      MemoryStore.save_quest(id, %{
        id: quest,
        state: state,
        flags: 2,
        objectives: objectives,
        reset: nil
      })

  defp quest(id, quest \\ 5727), do: get_in(MemoryStore.dump(id), [:quests, quest])

  defp ctx(state, quest, quest_state, objectives) do
    log = %{quests: %{quest => %{state: quest_state, objectives: objectives}}}
    %Context{state: state, z: %{player_info: %{7 => %{quests: log}}}}
  end
end
