defmodule BezgelorWorld.CombatTrainingRoomTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned}]

  def on_signal(:heal_to_full, creature_id, _ctx),
    do: [{:set_health, {:creature_id, creature_id}, {:pct, 100}}]

  def on_signal(:heal_unit, guid, _ctx), do: [{:set_health, guid, {:pct, 100}}]

  def on_signal(:set_health, {creature_id, pct}, _ctx),
    do: [{:set_health, {:creature_id, creature_id}, {:pct, pct}}]

  def on_signal(_name, _data, _ctx), do: :ok
end

defmodule BezgelorWorld.CombatTrainingRoomTest do
  @moduledoc """
  The Combat Training Room (#103): the instance data, its portals and starts,
  and the designed script that credits the Support Training quests' objectives.
  """
  use BezgelorWorld.ScriptCase, async: false

  alias BezgelorData.Instances, as: Data
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Instances
  alias BezgelorWorld.Instances.Rules
  alias BezgelorWorld.Quest
  alias BezgelorWorld.Quest.MemoryStore
  alias BezgelorWorld.CombatTrainingRoomTest.Spawner
  alias BezgelorWorld.Scripts.CombatTrainingRoom
  alias BezgelorWorld.Scripts.CombatTrainingRoom.{Healing, Tanking}

  describe "the instance" do
    test "world 3406 is a valid micro instance with a start per teleporter" do
      doc = Data.for_world(3406)
      assert doc["slug"] == "combat-training-room"
      assert Data.validate(doc) == []
      assert Rules.kind(3406) == :micro
      assert Rules.instanced?(3406)

      # Healing teleporter 71123 arrives at WorldLocation2 50337, Tanking 71124 at 50336.
      assert %{position: {199.89, _, _}, world_location_id: 50337} = Data.start(doc, 71_123)
      assert %{position: {-282.047, _, _}, world_location_id: 50336} = Data.start(doc, 71_124)
    end

    test "the teleporters of Algoroc lead in without a dialog, the room's teleporter out" do
      assert {:ok, %{direction: :enter, world_id: 3406, dialog: false, creature_id: 71_123}} =
               Instances.portal(71_123)

      assert {:ok, %{direction: :enter, world_id: 3406, dialog: false}} = Instances.portal(71_124)
      assert {:ok, %{direction: :exit}} = Instances.portal(70_970)
    end

    test "the Algoroc teleporters are spawned as portals (entity type 14) next to the M.A.C. quest givers" do
      {:ok, %{object_spawns: objects, creature_spawns: creatures}} =
        BezgelorData.Store.get_creature_spawns(51)

      assert Enum.count(objects, &(&1.creature_id in [71_123, 71_124] and &1.entity_type == 14)) ==
               4

      assert Enum.any?(creatures, &(&1.creature_id == 70_962))
    end

    test "the Dominion Tanking teleporter 71103 stands in Deradune and Ellevar beside its sibling 71122" do
      {:ok, %{object_spawns: objects}} = BezgelorData.Store.get_creature_spawns(22)

      sibling =
        for o <- objects,
            o.creature_id == 71_122 and o.entity_type == 14,
            do: List.to_tuple(o.position)

      assert length(sibling) == 2

      # The captured data has no spawn of 71103: the designed spawns place it (where the quests
      # 10037 and 10069 point the player), as portals, one beside each sibling.
      refute Enum.any?(objects, &(&1.creature_id == 71_103))

      designed =
        for d <- BezgelorWorld.DesignedSpawns.for_world(22), d.creature_id == 71_103, do: d

      assert length(designed) == 2
      assert Enum.all?(designed, &(&1.entity_type == 14 and &1.designed))
      assert Enum.sort(Enum.map(designed, & &1.quest_id)) == [10_037, 10_069]

      for d <- designed do
        near =
          Enum.min(for s <- sibling, do: BezgelorCore.AI.distance(List.to_tuple(d.position), s))

        assert near > 1.0 and near < 15.0, "71103 stands #{near} from its sibling"
      end
    end

    # Report 59 (2026-10-22): "two teleporters in front of them, and the one to the left has no
    # effect above it". The room's own structure carries the teleporter the player arrives on
    # (STR_Ship_ShipHand_CombatTraining_001 places PRP_Quest_Teleporter_000.m3), at WorldZone
    # worldLocation2IdExit; the way out is that teleporter, so its unit stands on it, unseen.
    test "each room has exactly one teleporter, the one the player arrives on, and it is the way out" do
      doc = Data.for_world(3406)
      teleporters = [70_970, 71_103, 71_122, 71_123, 71_124]

      rooms = [
        {71_123, 4821, 50_337},
        {71_124, 4819, 50_336},
        {71_122, 4822, 50_338},
        {71_103, 4820, 50_335}
      ]

      for {portal, zone, location} <- rooms do
        %{position: {sx, _, sz}} = Data.start(doc, portal)
        assert {:ok, %{exit_location_id: ^location}} = BezgelorData.Store.get(:zones, zone)

        in_room =
          for %{"position" => [x, _y, z]} = s <- doc["spawns"],
              s["creature_id"] in teleporters,
              :math.sqrt((x - sx) ** 2 + (z - sz) ** 2) < 60.0,
              do: s

        assert [exit] = in_room, "room #{zone}: #{length(in_room)} teleporter units"
        assert exit["creature_id"] == 70_970
        [x, _y, z] = exit["position"]
        assert_in_delta x, sx, 0.01, "room #{zone}: the way out is not on the arrival"
        assert_in_delta z, sz, 0.01, "room #{zone}: the way out is not on the arrival"

        # Shown as the invisible man (Creature2DisplayInfo 21780): the map's teleporter is the one seen.
        assert exit["display_info"] == 21_780

        assert Enum.any?(doc["entrances"], fn e ->
                 e["kind"] == "exit_portal" and e["creature_id"] == 70_970 and
                   e["position"] == exit["position"]
               end)
      end

      assert length(for s <- doc["spawns"], s["creature_id"] in teleporters, do: s) == 4
    end

    test "the training teleporters stand only in Algoroc, Celestion, Deradune and Ellevar; 70970 nowhere outside the room" do
      for world <- [22, 51, 426, 990, 1387],
          {:ok, %{object_spawns: objects, creature_spawns: creatures}} <- [
            BezgelorData.Store.get_creature_spawns(world)
          ] do
        refute Enum.any?(objects ++ creatures, &(&1.creature_id == 70_970)),
               "70970 in world #{world}"
      end

      {:ok, %{object_spawns: algoroc}} = BezgelorData.Store.get_creature_spawns(51)
      {:ok, %{object_spawns: deradune}} = BezgelorData.Store.get_creature_spawns(22)
      count = fn objects, id -> Enum.count(objects, &(&1.creature_id == id)) end
      assert count.(algoroc, 71_123) == 2 and count.(algoroc, 71_124) == 2
      assert count.(deradune, 71_122) == 2 and count.(deradune, 71_103) == 0

      assert count.(algoroc, 71_122) == 0 and count.(deradune, 71_123) == 0 and
               count.(deradune, 71_124) == 0
    end

    test "the instance's spawns carry the creatures' display and faction" do
      defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal)
      mac = Enum.find(defs, &(&1.creature_id == 70_967))
      assert mac.display_info == 37_571 and mac.faction1 == 171
      assert Enum.find(defs, &(&1.creature_id == 71_386)).faction1 == 219
    end

    # Support Training: Tanking (10037, 10069) sends Exile players into the Dominion room, and
    # the Holo-Assailant there (70968) was Exile's Beloved faction 171 (Faction2Relationship 771:
    # 167 -> 171 level 10), so no Exile could hit or taunt it (the bot's objective 19138 stuck at
    # 0/3). The tanking dummies are Friendly To All (219) instead: neutral to both player factions,
    # and fightable because a quest asks for them (Faction.kill_target?/1).
    test "every Holo-Assailant can be hit by a player of either faction" do
      defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal)
      holos = for d <- defs, d.creature_id in [70_968, 70_975, 71_382, 71_386], do: d
      assert length(holos) == 12

      for holo <- holos, faction <- [166, 167] do
        creature = %{type: :creature, faction: holo.faction1, creature_id: holo.creature_id}

        assert BezgelorWorld.Faction.units_hostile?(%{type: :player, faction: faction}, creature),
               "#{holo.creature_id} (faction #{holo.faction1}) cannot be fought by faction #{faction}"
      end
    end
  end

  describe "objectives the script credits" do
    test "the quests' objectives about each training target" do
      assert CombatTrainingRoom.objective_ids(70_967) |> Enum.sort() == [19_143, 19_174]
      assert CombatTrainingRoom.objective_ids(70_975) |> Enum.sort() == [19_170, 19_172]
      assert CombatTrainingRoom.objective_ids(71_386) |> Enum.sort() == [19_307, 19_308]

      # The Dominion rooms' creatures (TargetGroups 14055, 14052 and 14082).
      assert CombatTrainingRoom.objective_ids(70_966) |> Enum.sort() == [19_176, 19_178]
      assert CombatTrainingRoom.objective_ids(70_968) |> Enum.sort() == [19_138, 19_168]
      assert CombatTrainingRoom.objective_ids(71_382) |> Enum.sort() == [19_304, 19_306]
    end

    test "the Support Training quests are those with an objective in the map" do
      assert CombatTrainingRoom.quests() |> Enum.sort() ==
               [10_037, 10_043, 10_069, 10_070, 10_071, 10_072, 10_073, 10_074]
    end

    test "a position is in the room of its nearest WorldLocation2" do
      assert CombatTrainingRoom.room_zone({199.9, -118.0, -242.8}) == 4821
      assert CombatTrainingRoom.room_zone({-282.0, -118.0, -242.8}) == 4819
      assert CombatTrainingRoom.room_zone({200.4, -118.0, 445.8}) == 4822
      assert CombatTrainingRoom.room_zone({-282.2, -118.0, 445.9}) == 4820
    end
  end

  describe "every objective of the map has its units in its room" do
    # Each ActivateEntity objective of the Support Training quests: the units of its TargetGroup
    # that the instance places inside the objective's own WorldLocation2, at least its count
    # (the room's script credits one per heal or taunt, and an audit reads a count as that many units).
    setup do
      spawns = Data.for_world(3406)["spawns"]

      objectives =
        for quest_id <- CombatTrainingRoom.quests(),
            {:ok, info} <- [Quest.Info.get(quest_id)],
            o <- info.objectives,
            o.type == 5 and o.target_group != 0,
            do: o

      {:ok, spawns: spawns, objectives: objectives}
    end

    test "the twelve objectives are found", %{objectives: objectives} do
      assert length(objectives) == 12
    end

    test "each has as many units of its TargetGroup in its place as its count", %{
      spawns: spawns,
      objectives: objectives
    } do
      for o <- objectives do
        places =
          for id <- o.locations,
              {:ok, l} <- [BezgelorData.Store.get_world_location(id)],
              l.worldId == 3406,
              do: l

        in_place =
          Enum.count(spawns, fn s ->
            [x, _y, z] = s["position"]

            o.target_group in Quest.Relations.target_groups(s["creature_id"]) and
              Enum.any?(places, fn l ->
                :math.sqrt((l.position0 - x) ** 2 + (l.position2 - z) ** 2) <= l.radius
              end)
          end)

        assert in_place >= o.count,
               "objective #{o.id} (quest #{o.quest_id}) needs #{o.count} units of TargetGroup #{o.target_group}, the room has #{in_place}"
      end
    end

    test "the Dominion teleporters lead in, each to its room" do
      assert {:ok, %{direction: :enter, world_id: 3406, dialog: false}} = Instances.portal(71_122)
      assert {:ok, %{direction: :enter, world_id: 3406, dialog: false}} = Instances.portal(71_103)
      doc = Data.for_world(3406)
      assert Data.validate(doc) == []
      assert %{position: {_, _, z}, world_location_id: 50_338} = Data.start(doc, 71_122)
      assert_in_delta z, 445.79, 0.01
      assert %{world_location_id: 50_335} = Data.start(doc, 71_103)
    end
  end

  describe "in a zone" do
    @dominion_side {195.0, -118.0, 446.0}

    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)

      zone =
        start_zone(
          scripts: [
            {:map, :all, CombatTrainingRoom, nil},
            {:map, :all, Spawner, nil},
            {:creature, [70_966, 70_967], Healing, nil},
            {:creature, [70_968, 70_975, 71_382, 71_386], Tanking, nil}
          ]
        )

      {:ok, zone: zone}
    end

    defp quest(id, objectives),
      do: %{id: id, state: 1, flags: 0, objectives: objectives, reset: nil}

    defp objective_update(timeout \\ 3_000) do
      assert_receive {:sent, :server_quest_objective_update, data, _}, timeout
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, r} = PacketReader.read_uint32(r)
      {:ok, completed, _} = PacketReader.read_uint32(r)
      %{quest_id: quest_id, index: index, completed: completed}
    end

    test "arriving in the Tanking room (x < 0) enters WorldZone 4819", %{zone: zone} do
      # "Support Training: Tanking" (10070): 19169 is EnterZone 4819.
      MemoryStore.save_quest(7701, quest(10_070, [0, 0, 0]))
      enter(zone, connection(), position: {-282.0, -118.0, -242.8}, character: %{level: 6})
      assert %{quest_id: 10_070, index: 0, completed: 1} = objective_update()
    end

    test "arriving in the Healing room (x > 0) enters WorldZone 4821", %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_043, [0, 0]))
      enter(zone, connection(), position: {199.9, -118.0, -242.8}, character: %{level: 6})
      assert %{quest_id: 10_043, index: 0, completed: 1} = objective_update()
    end

    test "arriving in the Dominion rooms enters WorldZones 4822 and 4820", %{zone: zone} do
      # "Support Training: Healing" (10073): 19175 is EnterZone 4822.
      MemoryStore.save_quest(7701, quest(10_073, [0, 0]))
      enter(zone, connection(), position: {199.9, -118.0, 445.8}, character: %{level: 6})
      assert %{quest_id: 10_073, index: 0, completed: 1} = objective_update()
    end

    # GitHub #1331 (reports 1182, 1799): one M.A.C. was hurt again after each heal and could be healed four times.
    test "the four M.A.C.s of the Dominion Healing room are healed to full, each once: the objective is done",
         %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_073, [1, 0]))
      enter(zone, connection(), position: @dominion_side, character: %{level: 6})
      macs = four_macs(zone)

      for {mac, n} <- Enum.with_index(macs, 1) do
        assert hurt?(zone, mac)
        heal(zone, mac)
        assert %{quest_id: 10_073, index: 1, completed: ^n} = objective_update()

        # He stays healed through the next checks, and healing him again counts for nothing.
        heal(zone, mac)
        refute_receive {:sent, :server_quest_objective_update, _, _}, 1_500
        refute hurt?(zone, mac)
      end

      assert eventually(
               fn -> match?(%{state: 2}, MemoryStore.dump(7701).quests[10_073]) end,
               2_000
             )

      assert Enum.all?(macs, &(not hurt?(zone, &1)))
      assert script_errors(zone) == []
    end

    test "a heal counts for everybody in the room, and a M.A.C. healed before is hurt again for one who comes later",
         %{zone: zone} do
      for id <- [7702, 7703], do: MemoryStore.reset(id)
      on_exit(fn -> for id <- [7702, 7703], do: MemoryStore.reset(id) end)
      for id <- 7701..7703, do: MemoryStore.save_quest(id, quest(10_073, [1, 0]))

      for id <- [7701, 7702],
          do: enter(zone, connection(), id: id, position: @dominion_side, character: %{level: 6})

      [first, second | rest] = four_macs(zone)

      for mac <- [first, second], do: heal(zone, mac)
      assert eventually(fn -> healed(7701) == 2 and healed(7702) == 2 end, 4_000)
      refute hurt?(zone, first)

      # The third needs four like everybody: the two that are healed are hurt again for them.
      enter(zone, connection(), id: 7703, position: @dominion_side, character: %{level: 6})
      assert eventually(fn -> hurt?(zone, first) and hurt?(zone, second) end, 4_000)

      heal(zone, first)
      assert eventually(fn -> healed(7703) == 1 end, 4_000)
      # He has counted for the other two.
      assert healed(7701) == 2 and healed(7702) == 2

      for mac <- [second | rest], do: heal(zone, mac)
      assert eventually(fn -> Enum.all?(7701..7703, &(healed(&1) == 4)) end, 4_000)
      assert script_errors(zone) == []
    end

    test "the quest taken again in the same room can be done again", %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_073, [1, 0]))
      player = enter(zone, connection(), position: @dominion_side, character: %{level: 6})
      macs = four_macs(zone)
      for mac <- macs, do: heal(zone, mac)
      assert eventually(fn -> healed(7701) == 4 end, 4_000)

      {:ok, _} = Instance.quest_command(zone, player, {:reset, 10_073})
      {:ok, _} = Instance.quest_command(zone, player, {:add, 10_073})
      assert eventually(fn -> Enum.all?(macs, &hurt?(zone, &1)) end, 4_000)
    end

    test "a Dominion Holo-Assailant hit credits the taunt objective of the Dominion quests", %{
      zone: zone
    } do
      MemoryStore.save_quest(7701, quest(10_037, [1, 0, 0]))

      player =
        enter(zone, connection(), position: {-270.0, -118.0, 446.0}, character: %{level: 6})

      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_968, {-256.0, -118.0, 446.0}}])

      [assailant] =
        creatures_of(zone, 70_968, {-256.0, -118.0, 446.0}, 20.0) |> Enum.map(& &1.entity.guid)

      damage(zone, assailant, player, 5)
      assert %{quest_id: 10_037, index: 1, completed: 1} = objective_update()
    end

    test "a Holo-Assailant hit credits the taunt objective once, then again after it forgot", %{
      zone: zone
    } do
      MemoryStore.save_quest(7701, quest(10_070, [1, 0, 0]))

      player =
        enter(zone, connection(), position: {-270.0, -118.0, -243.0}, character: %{level: 6})

      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_975, {-256.0, -118.0, -243.0}}])

      [assailant] =
        creatures_of(zone, 70_975, {-256.0, -118.0, -243.0}, 20.0) |> Enum.map(& &1.entity.guid)

      damage(zone, assailant, player, 5)
      assert %{quest_id: 10_070, index: 1, completed: 1} = objective_update()

      # Hits while it is engaged don't count.
      damage(zone, assailant, player, 5)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 1_200

      # 2.5 s after the first, it has forgotten: the next hit counts.
      Process.sleep(1_800)
      damage(zone, assailant, player, 5)
      assert %{quest_id: 10_070, index: 1, completed: 2} = objective_update()
    end

    test "M.A.C. is hurt, and healed to full he credits the healing objective and stays healed",
         %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_043, [1, 0]))
      enter(zone, connection(), position: {195.0, -118.0, -243.0}, character: %{level: 6})
      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_967, {205.0, -118.0, -243.0}}])

      assert eventually(
               fn ->
                 case creatures_of(zone, 70_967, {205.0, -118.0, -243.0}, 20.0) do
                   [mac] -> mac.entity.health < mac.entity.max_health * 0.3
                   _ -> false
                 end
               end,
               3_000
             )

      :ok = trigger(zone, "Spawner", :on_signal, [:heal_to_full, 70_967])
      assert %{quest_id: 10_043, index: 1, completed: 1} = objective_update()

      refute_receive {:sent, :server_quest_objective_update, _, _}, 2_500
      assert [mac] = creatures_of(zone, 70_967, {205.0, -118.0, -243.0}, 20.0)
      assert mac.entity.health == mac.entity.max_health
    end

    # The room's four, as the instance places them (combat-training-room.json, mac-dominion-1 to 4).
    defp four_macs(zone) do
      for {x, z} <- [{214.9, 445.8}, {214.9, 439.8}, {214.9, 451.8}, {220.9, 445.8}],
          do: :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_966, {x, -118.0, z}}])

      macs =
        for mac <- creatures_of(zone, 70_966, {214.9, -118.0, 445.8}, 20.0), do: mac.entity.guid

      assert length(macs) == 4
      assert eventually(fn -> Enum.all?(macs, &hurt?(zone, &1)) end, 3_000)
      macs
    end

    defp heal(zone, mac), do: :ok = trigger(zone, "Spawner", :on_signal, [:heal_unit, mac])

    defp hurt?(zone, mac) do
      %{entity: %{health: health, max_health: max}} = Instance.get_creature(zone, mac)
      health < max * 0.3
    end

    defp healed(id), do: Enum.at(MemoryStore.dump(id).quests[10_073].objectives, 1)
  end

  describe "a Medic in the Healing room" do
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)

      zone =
        start_zone(
          scripts: [
            {:map, :all, CombatTrainingRoom, nil},
            {:map, :all, Spawner, nil},
            {:creature, [70_966, 70_967], Healing, nil}
          ]
        )

      {:ok, zone: zone}
    end

    # Report 58 (2026-10-22): the probes healed the Medic and not M.A.C. Mending Probes (25530)
    # puts its HoT (41334) on the allies in its square round the caster; M.A.C. due east on the
    # caster's own z (as the room's M.A.C.s stand on the arrival's z) is in it, its ticks heal a
    # creature, and M.A.C. healed to full by them credits "heal M.A.C. to full health" (10043
    # objective 1).
    test "Mending Probes heals M.A.C. to full and credits the healing objective", %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_043, [1, 0]))

      medic =
        enter(zone, connection(),
          position: {200.0, -118.0, -243.0},
          character: %{level: 6, class: 4}
        )

      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_967, {206.0, -118.0, -243.0}}])

      assert eventually(
               fn -> match?([_], creatures_of(zone, 70_967, {206.0, -118.0, -243.0}, 5.0)) end,
               3_000
             )

      # Nearly full, so that the first ticks fill him (the Healing script hurts him to 25% first).
      Process.sleep(300)
      :ok = trigger(zone, "Spawner", :on_signal, [:set_health, {70_967, 97}])

      BezgelorWorld.Zone.Instance.cast_spell(zone, medic, %{
        spell4_base_id: 25_530,
        target_id: medic,
        client_cast_id: 1
      })

      assert %{quest_id: 10_043, index: 1, completed: 1} = objective_update(8_000)
    end
  end

  test "Creatures.heal restores a living creature up to its maximum and refuses the dead" do
    alias BezgelorWorld.Zone.Creatures
    {:ok, guid, cs} = spawn_template_creature()
    cs = Creatures.update(cs, guid, &put_in(&1.entity.health, 10))
    {health, cs} = Creatures.heal(cs, guid, 5)
    assert health == 15
    {health, _cs} = Creatures.heal(cs, guid, 1_000_000)
    assert health == cs.creatures[guid].entity.max_health
    assert {nil, _} = Creatures.heal(cs, 123, 5)
  end

  defp spawn_template_creature do
    alias BezgelorWorld.Zone.Creatures
    cs = Creatures.new(950_000 + System.unique_integer([:positive]))

    {{:ok, guid}, cs} =
      Creatures.spawn_dynamic(cs, %{
        creature_id: 70_967,
        position: [0.0, 0.0, 0.0],
        faction1: 171,
        faction2: 171
      })

    {:ok, guid, cs}
  end
end
