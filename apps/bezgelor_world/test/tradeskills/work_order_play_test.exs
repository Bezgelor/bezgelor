defmodule BezgelorWorld.Tradeskills.WorkOrderPlayTest do
  @moduledoc """
  The Weaponsmith's daily work orders played in a zone (GitHub 2995): taken at the Work Order Board, a
  weapon crafted at a time, handed in, with a real inventory and the real crafting (database). One order
  of each group of the Apprentice tier: Training 10348, Prototype 10359, Capstone 10369. The order names one
  weapon (`BezgelorWorld.Tradeskills.WorkOrders`): six of it count and are taken, any other weapon stays in
  the bags. Orders saved before they named one, two orders that ask for the same six, and items gone before
  the hand-in are played too.
  """
  use BezgelorDb.DataCase

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{Crafting, Inventory, Tradeskills}
  alias BezgelorWorld.Crafting.Circuit
  alias BezgelorWorld.Quest.{DbStore, Info, ItemRewards, MemoryStore, QuestLog}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor, PlayerQuests}

  # The Work Order Boards of Galeras (the Apprentice orders), Farside (10350) and Malgrave (10352)
  @boards [26_821, 32_280, 32_289]
  @weaponsmith 1
  # TradeskillTier 2, Apprentice Weaponsmith, starts at 270 experience
  @apprentice_xp 270
  # Zephyrite-Sapphire, a power core
  @core 13_943
  @pos {1000.0, -800.0, 1000.0}

  # {order, the first row of its set, the first of its six schematics, the first of its six weapons}
  @training {10_348, 20_275, 5617, 81_404}
  @prototype {10_359, 20_282, 5623, 81_410}
  @capstone {10_369, 20_288, 5629, 81_416}

  # Novice's Training Brand: the same group, a tier lower
  @novice_brand 81_281

  # `@tag saved: [quest]` is in the character's quest store and `@tag held: [{item, count}]` in the bags
  # before the character enters the zone (a login).
  setup tags do
    {_account, character} = account_with_character()
    world_id = 985_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})

    on_exit(fn ->
      InstanceSupervisor.stop_instance(world_id, 1)
      MemoryStore.reset(character.id)
    end)

    zone = {world_id, 1}

    char = %{
      id: character.id,
      name: character.name,
      class: 1,
      race: 1,
      level: 20,
      total_xp: 0,
      faction_id: 167
    }

    {:ok, _} = Tradeskills.learn(char, @weaponsmith, 0)
    Tradeskills.admin_set_xp(character.id, @weaponsmith, @apprentice_xp)

    for quest <- Map.get(tags, :saved, []), do: MemoryStore.save_quest(character.id, quest)
    for {item, n} <- Map.get(tags, :held, []), do: give(character.id, item, n)

    player = %Entity{
      guid: EntityId.player(character.id),
      type: :player,
      name: character.name,
      level: 20,
      position: @pos,
      rotation: {0.0, 0.0, 0.0},
      health: 600,
      max_health: 600
    }

    :ok =
      Instance.enter(
        zone,
        player,
        Map.put(char, :tradeskills, %{@weaponsmith => 2}),
        connection()
      )

    for creature_id <- @boards do
      {:ok, board} = Instance.spawn_creature(zone, 1, @pos)

      :ok =
        Instance.update_creature(zone, board, fn c ->
          %{c | entity: %{c.entity | creature_id: creature_id}}
        end)
    end

    {:ok, cid: character.id, zone: zone, guid: player.guid, char: char}
  end

  defp connection do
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

  # {quest, state, the row the client puts in the objective's place}
  defp state_change do
    assert_receive {:sent, :server_quest_state_change, data}, 3_000
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, state, r} = PacketReader.read_uint32(r)
    {:ok, row, _} = PacketReader.read_uint32(r)
    {quest_id, state, row}
  end

  defp progress do
    assert_receive {:sent, :server_quest_objective_update, data}, 3_000
    {:ok, quest_id, r} = PacketReader.read_bits(PacketReader.new(data), 15)
    {:ok, index, r} = PacketReader.read_uint32(r)
    {:ok, completed, _} = PacketReader.read_uint32(r)
    {quest_id, index, completed}
  end

  defp give(cid, item_id, n \\ 1) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, n, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp remove(cid, item_id, n) do
    {:ok, _} = cid |> Inventory.load() |> Inventory.remove_count(item_id, n) |> Inventory.commit()
  end

  # The player was told `text` in a System chat line.
  defp assert_told(text) do
    {:ok, writer} = ServerChat.write(ServerChat.system(text), PacketWriter.new())
    line = PacketWriter.to_binary(writer)
    assert_receive {:sent, :server_chat, ^line}, 3_000
  end

  # The quest as the client's quest list has it at login.
  defp at_login(cid, quest) do
    log = PlayerQuests.load(%{id: cid})
    Enum.find(QuestLog.init_packet(log).active, &(&1.quest_id == quest))
  end

  defp vouchers(quest) do
    {:ok, info} = Info.get(quest)
    [n] = for {_, %{quest2RewardTypeId: 3, objectId: 4, objectAmount: n}} <- info.rewards, do: n
    n
  end

  defp paid(cid), do: MemoryStore.dump(cid).currency[4]

  defp held(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)
  defp held_all(cid, items), do: items |> Enum.map(&held(cid, &1)) |> Enum.sum()

  # Something in the bags the zone hears of, as a loot, a trade or a purchase
  defp find(%{cid: cid, zone: zone, guid: guid}, item_id) do
    give(cid, item_id)
    Instance.items_changed(zone, guid, [item_id])
  end

  # The schematic made at a station: its materials and a core in the bags, a property of its group in
  # each socket.
  defp craft(%{cid: cid, zone: {world_id, 1}, guid: guid, char: char}, schematic_id) do
    {:ok, _} = Tradeskills.teach_schematic(cid, schematic_id, :admin)

    materials =
      schematic_id |> BezgelorData.Tradeskills.schematic() |> BezgelorData.Tradeskills.materials()

    for {item, n} <- [{@core, 1} | materials], do: give(cid, item, n)

    ctx = %{
      character: char,
      session: %{world_id: world_id, instance_id: 1, entity_guid: guid},
      station_check: fn _, _, _ -> true end,
      # The fifth of the six groups, logic: it has a property for each of the two sockets
      rand01: fn -> 0.7 end,
      rand: fn -> 0.999 end
    }

    {:ok, _} =
      Crafting.auto_craft(ctx, %{
        spellcast_id: 0,
        schematic_id: schematic_id,
        station_unit_id: 1,
        count: 1
      })

    groups =
      Enum.reject(BezgelorDb.Tradeskills.crafting_state(cid).current_craft["groups"], &(&1 == 0))

    chosen =
      Enum.reduce(groups, [], fn group, chosen ->
        chosen ++
          [
            Enum.find(
              Circuit.craftable_properties(),
              &(&1 not in chosen and Circuit.property_in_group?(&1, group))
            )
          ]
      end)

    stats =
      chosen
      |> Enum.with_index()
      |> Enum.reduce(0, fn {p, i}, acc -> Bitwise.bor(acc, Bitwise.bsl(p + 1, 8 * i)) end)

    request = %{
      schematic_id: schematic_id,
      station_unit_id: 1,
      power_core_item_id: @core,
      temp: stats,
      ap_sp_split_delta: 0,
      charge_counts: [0, 0, 0, 0, 0]
    }

    assert {:ok, packets} = Crafting.complete(ctx, :circuit, request)
    assert %P.ServerCraftingFinish{pass: true} = List.last(packets)
  end

  for {group, order} <- [training: @training, prototype: @prototype, capstone: @capstone] do
    @order order
    test "the #{group} order: taken at the board, six of the weapon it names, handed in, paid once",
         %{cid: cid, zone: zone, guid: guid} = c do
      {quest, first_row, first_schematic, first_weapon} = @order

      Instance.quest_accept(zone, guid, quest)
      assert {^quest, 1, row} = state_change()
      assert row in first_row..(first_row + 5)
      named = first_weapon + row - first_row
      schematic = first_schematic + row - first_row

      # Two crafts, one count each
      craft(c, schematic)
      assert {^quest, 0, 1} = progress()
      craft(c, schematic)
      assert {^quest, 0, 2} = progress()

      # The other five of the set, a weapon of each other group and one of another tier count nothing: the
      # next of the named weapon is the third
      same_set = for weapon <- first_weapon..(first_weapon + 5), weapon != named, do: weapon

      other_groups =
        for {_, _, _, weapon} <- [@training, @prototype, @capstone],
            weapon != first_weapon,
            do: weapon

      others = [@novice_brand | same_set ++ other_groups]
      for weapon <- others, do: find(c, weapon)

      # Four not crafted for the order
      for n <- 3..6 do
        find(c, named)
        assert {^quest, 0, ^n} = progress()
      end

      assert {^quest, 2, ^row} = state_change()

      # A seventh stays in the bags
      find(c, named)

      Instance.quest_complete(zone, guid, quest, 0, false)
      assert {^quest, 3, 0} = state_change()
      wait_until(fn -> held(cid, named) == 1 end)
      wait_until(fn -> paid(cid) == vouchers(quest) end)
      assert held_all(cid, others) == length(others)

      # The day's order is done
      Instance.quest_accept(zone, guid, quest)
      Instance.quest_complete(zone, guid, quest, 0, false)
      refute_receive {:sent, :server_quest_state_change, _}, 300
      assert paid(cid) == vouchers(quest)
    end
  end

  test "weapons in the bags count when the order is taken; one that leaves counts no more; an abandoned order takes none",
       %{cid: cid, zone: zone, guid: guid} do
    {quest, first_row, _, first_weapon} = @training
    weapons = Enum.to_list(first_weapon..(first_weapon + 5))
    for weapon <- weapons, do: give(cid, weapon, 2)

    Instance.quest_accept(zone, guid, quest)
    assert {^quest, 1, row} = state_change()
    assert {^quest, 0, 2} = progress()

    named = first_weapon + row - first_row
    remove(cid, named, 1)
    Instance.items_changed(zone, guid, [named])
    assert {^quest, 0, 1} = progress()

    Instance.quest_abandon(zone, guid, quest)
    assert {^quest, 6, 0} = state_change()
    Instance.quest_accept(zone, guid, quest)
    assert {^quest, 1, ^row} = state_change()
    assert {^quest, 0, 1} = progress()
    assert held_all(cid, weapons) == 11
  end

  describe "an order saved before it named its weapon" do
    # No row, or 0: the first of the set, 20275, names the Brand (81404)
    @tag saved: [%{id: 10_348, state: 1, flags: 2, objectives: [0], reset: nil}]
    @tag held: [{81_404, 4}, {81_405, 3}]
    test "names one at login, counts what the bags hold and is handed in",
         %{cid: cid, zone: zone, guid: guid} = c do
      assert %{state: 1, quest_objective_id: 20_275} = at_login(cid, 10_348)

      assert {10_348, 0, 4} = progress()
      find(c, 81_405)
      find(c, 81_404)
      assert {10_348, 0, 5} = progress()
      find(c, 81_404)
      assert {10_348, 0, 6} = progress()
      assert {10_348, 2, 20_275} = state_change()

      Instance.quest_complete(zone, guid, 10_348, 0, false)
      assert {10_348, 3, 0} = state_change()
      wait_until(fn -> held(cid, 81_404) == 0 end)
      wait_until(fn -> paid(cid) == vouchers(10_348) end)
      assert held(cid, 81_405) == 4
    end

    @tag saved: [%{id: 10_348, state: 2, flags: 2, objectives: [1], reset: nil, drawn: 0}]
    test "is open again when it was ready at the old count of 1", %{cid: cid} do
      assert %{state: 1, quest_objective_id: 20_275} = at_login(cid, 10_348)
      assert {10_348, 0, 0} = progress()
    end
  end

  describe "a ready order whose weapons are gone" do
    # Weaponsmith Training of the Journeyman (10350) and of the Artisan (10352): neither shuts the other out.
    # Rows 20351 and 20484 both ask for the Journeyman's Training Chargers (81424); 20484 is not drawn, as its
    # text names another weapon, but it is the one row that shares its weapon with a row of another tier.
    @tag saved: [
           %{id: 10_350, state: 2, flags: 2, objectives: [6], reset: nil, drawn: 20_351},
           %{id: 10_352, state: 2, flags: 2, objectives: [6], reset: nil, drawn: 20_484}
         ]
    @tag held: [{81_424, 6}]
    test "to another order: the second of two that name the same is not paid, and can be filled again",
         %{cid: cid, zone: zone, guid: guid} = c do
      {:ok, order} = Info.get(10_352)
      assert Info.exclusions(order) == []

      Instance.quest_complete(zone, guid, 10_350, 0, false)
      assert {10_350, 3, 0} = state_change()
      wait_until(fn -> paid(cid) == vouchers(10_350) end)
      assert held(cid, 81_424) == 0

      Instance.quest_complete(zone, guid, 10_352, 0, false)
      assert {10_352, 1, 20_484} = state_change()
      assert {10_352, 0, 0} = progress()

      assert_told(
        "This work order takes 6 of Journeyman's Training Chargers from your bags, and you have 0. " <>
          "Get the rest, then hand it in."
      )

      assert paid(cid) == vouchers(10_350)

      for n <- 1..6 do
        find(c, 81_424)
        assert {10_352, 0, ^n} = progress()
      end

      assert {10_352, 2, 20_484} = state_change()
      Instance.quest_complete(zone, guid, 10_352, 0, false)
      assert {10_352, 3, 0} = state_change()
      wait_until(fn -> paid(cid) == vouchers(10_350) + vouchers(10_352) end)
      assert held(cid, 81_424) == 0
    end

    # 20277 names the Chargers (81406)
    @tag saved: [%{id: 10_348, state: 2, flags: 2, objectives: [6], reset: nil, drawn: 20_277}]
    @tag held: [{81_406, 6}, {81_404, 6}]
    test "out of the bags: not taken, not paid, and the count is what is left",
         %{cid: cid, zone: zone, guid: guid} do
      remove(cid, 81_406, 4)
      Instance.quest_complete(zone, guid, 10_348, 0, false)
      assert {10_348, 1, 20_277} = state_change()
      assert {10_348, 0, 2} = progress()

      assert_told(
        "This work order takes 6 of Apprentice's Training Chargers from your bags, and you have 2. " <>
          "Get the rest, then hand it in."
      )

      assert {held(cid, 81_406), held(cid, 81_404), paid(cid)} == {2, 6, nil}
      assert %{state: 1, objectives: [2], drawn: 20_277} = MemoryStore.dump(cid).quests[10_348]
    end

    test "while the hand-in runs: it is undone, and nothing is taken", %{cid: cid} do
      give(cid, 81_404, 5)
      Process.put(:quest_tx, true)

      assert_raise RuntimeError, ~r/not in the bags/, fn ->
        ItemRewards.handle(:hand_in_item, cid, 81_404, 6)
      end

      assert held(cid, 81_404) == 5

      give(cid, 81_404)
      assert [_ | _] = ItemRewards.handle(:hand_in_item, cid, 81_404, 6)
      assert held(cid, 81_404) == 0
    end
  end

  test "the row an order names survives a relog", %{cid: cid} do
    {quest, first_row, _, _} = @training
    row = first_row + 4
    saved = %{id: quest, state: 1, flags: 2, objectives: [3], reset: nil}

    :ok = DbStore.save_quest(cid, Map.put(saved, :drawn, row))
    log = QuestLog.new(DbStore.load(cid))
    assert %{drawn: ^row, objectives: [3]} = log.quests[quest]
    assert [%{quest_id: ^quest, quest_objective_id: ^row}] = QuestLog.init_packet(log).active

    # Saved without one, as before: the set's first
    :ok = DbStore.save_quest(cid, saved)
    log = QuestLog.new(DbStore.load(cid))

    assert [%{quest_id: ^quest, quest_objective_id: ^first_row}] =
             QuestLog.init_packet(log).active
  end
end
