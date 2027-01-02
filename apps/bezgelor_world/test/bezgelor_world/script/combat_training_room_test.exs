defmodule BezgelorWorld.CombatTrainingRoomTest.Spawner do
  @moduledoc false
  use BezgelorWorld.Script

  @impl true
  def on_signal(:spawn, {creature_id, {x, y, z}}, _ctx),
    do: [{:spawn, creature_id, {x / 1, y / 1, z / 1}, tag: :spawned}]

  def on_signal(:heal_to_full, creature_id, _ctx),
    do: [{:set_health, {:creature_id, creature_id}, {:pct, 100}}]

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
  alias BezgelorWorld.Scripts.CombatTrainingRoom.{Assailant, Healing, Tanking}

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
      assert Enum.find(defs, &(&1.creature_id == 71_386)).faction1 == 218
    end

    # Support Training: Tanking (10037, 10069) sends Exile players into the Dominion room, and
    # the Holo-Assailant there (70968) was Exile's Beloved faction 171 (Faction2Relationship 771:
    # 167 -> 171 level 10), so no Exile could hit or taunt it (the bot's objective 19138 stuck at
    # 0/3). The tanking dummies are of faction 218 instead, hostile to both player factions (a retail
    # recording shows their names in red).
    test "every Holo-Assailant can be hit by a player of either faction" do
      defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal)
      holos = for d <- defs, d.creature_id in [70_968, 70_975, 71_382, 71_386], do: d
      assert length(holos) == 24

      for holo <- holos, faction <- [166, 167] do
        creature = %{type: :creature, faction: holo.faction1, creature_id: holo.creature_id}

        assert BezgelorWorld.Faction.units_hostile?(%{type: :player, faction: faction}, creature),
               "#{holo.creature_id} (faction #{holo.faction1}) cannot be fought by faction #{faction}"
      end
    end
  end

  # From the recording of retail's Exile room (docs/design/designed-values.md, "Combat Training Room (#103)").
  describe "the fights of the Healing rooms (#1331)" do
    for {room, mac, holo, hostile_to} <- [
          {"Exile", 70_967, 71_005, 167},
          {"Dominion", 70_966, 71_004, 166}
        ] do
      test "#{room}: twelve M.A.C.s, each paired with a Holo-Assailant of his own" do
        defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal)
        # (x > 0: the Tanking rooms have M.A.C.s too)
        macs = for %{position: [x | _]} = d <- defs, d.creature_id == unquote(mac), x > 0, do: d
        holos = for d <- defs, d.creature_id == unquote(holo), do: d
        assert length(macs) == 12 and length(holos) == 12

        world = BezgelorWorld.Zone.Creatures.new(3406)
        {_count, cs} = BezgelorWorld.Zone.Creatures.load_spawns(world, spawns: macs ++ holos)
        marked = cs |> BezgelorWorld.Zone.Sparring.mark() |> BezgelorWorld.Zone.Creatures.list()
        ids = Map.new(marked, &{&1.entity.guid, &1.entity.creature_id})
        partners = Map.new(marked, &{&1.entity.guid, Map.get(&1, :spar_partner)})
        assert map_size(partners) == 24

        for {guid, partner} <- partners do
          assert partners[partner] == guid,
                 "#{guid} and #{inspect(partner)} are not each other's partner"

          assert ids[partner] != ids[guid]
        end
      end

      test "#{room}: the Holo-Assailants can be fought by the room's faction, and come back" do
        defs = BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal)

        for holo <- defs, holo.creature_id == unquote(holo) do
          unit = %{type: :creature, faction: holo.faction1, creature_id: holo.creature_id}

          assert BezgelorWorld.Faction.units_hostile?(
                   %{type: :player, faction: unquote(hostile_to)},
                   unit
                 )

          assert holo.respawn_time_ms == 7_600
        end
      end
    end
  end

  # From the recording of retail's Exile Tanking room (the same section).
  describe "the fights of the Tanking rooms" do
    for {room, mac, blue, red, side} <- [
          {"Exile", 70_967, 70_975, 71_386, -1},
          {"Dominion", 70_966, 70_968, 71_382, 1}
        ] do
      test "#{room}: twelve M.A.C.s, each paired with a level 6 Holo-Assailant, six of them Tenacious" do
        # (the rooms: Tanking x < 0, the Dominion's z > 0)
        defs =
          for d <- BezgelorWorld.Zone.InstanceHooks.spawn_defs(Data.for_world(3406), :normal),
              [x, _y, z] = d.position,
              x < 0 and z * unquote(side) > 0,
              d.creature_id in [unquote(mac), unquote(blue), unquote(red)],
              do: d

        assert Enum.frequencies_by(defs, & &1.creature_id) ==
                 %{unquote(mac) => 12, unquote(blue) => 6, unquote(red) => 6}

        world = BezgelorWorld.Zone.Creatures.new(3406)
        {_count, cs} = BezgelorWorld.Zone.Creatures.load_spawns(world, spawns: defs)
        marked = cs |> BezgelorWorld.Zone.Sparring.mark() |> BezgelorWorld.Zone.Creatures.list()
        ids = Map.new(marked, &{&1.entity.guid, &1.entity.creature_id})

        for c <- marked do
          assert c.entity.level == 6
          partner = Map.get(c, :spar_partner)
          assert unquote(mac) in [ids[partner], ids[c.entity.guid]]
          assert ids[partner] != ids[c.entity.guid]
        end

        for d <- defs, d.creature_id != unquote(mac), do: assert(d.respawn_time_ms == 7_600)
      end
    end
  end

  # Recording of the Exile Healing room: "Group Roles - Healer" shows on arrival (1:08).
  test "arriving in a room sends its Group Roles tutorial: Healer 365, Tank 366" do
    for {position, tutorial} <- [
          {{199.9, -118.0, -242.8}, 365},
          {{200.4, -118.0, 445.8}, 365},
          {{-282.0, -118.0, -242.8}, 366},
          {{-282.2, -118.0, 445.9}, 366}
        ] do
      assert BezgelorWorld.Lore.Tutorials.known?(tutorial)

      actions =
        CombatTrainingRoom.on_add_to_map(%{type: :player, guid: 7, position: position}, nil)

      assert for({:tutorial, 7, id} <- actions, do: id) == [tutorial]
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
    setup do
      MemoryStore.reset(7701)
      on_exit(fn -> MemoryStore.reset(7701) end)

      zone =
        start_zone(
          scripts: [
            {:map, :all, CombatTrainingRoom, nil},
            {:map, :all, Spawner, nil},
            {:creature, [70_966, 70_967], Healing, nil},
            {:creature, [71_004, 71_005], Assailant, nil},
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

    test "M.A.C. of the Dominion Healing room is healed to full four times: the objective is done",
         %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_073, [1, 0]))
      enter(zone, connection(), position: {195.0, -118.0, 446.0}, character: %{level: 6})
      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_966, {205.0, -118.0, 446.0}}])

      for n <- 1..4 do
        assert eventually(
                 fn ->
                   case creatures_of(zone, 70_966, {205.0, -118.0, 446.0}, 20.0) do
                     [mac] -> mac.entity.health < mac.entity.max_health * 0.3
                     _ -> false
                   end
                 end,
                 3_000
               )

        :ok = trigger(zone, "Spawner", :on_signal, [:heal_to_full, 70_966])
        assert %{quest_id: 10_073, index: 1, completed: ^n} = objective_update()
      end
    end

    test "M.A.C. healed to full: one credit, his own assailant dies, the other one and his health stay",
         %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_074, [1, 0]))
      enter(zone, connection(), position: {195.0, -118.0, 446.0}, character: %{level: 6})

      for {id, x} <- [{70_966, 205.0}, {71_004, 208.0}, {71_004, 225.0}],
          do: :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {id, {x, -118.0, 446.0}}])

      mac = fn -> zone |> creatures_of(70_966, {205.0, -118.0, 446.0}, 1.0) |> hd() end

      alive = fn x ->
        Enum.count(creatures_of(zone, 71_004, {x, -118.0, 446.0}, 1.0), &(&1.ai.state != :dead))
      end

      share = fn c -> c.entity.health / c.entity.max_health end

      # The fight costs him health, down to the floor and no further.
      assert eventually(fn -> share.(mac.()) < 0.13 end, 5_000)
      Process.sleep(2_200)
      assert_in_delta share.(mac.()), 0.12, 0.01
      assert alive.(208.0) == 1

      :ok = trigger(zone, "Spawner", :on_signal, [:heal_to_full, 70_966])
      assert %{quest_id: 10_074, index: 1, completed: 1} = objective_update()
      assert eventually(fn -> alive.(208.0) == 0 end, 2_000)
      assert alive.(225.0) == 1

      # (this assailant, a script's spawn, does not come back)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 3_200
      assert share.(mac.()) == 1.0
    end

    # A Holo-Assailant of the Tanking room 6 m in front of a Warrior (who faces -z, Dominion: a spawned 70968 is of its row's faction 171) on the quest's step `objectives`.
    defp face_off(zone, creature_id, quest_id, objectives) do
      MemoryStore.save_quest(7701, quest(quest_id, objectives))

      player =
        enter(zone, connection(),
          position: {-256.0, -118.0, 452.0},
          character: %{level: 6, class: 1, faction_id: 166}
        )

      at = {-256.0, -118.0, 446.0}
      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {creature_id, at}])
      holo = fn -> zone |> creatures_of(creature_id, at, 30.0) |> hd() end
      # (the script's flags are set)
      assert eventually(fn -> Map.has_key?(holo.(), :script_flags) end, 2_000)
      {player, holo}
    end

    defp taunt(zone, player, holo) do
      BezgelorWorld.Zone.Instance.cast_spell(zone, player, %{
        spell4_base_id: 18_578,
        target_id: holo.().entity.guid,
        client_cast_id: 1
      })
    end

    test "a hit leaves a Holo-Assailant at its fight and credits nothing; a Taunt turns it and credits once",
         %{zone: zone} do
      {player, holo} = face_off(zone, 70_968, 10_037, [1, 0, 0])

      damage(zone, holo.().entity.guid, player, 5)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 800
      assert holo.().ai.state == :idle

      taunt(zone, player, holo)
      assert %{quest_id: 10_037, index: 1, completed: 1} = objective_update()
      assert eventually(fn -> holo.().ai.state == :combat end, 1_000)

      damage(zone, holo.().entity.guid, player, 5)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 800
    end

    test "threat without a Taunt turns a Holo-Assailant and credits nothing", %{zone: zone} do
      {player, holo} = face_off(zone, 70_968, 10_037, [1, 0, 0])
      max = holo.().entity.max_health

      damage(zone, holo.().entity.guid, player, ceil(max * 0.15))
      assert eventually(fn -> holo.().ai.state == :combat end, 1_000)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 800
    end

    test "a Tenacious one refuses a Taunt; threat of 15% of its health turns it and credits once",
         %{zone: zone} do
      {player, holo} = face_off(zone, 71_382, 10_069, [1, 3, 0])
      assert holo.().script_flags.taunt_immune
      max = holo.().entity.max_health

      damage(zone, holo.().entity.guid, player, floor(max * 0.1))
      refute_receive {:sent, :server_quest_objective_update, _, _}, 800
      assert holo.().ai.state == :idle

      damage(zone, holo.().entity.guid, player, ceil(max * 0.05) + 1)
      assert %{quest_id: 10_069, index: 2, completed: 1} = objective_update()
      assert eventually(fn -> holo.().ai.state == :combat end, 1_000)

      damage(zone, holo.().entity.guid, player, 5)
      refute_receive {:sent, :server_quest_objective_update, _, _}, 800
    end

    test "the extra threat of a support action counts for a Tenacious one", %{zone: zone} do
      {player, holo} = face_off(zone, 71_382, 10_069, [1, 3, 0])

      :ok =
        trigger(zone, "Tanking", :on_threat_gained, [
          player,
          ceil(holo.().entity.max_health * 0.15)
        ])

      assert %{quest_id: 10_069, index: 2, completed: 1} = objective_update()
    end

    test "M.A.C. of a Tanking room stays at full health and credits nothing", %{zone: zone} do
      MemoryStore.save_quest(7701, quest(10_074, [1, 0]))
      enter(zone, connection(), position: {-264.0, -118.0, 446.0}, character: %{level: 6})
      at = {-256.0, -118.0, 446.0}
      :ok = trigger(zone, "Spawner", :on_signal, [:spawn, {70_966, at}])
      refute_receive {:sent, :server_quest_objective_update, _, _}, 2_500
      [mac] = creatures_of(zone, 70_966, at, 2.0)
      assert mac.entity.health == mac.entity.max_health
    end

    test "M.A.C. with no assailant is hurt, and healed to full he credits the healing objective and is hurt again",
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

      assert eventually(
               fn ->
                 [mac] = creatures_of(zone, 70_967, {205.0, -118.0, -243.0}, 20.0)
                 mac.entity.health < mac.entity.max_health * 0.3
               end,
               3_000
             )
    end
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
