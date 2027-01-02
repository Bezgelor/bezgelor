defmodule BezgelorWorld.Quest.DesignedAreaObjectivesTest do
  @moduledoc """
  The six real quests whose EnterArea objectives had neither a map marker nor a QuestDirection location
  (#400): Mojo Moodies 3302, Decontamination 6897, 8183, 8185, 8259 and Goldenhand's Cut 9690. Each now has a
  designed place (`Quest.DesignedAreas`, `designed_quest_areas.json`); the packets a completion produces are
  checked by the client's parser.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.{ClientOracle, PacketReader}
  alias BezgelorWorld.{DesignedSpawns, ObjectiveTeleports}
  alias BezgelorWorld.Quest.{DesignedAreas, Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @character_id 4748

  # Deadwind Hollow, WorldLocation2 7045 (world 22): the centre, and a point 300 m away (outside its 128 m radius).
  @deadwind_hollow {-5616.950684, -941.900696, -1446.565186}
  @spearclaw_post {-5487.17334, -966.665405, -1088.21814}
  # Belabog Containment Camp, WorldLocation2 26357 (world 51), and Harrower Krimzon's spot 340 m away on the road.
  @belabog_camp {3132.136475, -928.561523, -2882.300781}
  # Anu Ani Village, the two markers of objective 18571 (world 1068).
  @anu_ani_marker_a {-11829.0, -58.0, -4828.0}
  @graylight {-11853.366211, 58.500313, -3993.008789}
  # Deepfreeze Containment (zone 1335, world 51): where report 2283 stood, 39 m from objective 13147's
  # 1 m marker 27002 inside the restrictor dome (#1609).
  @deepfreeze_report {1931.6, -971.2, 348.1}

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp quest_info(quest_id, objectives) do
    %{
      character: %{id: nil, level: 30},
      quests: QuestLog.new([%{id: quest_id, state: 1, flags: 0, objectives: objectives, reset: nil}]),
      guid: 1
    }
  end

  defp progress(info, quest_id),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id)) |> Map.get(:objectives)

  defp checked(out) do
    for {:player, opcode, data} <- out do
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(opcode, data), "#{opcode} rejected")
      {opcode, data}
    end
  end

  # "Find the Augmentation wing" (12734) is sequential with the three steps after it.
  describe "report 3299: Fade from Black (6880), either wing is the Augmentation wing" do
    # WorldLocation2 25459 and 25993, and where the reporter stood, between the two.
    @west_wing {-3053.172, -851.718, -2372.754}
    @east_wing {-2818.905, -851.605, -2372.738}
    @between {-2925.3, -854.4, -2376.2}

    test "entering either wing finds it" do
      for wing <- [@west_wing, @east_wing] do
        {info, _out} = PlayerQuests.moved(quest_info(6880, [0, 0, 0, 0]), 22, wing)
        assert progress(info, 6880) == [1, 0, 0, 0], inspect(wing)
      end
    end

    test "the corridor between them does not" do
      {info, _out} = PlayerQuests.moved(quest_info(6880, [0, 0, 0, 0]), 22, @between)
      assert progress(info, 6880) == [0, 0, 0, 0]
    end
  end

  # "Use the teleporter" (13949) is done on the pad, and that moves the player to Darkwhisper Enclave. Alchemist Polovic
  # gives the quest 13 m from the step's marker.
  describe "Revealing the Source (6960): the teleporter is used by going onto it (#4085)" do
    test "taking the quest from Alchemist Polovic does not do the step; the teleporter does" do
      [x, y, z] = place(36_519)
      [tx, ty, tz] = place(36_596)
      # Where Polovic stands, and 5 m from there toward the teleporter.
      near = {x + (tx - x) * 0.45, y, z + (tz - z) * 0.45}

      for spot <- [{x, y, z}, near] do
        {info, out} = PlayerQuests.moved(quest_info(6960, [0, 0]), 51, spot)
        assert {progress(info, 6960), out} == {[0, 0], []}, inspect(spot)
      end

      {info, _out} = PlayerQuests.moved(quest_info(6960, [0, 0]), 51, {tx, ty, tz})
      assert progress(info, 6960) == [1, 0]
      assert ObjectiveTeleports.for_objective(13_949)
    end

    defp place(creature_id) do
      assert [%{position: [_, _, _] = place}] =
               Enum.filter(DesignedSpawns.for_world(51), &(&1.creature_id == creature_id))

      place
    end
  end

  # A recording of Thayd's quest, 9160 (https://www.youtube.com/watch?v=73ba5XMFOCg, 0:14 to 0:21): taken at the exhibit's
  # door, "Speak to a friendly Protostar Housing Representative" and "Take the Protostar Tram", both optional, are
  # completed as the player walks in. Before, they stayed open to the end of the quest.
  describe "Housing of the Future: walking into the exhibit completes the optional steps on the way to it (#3317)" do
    # Where the quest is taken (the Housing Specialist's spawn), a sign inside, a Representative and the tram beside it.
    @exhibits [
      {9160, 51, [16_550, 17_643], {4047.5, -820.9, -1697.0}, {4078.8, -819.0, -1653.4}, {3882.0, -776.2, -2346.8}},
      {9159, 22, [16_551, 17_644], {-3265.6, -904.3, -824.3}, {-3309.4, -903.7, -859.9}, {-3775.7, -865.1, -686.8}}
    ]

    test "at the door they are open, inside they are done, the first before the second" do
      for {quest, world, steps, door, inside, _} <- @exhibits do
        {info, []} = PlayerQuests.moved(quest_info(quest, [0, 0, 0, 0]), world, door)
        assert progress(info, quest) == [0, 0, 0, 0]

        {info, out} = PlayerQuests.moved(info, world, inside)
        assert progress(info, quest) == [1, 1, 0, 0]

        # ServerQuestObjectiveUpdate: quest id (15 bits), objective index (32), progress (32).
        updated =
          for {:server_quest_objective_update, data} <- checked(out) do
            {:ok, ^quest, r} = PacketReader.read_bits(PacketReader.new(data), 15)
            {:ok, index, _} = PacketReader.read_bits(r, 32)
            {:ok, info} = Info.get(quest)
            Enum.at(info.objectives, index).id
          end

        assert updated == steps
      end
    end

    test "a step done its own way stays done, and the other is completed" do
      {info, _out} = PlayerQuests.moved(quest_info(9160, [1, 0, 0, 0]), 51, {4078.8, -819.0, -1653.4})
      assert progress(info, 9160) == [1, 1, 0, 0]
    end

    test "being where a step is done its own way completes nothing" do
      for {quest, world, _, _, _, representative} <- @exhibits do
        {info, []} = PlayerQuests.moved(quest_info(quest, [0, 0, 0, 0]), world, representative)
        assert progress(info, quest) == [0, 0, 0, 0]
      end
    end

    test "no other quest has a step that is completed this way" do
      skipped = for {id, %{skipped: true}} <- DesignedAreas.all(), do: id
      assert Enum.sort(skipped) == [16_550, 16_551, 17_643, 17_644]

      for {quest, _, steps, _, _, _} <- @exhibits, id <- steps do
        o = objective(quest, id)
        # Optional, with its own markers as before, and no place itself.
        assert Info.optional?(o)
        assert length(o.locations) >= 3 and o.locations != o.skipped_at
        refute ObjectiveRules.location_objective?(o)
      end
    end
  end

  describe "the designed places" do
    test "the file has one record per objective, each labelled with its evidence" do
      areas = DesignedAreas.all()
      # (6570, 6571: The Final Showdown's chamber and lair, in place of the quest's marker in the mine.)
      # (19313, 19318: Alpha Sanctum Expedition's last chamber, in place of the portal's marker in the city.)
      # (16621, 17645, 17874, 17877: the Exanite Resonance Tower of The Game's Afoot and Endgame, #2742.)
      # (14634, 15120: the crashed ships of Western Grimvault, #3267.)
      # (16181: Face the Phage Lord's way out of the Phagelabs, whose `data` is a WorldZone.)
      # (12591: the Webwood Queen's marker of Better, Faster, Stronger, d87daa83f.)
      # (17909, 17910: the hidden alcoves of Light at the End, #2548.)
      # (18471: the pad back to the Water Temple's main room, The Sunken Temple.)
      # (18397, 18401: the mouth of Doctor Rose's cave, A Rose Forgotten, #3574.)
      # (11479, 11518: the arrival in the Water Temple and its transporter, #3715.)
      # (16550, 16551, 17643, 17644: the optional steps of Housing of the Future, #3317.)
      # (16393: Sylvan Glade, On to Sylvan Glade, #3740.)
      # (13669, 13896: the arch of Exo-Lab XC42, #2598.)
      # (13949: the teleporter of Revealing the Source, #4085.)
      assert Enum.sort(Map.keys(areas)) ==
               [
                 6570,
                 6571,
                 7536,
                 10202,
                 11479,
                 11518,
                 12591,
                 12734,
                 13147,
                 13_414,
                 13_421,
                 13_669,
                 13714,
                 13_896,
                 13_949,
                 14634,
                 14979,
                 15016,
                 15096,
                 15120,
                 16181,
                 16393,
                 16550,
                 16551,
                 16621,
                 17643,
                 17644,
                 17645,
                 17874,
                 17877,
                 17909,
                 17910,
                 18397,
                 18401,
                 18471,
                 18773,
                 18799,
                 18801,
                 19313,
                 19318
               ]

      for {id, a} <- areas do
        assert a.provenance in ["reference", "derived", "guess"], "objective #{id}"
        assert String.length(a.basis) > 80, "objective #{id}"
        assert a.world_locations != [] or a.zones != [], "objective #{id}"
        for l <- a.world_locations, do: assert({:ok, _} = Store.get_world_location(l))
        for z <- a.zones, do: assert({:ok, _} = Store.get(:zones, z))
      end
    end

    test "Mojo Moodies, Decontamination and Goldenhand's Cut use the places their own text names" do
      assert %{locations: [7045], type: 22} = objective(3302, 10202)
      assert %{locations: [26357], type: 22} = objective(6897, 13714)
      # the second copy of 18571 (markers 49029 and 49030 in Anu Ani Village)
      assert %{locations: [49029, 49030]} = objective(9690, 18773)
      assert objective(9690, 18571).locations == [49029, 49030]

      for {quest, id} <- [{3302, 10202}, {6897, 13714}, {9690, 18773}],
          do: assert(ObjectiveRules.location_objective?(objective(quest, id)))
    end

    test "the three objectives of the Coralus quests are placed by the zone the client table names" do
      assert %{zones: [2221], locations: []} = objective(8183, 14979)
      assert %{zones: [2221], locations: []} = objective(8185, 15096)
      assert %{zones: [2335], locations: []} = objective(8259, 15016)

      # WorldZone 2221 is 'Observation Exo-Lab XC1', 2335 'Bloodwater Cavern'
      assert {:ok, %{parent_zone_id: 2209}} = Store.get(:zones, 2221)
      assert {:ok, %{parent_zone_id: 2220}} = Store.get(:zones, 2335)
    end

    test "every EnterArea objective with neither a marker nor a direction location is accounted for" do
      unplaced =
        for row <- Store.list(:quest_objectives),
            row.type == 22,
            o = objective_row(row),
            o.locations == [],
            o.zones == [],
            do: o.id

      # 6652 'TEST Trigger Volume Obj Type', 6656 and 13975: test or unused rows no quest holds (#400)
      assert Enum.sort(unplaced) == [6652, 6656, 13975]
    end
  end

  # An objective row as `Info` builds it for its quest (rows no quest holds stand on the row alone).
  defp objective_row(row) do
    held =
      Enum.find_value(Store.list(:quests), fn quest ->
        with {:ok, info} <- Info.get(quest.id), o when not is_nil(o) <- Enum.find(info.objectives, &(&1.id == row.id)), do: o
      end)

    held || %{id: row.id, locations: Enum.reject([Map.get(row, :worldLocationsIdIndicator00, 0)], &(&1 == 0)), zones: []}
  end

  describe "a player in the place completes the objective (pure quest log)" do
    test "Decontamination (6897): inside the Belabog camp, not outside it" do
      info = quest_info(6897, [0, 0])
      {info, out} = PlayerQuests.moved(info, 51, {3500.0, -928.0, -2882.0})
      assert out == []
      assert progress(info, 6897) == [0, 0]

      {info, out} = PlayerQuests.moved(info, 51, @belabog_camp)
      assert [{:server_quest_objective_update, data}] = checked(out)
      assert %{index: 1, completed: 1} = decode_update(data)
      assert [0, 1] = progress(info, 6897)
    end

    test "Goldenhand's Cut (9690): both objectives are done in Anu Ani, not in Graylight" do
      info = quest_info(9690, [0, 0])
      {info, _} = PlayerQuests.moved(info, 1068, @graylight)
      assert progress(info, 9690) == [0, 0]

      {info, out} = PlayerQuests.moved(info, 1068, @anu_ani_marker_a)
      assert [1, 1] = progress(info, 9690)
      assert length(checked(out)) >= 2
    end

    test "Meeting with Metal Maw Prime (5827): anywhere in Deepfreeze Containment, not only in the dome (#1609)" do
      assert %{locations: [27002], zones: [1335]} = objective(5827, 13147)

      # Augment Facility X426 (1315), the zone around it: not yet
      info = quest_info(5827, [0, 0]) |> Map.put(:world_zone_id, 1315)
      {info, out} = PlayerQuests.moved(info, 51, @deepfreeze_report)
      assert out == []
      assert progress(info, 5827) == [0, 0]

      # where the report stood, in Deepfreeze Containment, 39 m from the marker
      info = Map.put(info, :world_zone_id, 1335)
      {info, out} = PlayerQuests.moved(info, 51, @deepfreeze_report)
      assert [{:server_quest_objective_update, data} | _] = checked(out)
      assert %{quest_id: 5827, index: 0, completed: 1} = decode_update(data)
      assert [1, _] = progress(info, 5827)

      # taking the elevator up into the zone
      info = quest_info(5827, [0, 0])
      {info, _} = PlayerQuests.zone_entered(info, 51, 1335)
      assert [1, _] = progress(info, 5827)
    end

    test "the metal_maw_deepfreeze switch leaves the Deepfreeze Containment record out" do
      on_exit(fn -> Application.delete_env(:bezgelor_world, :metal_maw_deepfreeze) end)
      assert %{zones: [1335], also: true} = DesignedAreas.get(13147)

      Application.put_env(:bezgelor_world, :metal_maw_deepfreeze, false)
      assert DesignedAreas.get(13147) == nil
    end

    test "a quest in another world does not complete them" do
      info = quest_info(3302, [0, 0])
      {info, out} = PlayerQuests.moved(info, 51, @deadwind_hollow)
      assert out == []
      assert progress(info, 3302) == [0, 0]
    end

    test "entering the zone completes the Coralus objectives: Bloodwater Cavern (8259), Observation Exo-Lab XC1 (8183)" do
      info = quest_info(8259, [0, 0, 0])
      {info, _} = PlayerQuests.zone_entered(info, 3181, 2220)
      assert progress(info, 8259) == [0, 0, 0]

      {info, out} = PlayerQuests.zone_entered(info, 3181, 2335)
      assert [{:server_quest_objective_update, data}] = checked(out)
      assert %{index: 0, completed: 1} = decode_update(data)
      assert progress(info, 8259) == [1, 0, 0]

      # 14979 is sequential after the kill objective 14961: it waits for it
      info = quest_info(8183, [0, 0])
      {info, _} = PlayerQuests.zone_entered(info, 3181, 2221)
      assert progress(info, 8183) == [0, 0]
      info = quest_info(8183, [1000, 0])
      {info, _} = PlayerQuests.zone_entered(info, 3181, 2221)
      assert [_, 1] = progress(info, 8183)
    end
  end

  describe "in a zone instance" do
    setup do
      instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
      {:ok, pid} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
      # The instance answers once it has loaded Olyssian's spawns; the first load of a run can take
      # longer than the 10 s an `Instance` call waits.
      GenServer.call(pid, :info, 50_000)
      MemoryStore.reset(@character_id)

      on_exit(fn ->
        InstanceSupervisor.stop_instance(22, instance_id)
        MemoryStore.reset(@character_id)
      end)

      {:ok, zone: {22, instance_id}}
    end

    test "Mojo Moodies (3302): the hidden trigger completes inside Deadwind Hollow", %{zone: zone} do
      MemoryStore.save_quest(@character_id, %{id: 3302, state: 1, flags: 0, objectives: [0, 0], reset: nil})
      guid = enter(zone, @spearclaw_post)

      Instance.player_moved(zone, guid, @spearclaw_post, nil)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      Instance.player_moved(zone, guid, @deadwind_hollow, nil)
      assert_receive {:sent, :server_quest_objective_update, data}, 1_000
      if ClientOracle.available?(), do: assert(:ok = ClientOracle.accepts?(:server_quest_objective_update, data))
      assert %{quest_id: 3302, index: 1, completed: 1} = decode_update(data)
    end
  end

  defp decode_update(data) do
    r = PacketReader.new(data)
    {:ok, quest_id, r} = PacketReader.read_bits(r, 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    %{quest_id: quest_id, index: index, completed: completed}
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

  defp enter(zone, position) do
    player = %Entity{
      guid: EntityId.player(@character_id),
      type: :player,
      name: "Tester",
      level: 9,
      position: position,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{id: @character_id, class: 1, race: 1, level: 9, total_xp: 100_000, faction_id: 166}
    :ok = Instance.enter(zone, player, character, fake_connection())
    EntityId.player(@character_id)
  end
end
