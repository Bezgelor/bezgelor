defmodule BezgelorWorld.Spell.AbilityUnlockItemsZoneTest do
  @moduledoc """
  Ability progression items through the path a game client takes: ClientItemUse bytes into
  `ItemUseHandler`, the cast run by a real zone instance, the packets the zone sends the player
  and the action set state it keeps.

  Ability Tier Point Unlock (Item2 41262) casts Spell4 67478: GiveAbilityPointsToPlayer
  (effect 78), one bonus tier point. AMP Power Upgrade (Item2 41261) casts Spell4 67476:
  GiveAugmentPowerToPlayer (effect 128), one bonus AMP power.
  """
  use BezgelorDb.DataCase

  alias BezgelorCore.{Entity, EntityId}
  alias BezgelorDb.{Accounts, Achievements, ActionSets, Characters, Paths, Realms, Repo}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorProtocol.{PacketReader, PacketWriter}
  alias BezgelorWorld.{Progress, TestHelpers, Vendor}
  alias BezgelorWorld.Ability.Persistence
  alias BezgelorWorld.Handler.{ItemUseHandler, VendorPurchaseHandler}
  alias BezgelorWorld.Progress.{DbStore, PlayerCache}
  alias BezgelorWorld.Zone.{Instance, InstanceSupervisor}

  @tier_point_unlock 41_262
  @amp_power_upgrade 41_261
  @renowned_tier_point_unlock 62_612
  @renowned_amp_power_upgrade 62_613
  @agent_tetch 40_534
  @path_hoard_o_tron 65_986
  @third_action_set_unlock 41_264
  @warrior_inlaid_amp_item 30_463

  setup tags do
    {:ok, account} =
      Accounts.create_account("unlock#{System.unique_integer([:positive])}@test.com", "password123")

    realm =
      List.first(Realms.list_realms()) ||
        elem(Realms.create_realm(%{name: "UnlockRealm", address: "127.0.0.1", port: 24000, type: :pve}), 1)

    {:ok, character} =
      Characters.create_character(account.id, %{
        realm_id: realm.id,
        name: "Unlocker#{System.unique_integer([:positive])}",
        sex: 0,
        race: 1,
        class: 1,
        faction_id: 167,
        world_id: 426,
        world_zone_id: 1,
        level: Map.get(tags, :level, 20),
        active_path: Map.get(tags, :active_path, 0)
      })

    for {item_id, slot} <- [{@tier_point_unlock, 0}, {@amp_power_upgrade, 1}] do
      insert_item(character, item_id, slot, 20, 99)
    end

    on_exit(fn -> Persistence.reset(character.id) end)
    {:ok, character: character}
  end

  # Enters a fresh zone instance with the character's saved action set state.
  defp enter(character) do
    world_id = 950_000 + System.unique_integer([:positive])
    {:ok, _} = InstanceSupervisor.start_instance(world_id, 1, %{id: world_id, name: "Test"})
    on_exit(fn -> InstanceSupervisor.stop_instance(world_id, 1) end)

    guid = EntityId.player(character.id)
    entity = %Entity{guid: guid, type: :player, name: character.name, level: character.level, position: {0.0, 0.0, 0.0}}
    :ok = Instance.enter({world_id, 1}, entity, Map.put(character, :appearance, nil), fake_connection())

    %{session_data: %{character_id: character.id, world_id: world_id, instance_id: 1, entity_guid: guid}}
  end

  # Forwards every packet the zone sends the player to the test.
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

  # ClientItemUse of the item in bag slot `slot`: CastingId, Location, TargetUnitId, TargetLocation, Position.
  defp use_item(state, slot, casting_id) do
    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(casting_id)
      |> PacketWriter.write_bits(1, 9)
      |> PacketWriter.write_uint32(slot)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_bits(0, 9)
      |> PacketWriter.write_uint32(0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.write_float32(0.0)
      |> PacketWriter.flush_bits()
      |> PacketWriter.to_binary()

    ItemUseHandler.handle(packet, state)
  end

  # The item as the Path Hoard-O-Tron's window lists it for the character (at the unit already open, if any).
  defp offered(item_id, character) do
    unit = Vendor.selected_unit() || 88
    assert {:ok, %{items: stock}} = Vendor.open(@path_hoard_o_tron, unit, character.id)
    Enum.find(stock, &(&1.item_id == item_id))
  end

  # The purchase of `item_id` from a unit of `vendor_id` beside the player, and the state that stands there.
  defp vendor_purchase(state, vendor_id, item_id) do
    {%{items: stock}, state} = BezgelorWorld.VendorStand.open(state, vendor_id)
    assert %{index: index} = Enum.find(stock, &(&1.item_id == item_id))

    packet =
      PacketWriter.new()
      |> PacketWriter.write_uint32(index)
      |> PacketWriter.write_uint32(1)
      |> PacketWriter.to_binary()

    {packet, state}
  end

  defp collect(ms) do
    until = System.monotonic_time(:millisecond) + ms

    Stream.repeatedly(fn ->
      receive do
        {:sent, op, data} -> {op, data}
      after
        max(until - System.monotonic_time(:millisecond), 0) -> :done
      end
    end)
    |> Enum.take_while(&(&1 != :done))
  end

  defp drain, do: collect(300)

  defp amp_power_updates(sent) do
    for {:server_amp_power_update, data} <- sent do
      {:ok, value, _} = PacketReader.read_bits(PacketReader.new(data), 16)
      value
    end
  end

  defp ability_points(sent) do
    for {:server_ability_points, data} <- sent do
      r = PacketReader.new(data)
      {:ok, available, r} = PacketReader.read_uint32(r)
      {:ok, total, _} = PacketReader.read_uint32(r)
      {available, total}
    end
  end

  defp cast_results(sent), do: for({:server_spell_cast_result, data} <- sent, do: data)

  defp quantity(character, item_id),
    do: Repo.get_by!(InventoryItem, character_id: character.id, item_id: item_id).quantity

  defp insert_item(character, item_id, slot, quantity, max_stack) do
    %InventoryItem{}
    |> InventoryItem.changeset(%{
      character_id: character.id,
      item_id: item_id,
      container_type: :bag,
      bag_index: 0,
      slot: slot,
      quantity: quantity,
      max_stack: max_stack
    })
    |> Repo.insert!()
  end

  test "Ability Tier Point Unlock gives one bonus tier point and tells the client", %{character: character} do
    state = enter(character)
    drain()

    assert {:ok, _} = use_item(state, 0, 101)
    sent = collect(1_500)

    assert cast_results(sent) == []
    assert [{_available, total}] = ability_points(sent)
    assert total == BezgelorData.Abilities.tier_points(20) + 1
    assert Persistence.load(character).bonus_tier_points == 1
    assert quantity(character, @tier_point_unlock) == 19
  end

  test "AMP Power Upgrade gives one bonus AMP power and tells the client", %{character: character} do
    state = enter(character)
    drain()

    assert {:ok, _} = use_item(state, 1, 102)
    sent = collect(1_500)

    assert cast_results(sent) == []
    assert amp_power_updates(sent) == [1]
    assert Persistence.load(character).bonus_power == 1
    assert quantity(character, @amp_power_upgrade) == 19
  end

  describe "with database-backed builds" do
    setup do
      previous = Application.get_env(:bezgelor_world, :ability_store, :db)
      Application.put_env(:bezgelor_world, :ability_store, :db)
      on_exit(fn -> Application.put_env(:bezgelor_world, :ability_store, previous) end)
      :ok
    end

    for {item_id, achievement_id, grant} <- [
          {@renowned_amp_power_upgrade, 5997, :bonus_power},
          {@renowned_tier_point_unlock, 5996, :bonus_tier_points},
          # The gold medals' of Stormtalon's Lair, Ruins of Kel Voreth, Skullcano and the Sanctuary of the Swordmaiden.
          {49_974, 5698, :bonus_power},
          {49_975, 5699, :bonus_power},
          {49_976, 5700, :bonus_tier_points},
          {49_977, 5701, :bonus_tier_points}
        ] do
      @tag level: 50
      test "#{grant} item #{item_id} grants once and remains refused after fresh entry", %{
        character: character
      } do
        item_id = unquote(item_id)
        achievement_id = unquote(achievement_id)
        grant = unquote(grant)
        insert_item(character, item_id, 2, 2, 99)
        on_exit(fn -> PlayerCache.delete(character.id) end)
        state = enter(character)
        drain()

        refute Achievements.get(character.id, achievement_id)
        sent = item_packets(state, 2, 120)
        assert_point_granted(sent, character, grant)
        assert live_build(state)[grant] == 1
        assert ActionSets.load(character.id)[grant] == 1
        assert quantity(character, item_id) == 1

        assert %{date_completed: %DateTime{}} =
                 completion = Achievements.get(character.id, achievement_id)

        assert_prerequisite_refused(state, 2, 121)

        state = reenter(state, character)
        drain()

        assert_prerequisite_refused(state, 2, 122)
        assert live_build(state)[grant] == 1
        assert ActionSets.load(character.id)[grant] == 1
        assert quantity(character, item_id) == 1
        assert Achievements.get(character.id, achievement_id) == completion
      end
    end

    # GitHub #3127: the refusal came as "You don't know how to use that", with no word of the Path level.
    test "each Path's unlock names the client's requirement for its Path and level", %{
      character: character
    } do
      for {item_id, path, level, text_id} <- [
            {49_985, 0, 15, 620_632},
            {49_986, 1, 15, 620_673},
            {49_987, 2, 15, 620_756},
            {49_988, 3, 15, 620_787},
            {49_989, 0, 30, 620_625},
            {49_990, 1, 30, 620_686},
            {49_991, 2, 30, 620_770},
            {49_992, 3, 30, 620_800}
          ] do
        assert {:ok, row} =
                 BezgelorData.Store.get_prerequisite(offered(item_id, character).prerequisite_id)

        assert %{prerequisiteTypeId0: 52, value0: ^path, prerequisiteTypeId1: 91, value1: ^level} =
                 row

        assert row.localizedTextIdFailure == text_id
      end
    end

    for {item_id, required_level, achievement_id, grant, prerequisite_id} <- [
          {49_987, 15, 5707, :bonus_power, 33_885},
          {49_991, 30, 5711, :bonus_tier_points, 33_899}
        ] do
      @tag level: 50, active_path: 2, path_point_purchase: true
      test "Scientist #{grant} purchase requires Path level #{required_level} before charging", %{
        character: character
      } do
        item_id = unquote(item_id)
        grant = unquote(grant)
        achievement_id = unquote(achievement_id)
        xp = BezgelorData.Paths.xp_for_level(2, unquote(required_level))
        scientist = %{path: 2, total_xp: xp - 1, unlocked: true, level_rewarded: 0}

        assert Vendor.buy_price(item_id) == [{1, 100}, {0, 0}]
        assert {:ok, %{gold: 301}} = DbInventory.modify_currency(character.id, :gold, 301)
        state = enter(character)
        drain()
        {packet, state} = vendor_purchase(state, @path_hoard_o_tron, item_id)

        assert {:reply_multi_world_encrypted, [{:server_generic_error, <<0x0F>>}], ^state} =
                 VendorPurchaseHandler.handle(packet, state)

        assert DbInventory.get_currency(character.id, :gold) == 301
        refute Repo.get_by(InventoryItem, character_id: character.id, item_id: item_id)

        # Another unlocked Path at its cap does not substitute for Scientist XP.
        settler_xp = BezgelorData.Paths.xp_for_level(1, 30)
        :ok = Paths.save_entry(character.id, %{scientist | path: 1, total_xp: settler_xp})
        :ok = Paths.save_entry(character.id, scientist)

        assert {:reply_multi_world_encrypted, [{:server_generic_error, <<0x0F>>}], ^state} =
                 VendorPurchaseHandler.handle(packet, state)

        assert DbInventory.get_currency(character.id, :gold) == 301
        refute Repo.get_by(InventoryItem, character_id: character.id, item_id: item_id)

        # The window says why: the client's own requirement on the item, and none once it is met.
        assert offered(item_id, character).prerequisite_id == unquote(prerequisite_id)
        :ok = Paths.save_entry(character.id, %{scientist | total_xp: xp})
        refute Map.has_key?(offered(item_id, character), :prerequisite_id)

        assert {:reply_multi_world_encrypted, packets, ^state} =
                 VendorPurchaseHandler.handle(packet, state)

        assert List.keymember?(packets, :server_item_add, 0)
        refute List.keymember?(packets, :server_generic_error, 0)
        assert DbInventory.get_currency(character.id, :gold) == 201
        item = Repo.get_by!(InventoryItem, character_id: character.id, item_id: item_id)
        assert item.quantity == 1

        assert_point_granted(item_packets(state, item.slot, 128), character, grant)
        assert ActionSets.load(character.id)[grant] == 1
        assert %{date_completed: %DateTime{}} = Achievements.get(character.id, achievement_id)
        refute Repo.get(InventoryItem, item.id)
      end
    end

    for {item_id, achievement_id, other_item_id, other_achievement_id, grant} <- [
          {49_987, 5707, 49_985, 5705, :bonus_power},
          {49_991, 5711, 49_989, 5709, :bonus_tier_points}
        ] do
      @tag level: 50
      test "an already-owned Scientist #{grant} item works below the purchase level but shares its unlock",
           %{character: character} do
        assert Paths.total_xp(character.id, 2) == 0

        used = insert_item(character, unquote(item_id), 2, 1, 1)
        other = insert_item(character, unquote(other_item_id), 3, 1, 1)
        grant = unquote(grant)
        on_exit(fn -> PlayerCache.delete(character.id) end)
        state = enter(character)
        drain()

        assert_point_granted(item_packets(state, 2, 123), character, grant)

        assert %{date_completed: %DateTime{}} =
                 Achievements.get(character.id, unquote(achievement_id))

        refute Repo.get(InventoryItem, used.id)

        state = reenter(state, character)
        drain()

        assert_prerequisite_refused(state, 3, 124)
        assert ActionSets.load(character.id)[grant] == 1
        assert Repo.get(InventoryItem, other.id) == other
        refute Achievements.get(character.id, unquote(other_achievement_id))
      end
    end

    @tag level: 50
    test "a tier unlock bought from Agent Tetch updates the client and survives a tracker restart",
         %{character: character} do
      previous = Application.get_env(:bezgelor_world, :progress_store)
      Application.put_env(:bezgelor_world, :progress_store, DbStore)

      on_exit(fn ->
        Progress.stop(character.id)
        Application.put_env(:bezgelor_world, :progress_store, previous)
      end)

      assert Vendor.buy_price(@renowned_tier_point_unlock) == [{2, 300_000}, {0, 0}]

      assert {:ok, %{renown: 300_001}} =
               DbInventory.modify_currency(character.id, :renown, 300_001)

      state = enter(character)
      assert {:ok, tracker} = Progress.start_tracker(live_info(state).connection, character)
      drain()

      {packet, state} = vendor_purchase(state, @agent_tetch, @renowned_tier_point_unlock)

      assert {:reply_multi_world_encrypted, packets, ^state} =
               VendorPurchaseHandler.handle(packet, state)

      assert List.keymember?(packets, :server_item_add, 0)
      assert DbInventory.get_currency(character.id, :renown) == 1

      item =
        Repo.get_by!(InventoryItem,
          character_id: character.id,
          item_id: @renowned_tier_point_unlock
        )

      assert item.quantity == 1
      refute Achievements.get(character.id, 5996)

      sent = item_packets(state, item.slot, 127)
      assert_point_granted(sent, character, :bonus_tier_points)

      assert [{:server_achievement_update, data}] =
               Enum.filter(sent, &match?({:server_achievement_update, _}, &1))

      assert {:ok, 0, reader} = PacketReader.read_bits(PacketReader.new(data), 1)
      assert {:ok, 1, reader} = PacketReader.read_bits(reader, 32)
      assert {:ok, 5996, _reader} = PacketReader.read_bits(reader, 15)
      assert ActionSets.load(character.id).bonus_tier_points == 1
      assert DbInventory.get_currency(character.id, :renown) == 1
      refute Repo.get(InventoryItem, item.id)

      assert :ok =
               TestHelpers.wait_until(fn ->
                 MapSet.member?(PlayerCache.get(character.id).achievements, 5996)
               end)

      assert :ok = Progress.stop(character.id)
      refute MapSet.member?(PlayerCache.get(character.id).achievements, 5996)

      state = reenter(state, character)

      assert {:ok, relogged_tracker} =
               Progress.start_tracker(live_info(state).connection, character)

      refute relogged_tracker == tracker
      assert MapSet.member?(PlayerCache.get(character.id).achievements, 5996)
      assert live_build(state).bonus_tier_points == 1
    end

    @tag level: 50
    test "a failed achievement write keeps both the gated item and its unspent point",
         %{character: character} do
      insert_item(character, @renowned_amp_power_upgrade, 2, 2, 99)
      on_exit(fn -> PlayerCache.delete(character.id) end)
      state = enter(character)
      drain()
      reject_updates("achievements", character.id)

      sent = item_packets(state, 2, 125)
      assert_refused(sent, 125)
      refute List.keymember?(sent, :server_generic_error, 0)
      refute List.keymember?(sent, :server_achievement_update, 0)
      refute List.keymember?(sent, :server_spell_cooldown_start, 0)
      refute Achievements.get(character.id, 5997)
      assert live_build(state).bonus_power == 0
      assert ActionSets.load(character.id).bonus_power == 0
      assert quantity(character, @renowned_amp_power_upgrade) == 2

      Repo.query!("DROP TRIGGER reject_unlock_item_update ON achievements")

      assert_point_granted(item_packets(state, 2, 126), character, :bonus_power)
      assert %{date_completed: %DateTime{}} = Achievements.get(character.id, 5997)
      assert ActionSets.load(character.id).bonus_power == 1
      assert quantity(character, @renowned_amp_power_upgrade) == 1
    end

    test "an AMP Power Upgrade can reach ten bonus power but cannot exceed it",
         %{character: character} do
      :ok = ActionSets.save(character.id, %{ActionSets.new_state() | bonus_power: 9})
      state = enter(character)
      drain()

      sent = item_packets(state, 1, 112)
      assert cast_results(sent) == []
      assert amp_power_updates(sent) == [10]
      assert live_build(state).bonus_power == 10
      capped = ActionSets.load(character.id)
      assert capped.bonus_power == 10
      assert quantity(character, @amp_power_upgrade) == 19

      # Use a new caster so the next refusal cannot be the first cast's cooldown.
      state = enter(character)
      drain()

      assert_cap_refused(state, 1, 113)
      assert live_build(state).bonus_power == 10
      assert ActionSets.load(character.id) == capped
      assert quantity(character, @amp_power_upgrade) == 19
    end

    test "an Ability Tier Point Unlock can reach seven bonus points but cannot exceed it",
         %{character: character} do
      :ok = ActionSets.save(character.id, %{ActionSets.new_state() | bonus_tier_points: 6})
      state = enter(character)
      drain()

      sent = item_packets(state, 0, 114)
      assert cast_results(sent) == []
      assert [{_available, total}] = ability_points(sent)
      assert total == BezgelorData.Abilities.tier_points(character.level) + 7
      assert live_build(state).bonus_tier_points == 7
      capped = ActionSets.load(character.id)
      assert capped.bonus_tier_points == 7
      assert quantity(character, @tier_point_unlock) == 19

      state = enter(character)
      drain()

      assert_cap_refused(state, 0, 115)
      assert live_build(state).bonus_tier_points == 7
      assert ActionSets.load(character.id) == capped
      assert quantity(character, @tier_point_unlock) == 19
    end

    test "a rejected AMP Power Upgrade after a failed entry read keeps the item",
         %{character: character} do
      saved = %{ActionSets.new_state() | bonus_power: 3}
      :ok = ActionSets.save(character.id, saved)
      state = enter_without_build_table(character)
      drain()

      assert live_build(state).bonus_power == 0
      sent = item_packets(state, 1, 103)
      assert_refused(sent, 103)
      assert ActionSets.load(character.id) == saved
      assert live_build(state).bonus_power == 0
      assert quantity(character, @amp_power_upgrade) == 20
    end

    @tag level: 50
    test "a third action set item survives a failed entry read and is spent only when it unlocks the set",
         %{character: character} do
      item = insert_item(character, @third_action_set_unlock, 2, 1, 1)
      copy = insert_item(character, @third_action_set_unlock, 3, 1, 1)
      state = enter_without_build_table(character)
      drain()

      sent = item_packets(state, 2, 107)
      assert_refused(sent, 107)
      refute List.keymember?(sent, :server_action_set, 0)
      refute 2 in live_build(state).unlocked_specs
      refute 2 in ActionSets.load(character.id).unlocked_specs
      assert Repo.get(InventoryItem, item.id) == item

      state = enter(character)
      drain()

      sent = item_packets(state, 2, 108)
      assert cast_results(sent) == []
      assert [{:server_action_set, data}] = Enum.filter(sent, &match?({:server_action_set, _}, &1))
      assert {:ok, 2, reader} = PacketReader.read_bits(PacketReader.new(data), 3)
      assert {:ok, 1, reader} = PacketReader.read_bits(reader, 2)
      assert {:ok, 1, _reader} = PacketReader.read_bits(reader, 6)
      assert 2 in live_build(state).unlocked_specs
      assert 2 in ActionSets.load(character.id).unlocked_specs
      refute Repo.get(InventoryItem, item.id)

      state = enter(character)
      drain()

      sent = item_packets(state, 3, 109)
      assert_refused(sent, 109)
      refute List.keymember?(sent, :server_action_set, 0)
      assert Repo.get(InventoryItem, copy.id) == copy
    end

    test "an inlaid AMP item is not spent a second time for the same unlock", %{character: character} do
      item = insert_item(character, @warrior_inlaid_amp_item, 2, 2, 99)
      state = enter(character)
      drain()

      sent = item_packets(state, 2, 110)
      assert cast_results(sent) == []
      assert List.keymember?(sent, :server_unlocked_amps, 0)
      assert 21 in live_build(state).unlocked_amps
      assert 21 in ActionSets.load(character.id).unlocked_amps
      assert Repo.get!(InventoryItem, item.id).quantity == 1

      state = enter(character)
      drain()

      sent = item_packets(state, 2, 111)
      assert_refused(sent, 111)
      refute List.keymember?(sent, :server_unlocked_amps, 0)
      assert Repo.get!(InventoryItem, item.id).quantity == 1
    end

    test "a failed build write keeps the item, and a successful cast spends one item for one point",
         %{character: character} do
      state = enter(character)
      drain()
      reject_updates("character_ability_state", character.id)

      sent = item_packets(state, 1, 104)
      assert_refused(sent, 104)
      assert ActionSets.load(character.id).bonus_power == 0
      assert live_build(state).bonus_power == 0
      assert quantity(character, @amp_power_upgrade) == 20

      Repo.query!("DROP TRIGGER reject_unlock_item_update ON character_ability_state")
      state = enter(character)
      drain()

      sent = item_packets(state, 1, 105)
      assert cast_results(sent) == []
      assert amp_power_updates(sent) == [1]
      assert ActionSets.load(character.id).bonus_power == 1
      assert live_build(state).bonus_power == 1
      assert quantity(character, @amp_power_upgrade) == 19
    end

    test "a failed item write does not grant a tier point", %{character: character} do
      state = enter(character)
      drain()
      reject_updates("inventory_items", character.id)

      sent = item_packets(state, 0, 106)
      assert_refused(sent, 106)
      assert ActionSets.load(character.id).bonus_tier_points == 0
      assert live_build(state).bonus_tier_points == 0
      assert quantity(character, @tier_point_unlock) == 20
    end
  end

  defp reenter(%{session_data: session}, character) do
    {:ok, _} = Instance.leave({session.world_id, session.instance_id}, session.entity_guid)
    PlayerCache.delete(character.id)
    enter(character)
  end

  defp enter_without_build_table(character) do
    Repo.query!("ALTER TABLE character_action_sets RENAME TO ability_item_saved_sets")

    try do
      enter(character)
    after
      Repo.query!("ALTER TABLE ability_item_saved_sets RENAME TO character_action_sets")
    end
  end

  defp live_build(state), do: live_info(state).spec

  defp live_info(%{session_data: session}) do
    state = :sys.get_state(Instance.via_tuple(session.world_id, session.instance_id))
    state.player_info[session.entity_guid]
  end

  # A refusal can arrive immediately from the handler or from its zone cast.
  defp item_packets(state, slot, casting_id) do
    reply =
      case use_item(state, slot, casting_id) do
        {:ok, _} -> []
        {:reply_multi_world_encrypted, packets, _} -> packets
      end

    reply ++ collect(1_500)
  end

  defp assert_cap_refused(state, slot, casting_id) do
    cooldowns = Map.take(live_info(state).caster, [:cooldowns, :global_cooldowns])

    sent = item_packets(state, slot, casting_id)
    assert_refused(sent, casting_id, 0x11)
    refute List.keymember?(sent, :server_spell_start, 0)
    refute List.keymember?(sent, :server_spell_cooldown_start, 0)
    assert Map.take(live_info(state).caster, [:cooldowns, :global_cooldowns]) == cooldowns
  end

  defp assert_prerequisite_refused(state, slot, casting_id) do
    cooldowns = Map.take(live_info(state).caster, [:cooldowns, :global_cooldowns])

    sent = item_packets(state, slot, casting_id)
    assert_refused(sent, casting_id)
    assert List.keymember?(sent, :server_generic_error, 0)
    refute List.keymember?(sent, :server_spell_start, 0)
    refute List.keymember?(sent, :server_spell_cooldown_start, 0)
    assert Map.take(live_info(state).caster, [:cooldowns, :global_cooldowns]) == cooldowns
  end

  defp assert_point_granted(sent, character, grant) do
    assert cast_results(sent) == []

    case grant do
      :bonus_power ->
        assert amp_power_updates(sent) == [1]

      :bonus_tier_points ->
        assert [{_available, total}] = ability_points(sent)
        assert total == BezgelorData.Abilities.tier_points(character.level) + 1
    end
  end

  defp assert_refused(sent, casting_id, expected_result \\ nil) do
    assert [data] = cast_results(sent)
    reader = PacketReader.new(data)
    assert {:ok, ^casting_id, reader} = PacketReader.read_uint32(reader)
    assert {:ok, _spell, reader} = PacketReader.read_bits(reader, 18)
    assert {:ok, result, _reader} = PacketReader.read_bits(reader, 9)
    assert result != 0
    if expected_result, do: assert(result == expected_result)
    assert amp_power_updates(sent) == []
    assert ability_points(sent) == []
    refute List.keymember?(sent, :server_item_delete, 0)
    refute List.keymember?(sent, :server_item_stack_count_update, 0)
    refute List.keymember?(sent, :server_spell_go, 0)
  end

  defp reject_updates(table, character_id) do
    Repo.query!("""
    CREATE FUNCTION reject_unlock_item_update() RETURNS trigger AS $$
    BEGIN RAISE EXCEPTION 'injected progression item persistence failure'; END
    $$ LANGUAGE plpgsql
    """)

    Repo.query!("""
    CREATE TRIGGER reject_unlock_item_update BEFORE INSERT OR UPDATE ON #{table}
    FOR EACH ROW WHEN (NEW.character_id = #{character_id})
    EXECUTE FUNCTION reject_unlock_item_update()
    """)
  end
end
