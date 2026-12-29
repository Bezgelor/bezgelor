defmodule BezgelorWorld.Quest.ObjectiveEquipTest do
  @moduledoc """
  ActivateEntity (type 5) objectives whose text asks the player to equip an item ("Equip the $(item=12631)") are done
  when that item is equipped (`ObjectiveRules.equips?/2`, `PlayerQuests.equipped/2`), audit class `equip` of
  docs/design/quest-objective-coverage.md. The rows name nothing to use (`data` 0, no TargetGroup); the item is the
  link in the objective's own text. The family is the second step of the Tradeskill Hub's missions ("Talk to <hub
  NPC> to get your Novice's Laser Pickaxe", "Equip the pickaxe", "Collect 5 iron chunks", Celestion Mining Expedition
  9031) and the Genesis Key of Attuning the Key (10500, 10501).
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorData.Store
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Harvest.Tools
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Info, MemoryStore, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  @exile 167

  # Celestion Mining Expedition: 16237 talk to the hub NPC 24105 (index 0), 16239 "Equip the $(item=12631)" (1),
  # 16238 collect 5 iron chunks (Item2 81821) (2). Giver 20018.
  @mining_mission 9031
  @equip_step 16_239
  @pickaxe 12_631
  @chainsaw 16_051
  @giver 20_018

  # Attuning the Key, Exile and Dominion: the text links Item2 42223, one of the four items named Genesis Key.
  @key_steps [{10_500, 21_206}, {10_501, 21_207}]
  @genesis_keys [42_222, 42_223, 83_765, 83_766]
  # ItemSlot 59 (ArmorAugment), equippedSlotFlags 512: EquippedItem 9.
  @key_slot 9

  # Every type 5 row of the table whose text starts "Equip the $(item=N)", with N.
  @family %{
    16_239 => 12_631,
    16_240 => 16_051,
    16_248 => 17_978,
    16_311 => 12_631,
    16_314 => 12_631,
    16_317 => 12_631,
    16_331 => 16_051,
    16_334 => 16_051,
    16_376 => 17_978,
    16_379 => 17_978,
    16_382 => 17_978,
    16_385 => 16_051,
    21_206 => 42_223,
    21_207 => 42_223
  }

  defp quest_id(row), do: Map.get(row, :id) || Map.get(row, :ID)

  defp objective(quest_id, objective_id) do
    {:ok, info} = Info.get(quest_id)
    Enum.find(info.objectives, &(&1.id == objective_id))
  end

  defp updates(out) do
    for {:player, :server_quest_objective_update, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, index, _} = PacketReader.read_uint32(r)
      {quest_id, index}
    end
  end

  defp states(out) do
    for {:player, :server_quest_state_change, data} <- out do
      {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      {:ok, state, _} = PacketReader.read_uint32(r)
      {quest_id, state}
    end
  end

  defp quest_info(quests, character_id \\ nil),
    do: %{
      character: %{id: character_id, level: 10, faction_id: @exile},
      guid: 1,
      quests: QuestLog.new(quests)
    }

  defp progress(info, quest_id),
    do: info.quests |> QuestLog.active() |> Enum.find(&(&1.id == quest_id))

  defp equip(cid, item_id, slot \\ Tools.slot()) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, 1, :admin)
    {:ok, _} = Inventory.commit(model)
    item = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == item_id))
    {:ok, _} = BezgelorDb.Inventory.move_item(item, :equipped, 0, slot)
  end

  describe "the rule" do
    test "the objective's text names the item; the row names nothing to use" do
      o = objective(@mining_mission, @equip_step)
      assert %{type: 5, data: 0, target_group: 0, locations: []} = o
      assert ObjectiveRules.equip_item(o) == @pickaxe
      assert ObjectiveRules.equip_item(objective(9030, 16_240)) == @chainsaw

      # the mission's other steps, and a type 5 row that names a unit, are not equip steps
      assert ObjectiveRules.equip_item(objective(@mining_mission, 16_237)) == nil
      assert ObjectiveRules.equip_item(objective(@mining_mission, 16_238)) == nil
      assert ObjectiveRules.equip_item(objective(3766, 4855)) == nil
    end

    test "the rule reads the text: of every quest, the family is the fourteen \"Equip the $(item=N)\" rows" do
      found =
        for q <- Store.list(:quests),
            {:ok, info} <- [Info.get(quest_id(q))],
            o <- info.objectives,
            item = ObjectiveRules.equip_item(o),
            into: %{},
            do: {o.id, item}

      assert found == @family

      # "Right-click the new shield in your Inventory" (Advanced Combat Training 7012) names no item: not one of them
      assert ObjectiveRules.equip_item(objective(7012, 16_407)) == nil
    end
  end

  describe "equipping the item completes the step" do
    test "another item does nothing; the pickaxe completes it, and with the ore the quest" do
      info =
        quest_info([
          %{id: @mining_mission, state: 1, flags: 0, objectives: [1, 0, 5], reset: nil}
        ])

      assert {_info, []} = PlayerQuests.equipped(info, [@chainsaw])

      {info, out} = PlayerQuests.equipped(info, [@chainsaw, @pickaxe])
      assert {@mining_mission, 1} in updates(out)
      assert {@mining_mission, 2} in states(out)
      assert progress(info, @mining_mission).state == QuestLog.state(:achieved)
    end

    test "the steps are not sequential: equipped first, the quest waits for the talk and the ore" do
      info =
        quest_info([
          %{id: @mining_mission, state: 1, flags: 0, objectives: [0, 0, 0], reset: nil}
        ])

      {info, out} = PlayerQuests.equipped(info, [@pickaxe])
      assert updates(out) == [{@mining_mission, 1}]
      assert states(out) == []
      assert progress(info, @mining_mission).objectives == [0, 1, 0]
    end

    test "without a character there is no equipment to read" do
      info =
        quest_info([
          %{id: @mining_mission, state: 1, flags: 0, objectives: [1, 0, 5], reset: nil}
        ])

      assert {_info, []} = PlayerQuests.equipment_changed(info)
    end
  end

  describe "the Genesis Key of Attuning the Key" do
    test "the client has four items of that name, and one name each for the tools of the hub missions" do
      name = fn id ->
        {:ok, item} = Store.get(:items, id)
        {:ok, text} = BezgelorData.get_text(item.name_text_id)
        text
      end

      same_name = fn id ->
        wanted = name.(id)

        for item <- Store.list(:items),
            {:ok, ^wanted} <- [BezgelorData.get_text(Map.get(item, :name_text_id) || 0)],
            do: item.id
      end

      assert name.(42_223) == "Genesis Key"
      assert Enum.sort(same_name.(42_223)) == @genesis_keys
      for tool <- [@pickaxe, @chainsaw, 17_978], do: assert(same_name.(tool) == [tool])
    end

    test "each of the four keys does the step, for both factions" do
      for {quest_id, objective_id} <- @key_steps, key <- @genesis_keys do
        info = quest_info([%{id: quest_id, state: 1, flags: 0, objectives: [0, 0], reset: nil}])
        assert %{type: 5, data: 0} = objective(quest_id, objective_id)

        {info, out} = PlayerQuests.equipped(info, [key])
        assert updates(out) == [{quest_id, 0}], "quest #{quest_id}, key #{key}"
        assert progress(info, quest_id).objectives == [1, 0]
      end
    end

    test "another item does not do it, and a key does nothing for the hub missions" do
      info =
        quest_info([
          %{id: 10_500, state: 1, flags: 0, objectives: [0, 0], reset: nil},
          %{id: @mining_mission, state: 1, flags: 0, objectives: [0, 0, 0], reset: nil}
        ])

      assert {_info, []} = PlayerQuests.equipped(info, [@chainsaw])
      {_info, out} = PlayerQuests.equipped(info, [83_765])
      assert updates(out) == [{10_500, 0}]
    end
  end

  describe "with a character's equipment" do
    setup do
      {_account, character} =
        account_with_character(%{name: "Equip#{System.unique_integer([:positive])}"})

      MemoryStore.reset(character.id)
      on_exit(fn -> MemoryStore.reset(character.id) end)
      %{cid: character.id}
    end

    test "equipment_changed/1 reads what is equipped", %{cid: cid} do
      info =
        quest_info(
          [%{id: @mining_mission, state: 1, flags: 0, objectives: [1, 0, 5], reset: nil}],
          cid
        )

      assert {_info, []} = PlayerQuests.equipment_changed(info)

      equip(cid, @pickaxe)
      {info, out} = PlayerQuests.equipment_changed(info)
      assert {@mining_mission, 1} in updates(out)
      assert progress(info, @mining_mission).state == QuestLog.state(:achieved)
    end

    test "the later Genesis Key in its slot does the step", %{cid: cid} do
      info =
        quest_info([%{id: 10_500, state: 1, flags: 0, objectives: [0, 0], reset: nil}], cid)

      assert {_info, []} = PlayerQuests.equipment_changed(info)

      equip(cid, 83_766, @key_slot)
      {info, out} = PlayerQuests.equipment_changed(info)
      assert updates(out) == [{10_500, 0}]
      assert progress(info, 10_500).objectives == [1, 0]
    end

    test "accepted with the pickaxe already equipped, the step is done at once", %{cid: cid} do
      equip(cid, @pickaxe)
      info = quest_info([], cid)

      {info, out} =
        PlayerQuests.accept(info, @mining_mission, PlayerQuests.no_item(), %{
          visible_creatures: [@giver],
          # the mission's prerequisite 11693: Mining (tradeskill 13) at tier 1
          unit: %{tradeskills: %{13 => 1}}
        })

      assert {@mining_mission, 1} in updates(out)
      assert %{state: 1, objectives: [0, 1, 0]} = progress(info, @mining_mission)
    end

    test "the zone credits the step after an inventory change equips the pickaxe", %{cid: cid} do
      instance_id = 900 + rem(System.unique_integer([:positive]), 90_000)
      {:ok, _} = InstanceSupervisor.start_instance(22, instance_id, %{id: 22, name: "Test"})
      on_exit(fn -> InstanceSupervisor.stop_instance(22, instance_id) end)
      zone = {22, instance_id}

      MemoryStore.save_quest(cid, %{
        id: @mining_mission,
        state: 1,
        flags: 2,
        objectives: [1, 0, 0],
        reset: nil
      })

      guid = enter(zone, cid)

      Instance.items_changed(zone, guid, :all)
      refute_receive {:sent, :server_quest_objective_update, _}, 200

      equip(cid, @pickaxe)
      Instance.items_changed(zone, guid, :all)
      assert_receive {:sent, :server_quest_objective_update, data}, 1_000
      {:ok, @mining_mission, r} = PacketReader.read_bits(PacketReader.new(data), 15)
      assert {:ok, 1, _} = PacketReader.read_uint32(r)
    end
  end

  defp enter(zone, character_id) do
    test = self()

    connection =
      spawn_link(fn ->
        loop = fn loop ->
          receive do
            {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
          end

          loop.(loop)
        end

        loop.(loop)
      end)

    player = %Entity{
      guid: EntityId.player(character_id),
      type: :player,
      name: "Tester",
      level: 10,
      position: {-2581.31, -793.308, -3556.056},
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    character = %{
      id: character_id,
      class: 1,
      race: 1,
      level: 10,
      total_xp: 10_000,
      faction_id: @exile
    }

    :ok = Instance.enter(zone, player, character, connection)
    EntityId.player(character_id)
  end
end
