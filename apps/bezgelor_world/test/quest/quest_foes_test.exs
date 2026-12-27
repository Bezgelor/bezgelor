defmodule BezgelorWorld.Quest.QuestFoesTest do
  @moduledoc """
  Quest foes (`BezgelorWorld.Quest.Foes`, `BezgelorWorld.Zone.QuestFoes`, bez-wcfo): a kill objective
  whose target the player's own side cannot fight turns the target hostile while the objective is
  active. "The Face of Justice" (6591): confront Pyrius Octavian (51440, Faction2 170 "Dominion NPC"),
  then bring him to justice; the Black Hood Infiltrators of 3834 (Faction2 170, after two steps at
  their marker) are the same shape.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.{CombatCase, CreatureViewers, DesignedSpawns, Faction}
  alias BezgelorWorld.DayOne.Knowledge
  alias BezgelorWorld.Quest.{Foes, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Script.Registry
  alias BezgelorWorld.Spell.Unit
  alias BezgelorWorld.Zone.{Creatures, Instance, InstanceSupervisor, QuestFoes}

  @character_id 4748
  @pyrius 51_440
  @specialist 37_723
  @redacted_3752 1_378
  @dominion 166
  @exile 167
  @dominion_npc 170

  defp log(quest_id, objectives),
    do: QuestLog.new([%{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}])

  defp player(faction), do: %{faction: faction, reputation: %{}}

  defp pyrius_def do
    {:ok, info} = Info.get(6591)
    assert info.objectives |> Enum.at(3) |> Map.get(:data) == @pyrius
    Enum.find(DesignedSpawns.for_world(22), &(&1.creature_id == @pyrius))
  end

  describe "which units a quest log needs turned (Quest.Foes)" do
    test "6591: the kill waits for the confrontation, then wants Pyrius" do
      # find, confront, (hidden optional talk), kill
      assert Foes.wanted(log(6591, [1, 0, 0, 0])) == MapSet.new()
      assert Foes.wanted(log(6591, [1, 1, 0, 0])) == MapSet.new([@pyrius])
      # done: nothing more to turn
      assert Foes.wanted(log(6591, [1, 1, 1, 1])) == MapSet.new()
    end

    test "6591: the confrontation still turns Pyrius (a quest of the scan-then-kill shape)" do
      # The guard of the scan rule: the earlier 16170 is an ActivateEntity of the very creature the
      # kill counts, so the kill waits for it (`Foes.awaits_activation?/5`).
      {:ok, info} = Info.get(6591)
      earlier = Enum.at(info.objectives, 1)
      assert Info.field(info, :questPlayerFactionEnum) == 1
      assert earlier.type == 5
      assert @pyrius in Foes.activation_targets(earlier)
    end

    test "7658: the specialists are no foes until the scan step of 13944 is done" do
      # Scan first, then kill: 13958 (KillCreature 37723) must not turn the specialists while the
      # earlier 13944 (ActivateEntity 37723) is open (player report 2677).
      assert Foes.wanted(log(7658, [0, 0])) == MapSet.new()
      assert Foes.wanted(log(7658, [1, 0])) == MapSet.new([@specialist])
    end

    test "a kill with no earlier activation of the same creature still turns at accept" do
      # 3752 (Dominion, untitled): one KillCreature, so the unit turns from the accept.
      assert Foes.wanted(log(3752, [0])) == MapSet.new([@redacted_3752])
    end

    test "3834: the Black Hood Infiltrators are wanted after the two steps at the marker" do
      assert Foes.wanted(log(3834, [1, 0, 0])) == MapSet.new()
      assert Foes.wanted(log(3834, [1, 1, 0])) == MapSet.new([13_526, 13_527])
    end

    test "5080: Agent Lazilo and Agent Zero are turned by their script, after their talk" do
      assert Foes.wanted(log(5080, [1, 0])) == MapSet.new()
      assert Registry.scripted_turn?(20_305) and Registry.scripted_turn?(20_306)
      refute Registry.scripted_turn?(@pyrius)
      # friends until then, whatever content asks for their kill
      agent = %{type: :creature, faction: 171, creature_id: 20_306}
      refute Faction.units_hostile?(Map.put(player(@exile), :type, :player), agent)
    end

    test "a quest for both sides is left alone (9258, the Dominion Ultrabot)" do
      {:ok, info} = Info.get(9258)
      assert Info.field(info, :questPlayerFactionEnum) == 2
      assert Foes.wanted(log(9258, [0])) == MapSet.new()
    end

    test "Pyrius needs turning for a Dominion player, not for an Exile, and not once turned" do
      pyrius = %{faction: @dominion_npc, creature_id: @pyrius}
      assert Foes.turn?(player(@dominion), pyrius)
      refute Foes.turn?(player(@exile), pyrius)
      refute Foes.turn?(player(@dominion), %{pyrius | faction: Foes.turned_faction()})
    end

    test "a quest giver is never turned (Pyrius the giver, 30256)" do
      refute Foes.turn?(player(@dominion), %{faction: @dominion_npc, creature_id: 30_256})
    end

    test "a captive the player frees is never turned, and is no target of 3797's kill group (12537)" do
      # "Securing the Area" (3797, Exile) kills yetis and grimspores through group 1177, which
      # nests a type 9 group holding the Captive Exile Soldier 12537 of 3781. That group stands for
      # nothing (`BezgelorData.UnitNameGroups`); the yetis and grimspores are in its type 1 groups.
      {:ok, info} = Info.get(3797)
      targets = Enum.flat_map(info.objectives, &Foes.targets/1)
      refute 12_537 in targets

      # Yeti Frostclaw, Yeti Snowstalker, Rootbrute Grimspore, Rootbrute Deathcap.
      for id <- [12_844, 11_945, 12_212, 12_213], do: assert(id in targets, "creature #{id}")
      refute Foes.turn?(player(@exile), %{faction: 219, creature_id: 12_537})
    end

    test "the level 1-15 quests of this shape" do
      # One-side quests whose kill objective counts a creature a player of that side cannot fight
      # by its Creature2 faction (and that is no service NPC).
      found =
        for q <- Store.list(:quests),
            (Map.get(q, :conLevel) || 0) in 1..15,
            id = Map.get(q, :id) || Map.get(q, :ID),
            {:ok, info} <- [Info.get(id)],
            enum = Info.field(info, :questPlayerFactionEnum),
            enum in [0, 1],
            side = if(enum == 1, do: @dominion, else: @exile),
            o <- info.objectives,
            target <- Foes.targets(o),
            {:ok, c} <- [Store.get_creature_full(target)],
            Foes.turn?(player(side), %{faction: Map.get(c, :factionId) || 0, creature_id: target}),
            uniq: true,
            do: id

      # 6591 is the one in the levelling scope; 3012, 3752 and 3834 are untitled rows (3555 and a developer's test
      # quest, 3731, have a kill cluster step that names no unit). 3943 (type 16) and 9475 (type 8) name a TargetGroup of type 9, a creature
      # list, which the foes now read (the Truthbound cultists' 5397 found the same gap).
      # 3166's Firewalker Jarrok and 8833's Astrovoid Prisoners (Friendly To All) are held until
      # the cage is opened or the simulation booted (`Faction.kill_target?/1`), so they are foes
      # to turn once freed.
      assert Enum.sort(found) == [3012, 3166, 3752, 3834, 3943, 6591, 8833, 9475]
    end

    test "every quest the scan-first rule holds back, in the whole client table" do
      # The shape the rule reads: a kill of creature C whose quest has an earlier, unfinished
      # objective that asks the player to activate, use or scan C. Checked over every quest of one
      # side at the accept, where nothing is done yet. Only 7658's specialists change: they are the
      # player's own side's, so the kill had turned them at the accept before this rule. The other
      # three hold creatures the player fights anyway (faction 978; the officer 18906 of 4950 is a
      # Dominion unit an Exile already fights), so no turn was ever theirs to make. 6591 is in the shape as well (its
      # confrontation 16170 of group 6299, the sequential step before the kill), which the rule
      # agrees with; the sweep above finds it because its kill objective is only active once the
      # confrontation is done.
      held = held_by_earlier_activation()

      turned =
        for %{quest: quest, creature: creature, enum: enum} <- held,
            {:ok, c} = Store.get_creature_full(creature),
            Foes.turn?(
              player(if enum == 1, do: @dominion, else: @exile),
              %{faction: Map.get(c, :factionId) || 0, creature_id: creature}
            ),
            uniq: true,
            do: quest

      assert Enum.sort(turned) == [7658]

      assert held |> Enum.map(& &1.quest) |> Enum.uniq() |> Enum.sort() == [
               4950,
               7658,
               7964,
               8044
             ]

      # The step 7658 waits for is the scan (ActivateEntity of the specialists); 4950's is a
      # VirtualCollect of the officer's codes, 7964's and 8044's an ActivateEntity of the missing
      # brother or lover.
      assert Enum.sort(for(%{quest: 7658, earlier_type: t} <- held, uniq: true, do: t)) == [5]

      # None is the shape the rule must not touch, an activation meant to happen while the unit is
      # already hostile: every earlier step is an activation in the sense of `matches?/3`, of a unit
      # the player activates, uses or scans rather than fights.
      for %{quest: quest, earlier_type: type} <- held,
          do: assert(type in Foes.activation_types(), "#{quest}")
    end
  end

  # `%{quest, enum, creature, earlier_type}` for every quest of one side whose kill objective names a
  # creature an earlier, unfinished objective of the same quest activates, uses or scans.
  defp held_by_earlier_activation do
    for q <- Store.list(:quests),
        enum = Map.get(q, :questPlayerFactionEnum),
        enum in [0, 1],
        quest = Map.get(q, :id) || Map.get(q, :ID),
        {:ok, info} <- [Info.get(quest)],
        log = log(quest, List.duplicate(0, length(info.objectives))),
        {o, i} <- Enum.with_index(info.objectives),
        o.type in Foes.kill_types(),
        QuestLog.objective_active?(log, quest, i),
        creature <- Foes.targets(o),
        {a, j} <- Enum.with_index(info.objectives),
        j < i,
        a.type in Foes.activation_types(),
        creature in Foes.activation_targets(a),
        do: %{quest: quest, enum: enum, creature: creature, earlier_type: a.type}
  end

  describe "the zone turns them (Zone.QuestFoes)" do
    setup do
      {1, cs} = Creatures.load_spawns(Creatures.new(22), spawns: [pyrius_def()])
      [c] = Map.values(cs.creatures)
      {x, y, z} = c.entity.position
      guid = EntityId.player(@character_id)

      state = %{
        zone_creatures: cs,
        player_info: %{
          guid => %{character: %{faction_id: @dominion}, quests: log(6591, [1, 1, 0, 0])}
        },
        entities: %{guid => %Entity{guid: guid, type: :player, position: {x + 3.0, y, z}}}
      }

      {:ok, state: state, unit: c.entity.guid, player: guid}
    end

    test "Pyrius turns to Hates Player, can be fought and fights the player", %{
      state: state,
      unit: unit,
      player: pg
    } do
      refute Faction.units_hostile?(
               Map.put(player(@dominion), :type, :player),
               Unit.from_creature(state.zone_creatures.creatures[unit])
             )

      state = QuestFoes.sync(state, pg)
      c = state.zone_creatures.creatures[unit]
      assert c.entity.faction == 218
      assert c.spawn_def.faction1 == 218 and c.spawn_def.faction2 == 218

      assert Faction.units_hostile?(
               Map.put(player(@dominion), :type, :player),
               Unit.from_creature(c)
             )

      assert c.ai.state == :combat and c.ai.target_guid == pg

      # once is enough: a second sync changes nothing
      assert QuestFoes.sync(state, pg) == state
    end

    test "before the confrontation nothing turns", %{state: state, unit: unit, player: pg} do
      state = put_in(state.player_info[pg].quests, log(6591, [1, 0, 0, 0]))

      assert QuestFoes.sync(state, pg).zone_creatures.creatures[unit].entity.faction ==
               @dominion_npc
    end

    test "a respawned Pyrius stays turned while the kill is wanted, else takes its faction back",
         %{state: state, unit: unit, player: pg} do
      state = QuestFoes.sync(state, pg)
      assert QuestFoes.respawned(state, unit).zone_creatures.creatures[unit].entity.faction == 218

      state = put_in(state.player_info[pg].quests, log(6591, [1, 1, 1, 1]))
      c = QuestFoes.respawned(state, unit).zone_creatures.creatures[unit]
      assert c.entity.faction == @dominion_npc and c.spawn_def.faction1 == @dominion_npc
      refute Map.has_key?(c, :turned_from)
    end
  end

  describe "in a Deradune instance (world 22)" do
    setup do
      instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
      {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(22, instance_id)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {22, instance_id}}
    end

    defp fake_connection do
      test = self()

      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)
    end

    test "confronting Pyrius (6591) turns him, and the player can fight him", %{zone: zone} do
      MemoryStore.save_quest(@character_id, %{
        id: 6591,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0, 0],
        reset: nil
      })

      [x, y, z] = pyrius_def().position

      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 7,
        position: {x + 2.0, y, z},
        rotation: {0.0, 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      character = %{
        id: @character_id,
        class: 1,
        race: 1,
        level: 7,
        total_xp: 8920,
        faction_id: @dominion
      }

      conn = fake_connection()
      :ok = Instance.enter(zone, player, character, conn)
      guid = player.guid

      [pyrius] =
        for c <- Instance.creatures_in_range(zone, {x, y, z}, 5.0),
            c.entity.creature_id == @pyrius,
            do: c.entity.guid

      # (The connection process keeps the viewer rows; the test's stands in for it.)
      CreatureViewers.add(pyrius, conn)

      assert Instance.get_creature(zone, pyrius).entity.faction == @dominion_npc

      Instance.activate_unit(zone, guid, pyrius, :cast)
      Process.sleep(Knowledge.activate_cast_time(@pyrius) + 300)

      c = Instance.get_creature(zone, pyrius)
      assert c.entity.faction == 218

      assert Faction.units_hostile?(
               Map.put(player(@dominion), :type, :player),
               Unit.from_creature(c)
             )

      assert_receive {:sent, :server_entity_faction, data}, 1_000
      {:ok, ^pyrius, r} = PacketReader.read_uint32(PacketReader.new(data))
      assert {:ok, 218, _} = PacketReader.read_bits(r, 14)

      # ... and bringing him to justice completes the kill objective (index 3)
      assert {:ok, :killed, _} = Instance.damage_creature(zone, pyrius, guid, 1_000_000)
      assert objective_updated?(6591, 3)
    end

    # bez-wcfo: the confrontation is an activation of Pyrius, which spends him for the activate
    # objective; the kill that follows is still his, so the player keeps him in view and can hit him.
    test "after the confrontation Pyrius stays in view, and a cast of the player's hits him", %{
      zone: zone
    } do
      MemoryStore.save_quest(@character_id, %{
        id: 6591,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0, 0],
        reset: nil
      })

      [x, y, z] = pyrius_def().position
      # A Dominion warrior three metres from him, facing him (Sword Strike, Spell4Base 35927).
      player = %Entity{
        guid: EntityId.player(@character_id),
        type: :player,
        name: "Tester",
        level: 7,
        position: {x + 3.0, y, z},
        rotation: {yaw_toward({x + 3.0, y, z}, {x, y, z}), 0.0, 0.0},
        health: 600,
        max_health: 600
      }

      character = %{
        id: @character_id,
        class: 1,
        race: 1,
        level: 7,
        total_xp: 8920,
        faction_id: @dominion
      }

      conn = fake_connection()
      :ok = Instance.enter(zone, player, character, conn)
      guid = player.guid

      [pyrius] =
        for c <- Instance.creatures_in_range(zone, {x, y, z}, 5.0),
            c.entity.creature_id == @pyrius,
            do: c.entity.guid

      CreatureViewers.add(pyrius, conn)

      Instance.activate_unit(zone, guid, pyrius, :cast)
      Process.sleep(Knowledge.activate_cast_time(@pyrius) + 300)

      refute MapSet.member?(Instance.hidden_units(zone, guid), pyrius)
      assert Instance.get_creature(zone, pyrius).entity.faction == Foes.turned_faction()

      # One cast, which he may not deflect (33, 101: the 5 % that every creature has).
      :ok =
        Instance.update_creature(zone, pyrius, fn c ->
          %{c | entity: Map.put(c.entity, :properties, %{33 => 0.0, 101 => 0.0})}
        end)

      health = Instance.get_creature(zone, pyrius).entity.health

      Instance.cast_spell(zone, guid, %{
        spell4_base_id: 35_927,
        target_id: pyrius,
        client_cast_id: 1
      })

      CombatCase.eventually(
        fn -> Instance.get_creature(zone, pyrius).entity.health < health end,
        5_000,
        "the cast did not hit Pyrius after the confrontation"
      )
    end

    # Forward is (-sin yaw, -cos yaw) (Spell.Summons): the yaw that faces `to` from `from`.
    defp yaw_toward({fx, _, fz}, {tx, _, tz}), do: :math.atan2(-(tx - fx), -(tz - fz))

    defp objective_updated?(quest_id, index) do
      receive do
        {:sent, :server_quest_objective_update, data} ->
          {:ok, q, r} = PacketReader.read_bits(PacketReader.new(data), 15)
          {:ok, i, _} = PacketReader.read_uint32(r)
          if {q, i} == {quest_id, index}, do: true, else: objective_updated?(quest_id, index)
      after
        1_000 -> false
      end
    end
  end
end
