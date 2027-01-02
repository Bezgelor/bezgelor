defmodule BezgelorWorld.Tradeskills.FlowTest do
  @moduledoc """
  Tradeskills and crafting through the database: learning and swapping,
  ProfessionsLoad, XP and tiers, atomic work orders (auto-craft, grid with
  discovery, circuit), the supply satchel.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{Crafting, Inventory, SupplySatchel, Tradeskills}
  alias BezgelorWorld.Handler.TradeskillHandler
  alias BezgelorWorld.SupplySatchel.Moves
  alias BezgelorWorld.Tradeskills.Modifiers

  @mining 13
  @relic_hunter 18
  @technologist 16
  @weaponsmith 1
  @cooking 2

  setup do
    {_account, character} = account_with_character()
    %{character: %{id: character.id, name: character.name, level: 10}, cid: character.id}
  end

  defp ctx(character), do: %{character: character, session: %{}, station_check: fn _, _, _ -> true end}

  defp give(cid, item_id, count) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, count, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  # Every packet must encode (item reasons, widths) as the handler would send it.
  defp encodes!(packets) do
    for p <- packets do
      {op, bin} = BezgelorWorld.Housing.encode(p)
      assert is_atom(op) and is_binary(bin)
    end

    packets
  end

  describe "learning" do
    test "world entry grants the hobbies and sends ProfessionsLoad", %{cid: cid} do
      assert [%P.ServerProfessionsLoad{professions: profs, relearn_cooldown: 0}, %P.ServerProfessionModifiers{}] = Tradeskills.enter_world(cid, 50)
      assert Enum.map(profs, & &1.tradeskill_id) == [2, 20, 22]
      # idempotent
      [%P.ServerProfessionsLoad{professions: again}, _] = Tradeskills.enter_world(cid, 50)
      assert length(again) == 3
    end

    test "learn two, swap with a cost and cooldown, relearn keeps progress", %{character: c, cid: cid} do
      # (Mining also hands out its Novice Laser Pickaxe: a ServerItemAdd, see starter_tools_test)
      assert {:ok, [%P.ServerProfessionUpdate{profession: %{tradeskill_id: @mining, active: true}}, %BezgelorProtocol.Packets.World.ServerItemAdd{item_id: 12_631}]} =
               Tradeskills.learn(c, @mining, 0)
      assert {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
      assert {:error, :max_tradeskills} = Tradeskills.learn(c, @relic_hunter, 0)

      {_, _} = Tradeskills.award_xp(cid, @mining, 1500, :harvest)
      assert {:ok, packets} = Tradeskills.learn(c, @relic_hunter, @mining)
      assert Enum.any?(packets, &match?(%P.ServerProfessionUpdate{profession: %{tradeskill_id: @mining, active: false, xp: 1500}}, &1))
      assert Enum.any?(packets, &match?(%P.ServerTradeskillRelearnCooldown{cooldown: 0}, &1))

      # Second swap: mining (tier 2, relearnCost 10 000) needs credits, then starts the cooldown
      assert {:error, :insufficient_funds} = Tradeskills.learn(c, @mining, @relic_hunter)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 20_000)
      assert {:ok, packets} = Tradeskills.learn(c, @mining, @relic_hunter)
      assert Enum.any?(packets, &match?(%P.ServerTradeskillRelearnCooldown{cooldown: 86_400}, &1))
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == 10_000
      assert %{xp: 1500, active: true} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == @mining))

      assert {:error, :relearn_cooldown} = Tradeskills.learn(c, @relic_hunter, @mining)
      assert %P.ServerProfessionsLoad{relearn_cooldown: cd} = Tradeskills.professions_load(cid)
      assert cd > 86_000
    end

    # The client shows end minus now, unsigned: past the end about 50 days, until it is sent a 0.
    test "the client is told when the cooldown ends", %{cid: cid} do
      soon = DateTime.add(DateTime.utc_now(), 3, :second)
      Db.put_relearn_cooldown(cid, soon, 2)

      assert [%P.ServerProfessionsLoad{relearn_cooldown: left}, _] =
               Tradeskills.enter_world(cid, 50)

      assert left in 1..3
      # A zone change on the way: one message all the same.
      Tradeskills.enter_world(cid, 50)

      # The work for the connection process (BezgelorProtocol.Connection's `:run`)
      assert_receive {:run, _from, _ref, fun}, 5_000
      state = %{session_data: %{character_id: cid, entity_guid: 1}}
      assert {:ok, [{:server_tradeskill_relearn_cooldown, <<0::32>>}], ^state} = fun.(state)
      refute_receive {:run, _, _, _}, 1_000

      # The player has gone on with another character.
      other = %{session_data: %{character_id: cid + 1, entity_guid: 1}}
      assert {:ok, [], ^other} = fun.(other)

      # Back at character select, where the session still names the character: nothing is sent.
      select = %{session_data: %{character_id: cid}}
      assert {:ok, [], ^select} = fun.(select)

      # A new swap meanwhile: its own end counts.
      Db.put_relearn_cooldown(cid, DateTime.add(DateTime.utc_now(), 3600, :second), 3)
      assert {:ok, [], ^state} = fun.(state)
    end

    test "XP raises the tier", %{character: c, cid: cid} do
      {:ok, _} = Tradeskills.learn(c, @mining, 0)
      assert {1200, [%P.ServerProfessionUpdate{profession: %{xp: 1200}}]} = Tradeskills.award_xp(cid, @mining, 1200, :harvest)
      assert Tradeskills.tiers(cid)[@mining] == 2
      assert {0, []} = Tradeskills.award_xp(cid, @relic_hunter, 50, :harvest)
    end
  end

  describe "auto-craft work orders" do
    # Technologist 2958 (auto-learn, auto-craft, tier 1): 2 Standard Omni-Plasm + 5 Yellowbell -> 5 Yellowbell Serum
    setup %{character: c, cid: cid} do
      {:ok, _} = Tradeskills.learn(c, @technologist, 0)
      Tradeskills.enter_world(cid, 50)
      :ok
    end

    test "materials from satchel and bags are consumed exactly; output and XP granted", %{character: c, cid: cid} do
      # Omni-plasm in the satchel, yellowbell in the bags
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_781, 10)
      Db.put_satchel(cid, satchel)
      give(cid, 14_426, 12)

      assert {:ok, packets} = Crafting.auto_craft(ctx(c), %{schematic_id: 2958, station_unit_id: 1, count: 2})
      encodes!(packets)
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true, item_id: 14_978}, &1))
      assert Enum.any?(packets, &match?(%P.ServerSupplySatchelUpdate{stack_count: 6}, &1))
      assert SupplySatchel.count(SupplySatchel.load(cid), 14_781) == 6
      assert count(cid, 14_426) == 2
      assert count(cid, 14_978) == 10
      assert %{xp: 20} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == @technologist))
    end

    test "the achievement event counts crafts, not the items they make", %{character: c, cid: cid} do
      {:ok, _} = Registry.register(BezgelorWorld.Progress.Registry, cid, nil)
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_781, 10)
      Db.put_satchel(cid, satchel)
      give(cid, 14_426, 20)

      # schematic 2958 makes 5 of item 14_978 per craft
      assert {:ok, _} = Crafting.auto_craft(ctx(c), %{schematic_id: 2958, station_unit_id: 1, count: 1})
      assert_receive {:progress, {:craft, 14_978, 1}}
      assert {:ok, _} = Crafting.auto_craft(ctx(c), %{schematic_id: 2958, station_unit_id: 1, count: 2})
      assert_receive {:progress, {:craft, 14_978, 2}}
    end

    test "missing materials change nothing", %{character: c, cid: cid} do
      give(cid, 14_426, 5)
      Db.put_satchel(cid, %{11 => 1})
      assert {:error, :missing_materials} = Crafting.auto_craft(ctx(c), %{schematic_id: 2958, station_unit_id: 1, count: 1})
      assert count(cid, 14_426) == 5
      assert SupplySatchel.load(cid) == %{11 => 1}
    end

    # Report 2462: a craft the client still shows and the server does not keep (a refused rune craft)
    # is cleared by ClientCraftingAbandon with the empty ServerCraftingCurrentCraft, not silence.
    test "abandon with no craft on the server still clears the client's craft", %{character: c} do
      assert {:ok, [%P.ServerCraftingCurrentCraft{}]} = Crafting.abandon(ctx(c))
    end

    test "full bags roll the whole order back", %{character: c, cid: cid} do
      Db.put_satchel(cid, %{11 => 2})
      # 6 Yellowbell: the stack stays (one left), so no slot frees up
      give(cid, 14_426, 6)
      # Fill the 16 bag slots with unstackable items
      for _ <- 1..15, do: give(cid, 1, 1)
      assert {:error, :item_inventory_full} = Crafting.auto_craft(ctx(c), %{schematic_id: 2958, station_unit_id: 1, count: 1})
      assert count(cid, 14_426) == 6
      assert SupplySatchel.load(cid) == %{11 => 2}
    end

    test "a work order refused while earlier changes are saved takes nothing and says so", %{character: c, cid: cid} do
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_781, 2)
      Db.put_satchel(cid, satchel)
      give(cid, 14_426, 5)
      order = %{schematic_id: 2958, station_unit_id: 1, count: 1}
      before = {count(cid, 14_426), SupplySatchel.load(cid)}
      BezgelorWorld.MetLocks.next("inventory_items")

      assert {:ok, [%P.ServerCraftingFinish{pass: false, schematic_id: 2958}, %BezgelorProtocol.Packets.World.Chat.ServerChat{}]} =
               TradeskillHandler.run(ctx(c), :client_crafting_craft_item_auto_craft, order)

      assert {count(cid, 14_426), SupplySatchel.load(cid)} == before
      assert {:ok, packets} = TradeskillHandler.run(ctx(c), :client_crafting_craft_item_auto_craft, order)
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true}, &1))
      assert {count(cid, 14_426), SupplySatchel.load(cid), count(cid, 14_978)} == {0, %{}, 5}
    end

    test "unknown schematics, stations and counts", %{character: c, cid: cid} do
      assert {:error, :unknown_schematic} = Crafting.auto_craft(ctx(c), %{schematic_id: 999_999, station_unit_id: 1, count: 1})
      # A Weaponsmith schematic the character doesn't know
      assert {:error, :unknown_schematic} = Crafting.auto_craft(ctx(c), %{schematic_id: 5599, station_unit_id: 1, count: 1})
      no_station = %{ctx(c) | station_check: fn _, _, _ -> false end}
      Db.put_satchel(cid, %{11 => 2})
      give(cid, 14_426, 5)
      assert {:error, :no_station} = Crafting.auto_craft(no_station, %{schematic_id: 2958, station_unit_id: 1, count: 1})
    end
  end

  describe "talent bonuses" do
    # Technologist 2958: 2 Standard Omni-Plasm (satchel) + 5 Yellowbell -> 5 Yellowbell Serum (14_978), 10 XP per craft
    setup %{character: c, cid: cid} do
      {:ok, _} = Tradeskills.learn(c, @technologist, 0)
      Tradeskills.enter_world(cid, 50)
      :ok
    end

    defp entry(type, attrs \\ %{}) do
      Map.merge(%{bonus_id: 0, type: type, tradeskill_id: @technologist, item_type_id: 0, material_type_id: 0, value: 1.0, int: 0}, attrs)
    end

    test "cheaper materials, more output and more XP, conserving what is consumed", %{character: c, cid: cid} do
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_781, 10)
      Db.put_satchel(cid, satchel)
      give(cid, 14_426, 12)
      yellowbell_type = BezgelorData.Tradeskills.item_type(14_426)

      mods = [
        # Yellowbell costs 2 less per craft (5 -> 3), output x2, XP x1.5
        entry(6, %{value: 2.0, material_type_id: yellowbell_type}),
        entry(10, %{value: 2.0}),
        entry(5, %{value: 1.5})
      ]

      assert {:ok, packets} = Crafting.auto_craft(Map.put(ctx(c), :modifiers, mods), %{schematic_id: 2958, station_unit_id: 1, count: 2})
      encodes!(packets)
      assert count(cid, 14_426) == 12 - 2 * 3
      assert SupplySatchel.count(SupplySatchel.load(cid), 14_781) == 6
      assert count(cid, 14_978) == 2 * 10
      # 2 crafts x 10 XP x 1.5
      assert %{xp: 30} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == @technologist))
    end

    test "a free roll costs nothing of its type and reports the material returned", %{character: c, cid: cid} do
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_781, 10)
      Db.put_satchel(cid, satchel)
      give(cid, 14_426, 5)
      omni_type = BezgelorData.Tradeskills.item_type(14_781)
      mods = [entry(11, %{value: 0.5, material_type_id: omni_type})]

      always = ctx(c) |> Map.put(:modifiers, mods) |> Map.put(:rand, fn -> 0.1 end)
      assert {:ok, packets} = Crafting.auto_craft(always, %{schematic_id: 2958, station_unit_id: 1, count: 1})
      assert SupplySatchel.count(SupplySatchel.load(cid), 14_781) == 10
      assert count(cid, 14_426) == 0
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{materials_returned: [14_781]}, &1))

      # never: the omni-plasm is taken
      give(cid, 14_426, 5)
      never = ctx(c) |> Map.put(:modifiers, mods) |> Map.put(:rand, fn -> 0.9 end)
      assert {:ok, _} = Crafting.auto_craft(never, %{schematic_id: 2958, station_unit_id: 1, count: 1})
      assert SupplySatchel.count(SupplySatchel.load(cid), 14_781) == 8
    end

    test "talents come from the picks and reach the client as ServerProfessionModifiers", %{character: c, cid: cid} do
      # Weaponsmith talent tier 1 (3 points): 359 failure rate, 360 charge range, 361 maximum overcharge
      {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
      assert Tradeskills.modifiers(cid) == []

      Db.put_tradeskill(cid, @weaponsmith, %{talent_points: 3})
      assert {:ok, packets} = Tradeskills.pick_talent(c, @weaponsmith, 0, 359)
      assert %P.ServerProfessionModifiers{modifiers: mods} = Enum.find(packets, &match?(%P.ServerProfessionModifiers{}, &1))
      assert Enum.sort(Enum.map(mods, & &1.type)) == [8, 13]
      assert Enum.all?(Tradeskills.modifiers(cid), &(&1.bonus_id == 359))
      encodes!(packets)

      Db.put_tradeskill(cid, @weaponsmith, %{active: false})
      assert Tradeskills.modifiers(cid) == []
      Db.put_tradeskill(cid, @weaponsmith, %{active: true})

      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :crafting_vouchers, 1_000)
      assert {:ok, packets} = Tradeskills.reset_talents(c, @weaponsmith)
      assert %P.ServerProfessionModifiers{modifiers: []} = Enum.find(packets, &match?(%P.ServerProfessionModifiers{}, &1))
      assert Tradeskills.modifiers(cid) == []
    end

    test "a talent offered by several tiers is picked in the tier the client names", %{character: c, cid: cid} do
      # Weaponsmith: 306, 308 and 303 are the talents of the 6, 15 and 24 point tiers. The client
      # numbers tiers from 0 (CraftingLib.PickTradeskillTalent sends nTalentTier - 1).
      {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
      Db.put_tradeskill(cid, @weaponsmith, %{talent_points: 24})
      pick = &TradeskillHandler.run(ctx(c), :client_tradeskill_pick_talent, %{tradeskill_id: @weaponsmith, tier: &1, bonus_id: &2})

      assert {:ok, _} = pick.(1, 306)
      # the fifth tier: a talent of its own row, one the second tier also offers
      assert {:ok, [%P.ServerProfessionUpdate{profession: %{talents: talents}}, _]} = pick.(4, 308)
      assert Enum.take(talents, 5) == [0, 306, 0, 0, 308]
      # the eighth: the talent already picked in the second tier, a second time
      assert {:ok, [%P.ServerProfessionUpdate{profession: %{talents: talents}} = update, modifiers]} = pick.(7, 306)
      assert Enum.take(talents, 8) == [0, 306, 0, 0, 308, 0, 0, 306]
      encodes!([update, modifiers])

      # both picks of 306 count (type 9, charge precision)
      assert cid |> Tradeskills.modifiers() |> Modifiers.sum(9, @weaponsmith) == 2.0
      assert Enum.count(modifiers.modifiers, &(&1.type == 9)) == 2
    end

    test "world entry sends the modifiers after the professions", %{cid: cid} do
      assert [%P.ServerProfessionsLoad{}, %P.ServerProfessionModifiers{modifiers: []}] = Tradeskills.enter_world(cid, 50)
    end
  end

  describe "grid crafts (cooking)" do
    # Cooking 1098 (taught): 2 Shellark Meat + 2 Stoutroot -> 3 x 18520; variant 1099 is discoverable.
    setup %{cid: cid} do
      Tradeskills.enter_world(cid, 50)
      {:ok, _} = Tradeskills.teach_schematic(cid, 1098, :admin)
      give(cid, 14_266, 4)
      give(cid, 15_482, 4)
      :ok
    end

    test "start, miss, base output with hot/cold", %{character: c, cid: cid} do
      # The bag messages of the materials taken, then the craft
      assert {:ok, start} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      assert %P.ServerCraftingCurrentCraft{schematic_id: 1098, discovery_x: +0.0} = List.last(start)

      # The variant got this character's coordinate
      assert %{discovery_x: x} = Enum.find(Db.list_schematics(cid), &(&1.schematic_id == 1099))
      assert is_float(x)

      assert {:ok, packets} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert %P.ServerCraftingFinish{pass: true, schematic_id: 1098, item_id: 18_520, hot_or_cold: hc} =
               Enum.find(packets, &match?(%P.ServerCraftingFinish{}, &1))

      assert hc in 0..2
      assert count(cid, 18_520) == 3
      assert count(cid, 14_266) == 2
      assert Db.crafting_state(cid).current_craft == nil
    end

    # Retail takes the materials when the craft starts (the client's texts 729059 and 581643: spent
    # when a craft begins, lost on an abandon). The client fires UpdateInventory at once for the first bag
    # change after a quiet 200 ms and defers any further one by up to 200 ms (WildStar64 0x1400a8020,
    # the GameMgr+0xe88 throttle armed by the item handlers). A completion that changes the bag more than
    # once therefore redraws CraftingGrid after ServerCraftingFinish has cleared the craft, and the grid
    # shows its Preview banner (or the missing-ingredients panel) over the Crafting Result.
    test "the materials go at the start; the completion changes the bag once, before the finish", %{character: c, cid: cid} do
      assert {:ok, start} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      encodes!(start)
      assert count(cid, 14_266) == 2
      assert count(cid, 15_482) == 2

      assert {:ok, packets} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      encodes!(packets)
      {before_finish, [%P.ServerCraftingFinish{pass: true}]} = Enum.split(packets, -1)

      bag =
        Enum.filter(before_finish, fn p ->
          match?(%BezgelorProtocol.Packets.World.ServerItemAdd{}, p) or
            match?(%BezgelorProtocol.Packets.World.ServerItemDelete{}, p) or
            match?(%BezgelorProtocol.Packets.World.ServerItemStackCountUpdate{}, p)
        end)

      assert [%BezgelorProtocol.Packets.World.ServerItemAdd{item_id: 18_520}] = bag
      assert count(cid, 18_520) == 3
      assert count(cid, 14_266) == 2
    end

    test "the start takes the catalyst too; the completion takes nothing more", %{character: c, cid: cid} do
      # 24441: an item that is TradeskillCatalyst 2
      catalyst = 24_441
      give(cid, catalyst, 1)
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: catalyst})
      assert count(cid, catalyst) == 0
      assert %{"paid" => true, "materials" => [_ | _]} = Db.crafting_state(cid).current_craft
      {:ok, _} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert count(cid, 14_266) == 2
      assert count(cid, 15_482) == 2
      assert count(cid, catalyst) == 0
    end

    test "a talent's free-material roll is made at the start and named in the finish", %{character: c, cid: cid} do
      # Type 11: a chance (here certain) that a craft costs nothing of a material type (0 = every material)
      mods = [%{bonus_id: 1, type: 11, tradeskill_id: @cooking, item_type_id: 0, material_type_id: 0, value: 1.0, int: 0}]
      ctx = Map.merge(ctx(c), %{modifiers: mods, rand: fn -> 0.0 end})

      {:ok, _} = Crafting.start(ctx, %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      assert %{"returned" => [_ | _] = returned} = Db.crafting_state(cid).current_craft
      for item <- returned, do: assert(count(cid, item) == 4)
      {:ok, packets} = Crafting.complete(ctx, :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert %P.ServerCraftingFinish{materials_returned: finish_returned} = List.last(packets)
      assert Enum.sort(finish_returned) == Enum.sort(returned)
      for item <- returned, do: assert(count(cid, item) == 4)
    end

    test "a second Start while a craft runs: the same recipe resumes it, another is refused, nothing more is taken", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      assert {:ok, [%P.ServerCraftingCurrentCraft{schematic_id: 1098}]} =
               Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})

      assert count(cid, 14_266) == 2
      {:ok, _} = Tradeskills.teach_schematic(cid, 1100, :admin)
      assert {:error, :craft_in_progress} = Crafting.start(ctx(c), %{schematic_id: 1100, station_unit_id: 1, catalyst_item_id: 0})
      assert %{"schematic_id" => 1098} = Db.crafting_state(cid).current_craft
    end

    test "a refused Start gives the client the craft the server has, or none, and says why", %{
      character: c,
      cid: cid
    } do
      start = fn ctx, attrs ->
        request = Map.merge(%{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0}, attrs)
        assert {:ok, packets} = TradeskillHandler.run(ctx, :client_crafting_craft_item, request)
        encodes!(packets)
        packets
      end

      told = fn packets ->
        assert [
                 %P.ServerCraftingCurrentCraft{schematic_id: schematic},
                 %BezgelorProtocol.Packets.World.Chat.ServerChat{text: text}
               ] = packets

        {schematic, text}
      end

      far = %{ctx(c) | station_check: fn _, _, _ -> false end}
      assert told.(start.(far, %{})) == {0, "You need to be at a crafting station to make this."}

      # an item that is no catalyst; a catalyst the character does not have
      assert told.(start.(ctx(c), %{catalyst_item_id: 14_266})) ==
               {0, "This can't be crafted right now."}

      assert told.(start.(ctx(c), %{catalyst_item_id: 24_441})) ==
               {0, "You don't have the catalyst for this."}

      # earlier changes still being saved: nothing is taken
      BezgelorWorld.MetLocks.next("inventory_items")
      assert {0, "Your last changes are still being saved." <> _} = told.(start.(ctx(c), %{}))
      assert count(cid, 14_266) == 4

      assert %P.ServerCraftingCurrentCraft{schematic_id: 1098} = List.last(start.(ctx(c), %{}))
      {:ok, _} = Tradeskills.teach_schematic(cid, 1100, :admin)

      assert told.(start.(ctx(c), %{schematic_id: 1100})) ==
               {1098, "Finish or abandon the item you are crafting first."}

      assert %{"schematic_id" => 1098, "paid" => true} = Db.crafting_state(cid).current_craft
    end

    test "after a relog the started craft resumes and completes from the spent materials", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      # The rest of the materials leave the bag (sold, say): the craft was paid for at the start
      {:ok, _} = cid |> Inventory.load() |> Inventory.remove_count(14_266, 2, :admin) |> Inventory.commit()
      assert [%P.ServerCraftingCurrentCraft{schematic_id: 1098}] = Crafting.resume(cid)
      assert {:ok, packets} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert %P.ServerCraftingFinish{pass: true} = List.last(packets)
      assert count(cid, 18_520) == 3
    end

    test "abandoning a started craft loses its materials", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      assert {:ok, [%P.ServerCraftingCurrentCraft{schematic_id: 0}]} = Crafting.abandon(ctx(c))
      assert Db.crafting_state(cid).current_craft == nil
      assert count(cid, 14_266) == 2
      assert count(cid, 15_482) == 2
    end

    test "a refused completion of a paid craft keeps it: the client gets the craft back", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      away = Map.put(ctx(c), :station_check, fn _, _, _ -> false end)
      assert {:error, :no_station} = Crafting.complete(away, :grid, %{schematic_id: 1098, station_unit_id: 1})

      assert [%P.ServerCraftingFinish{pass: false, schematic_id: 1098}, %P.ServerCraftingCurrentCraft{schematic_id: 1098}] =
               Crafting.refused_completion(cid, 1098, :no_station)

      assert %{"schematic_id" => 1098, "paid" => true} = Db.crafting_state(cid).current_craft
      assert {:ok, _} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert count(cid, 18_520) == 3
    end

    test "full bags at completion: refused, the craft is kept, it completes once there is room", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      # The two material stacks are left at 2 each (no slot frees); fill the rest of the 16 slots
      for _ <- 1..14, do: give(cid, 1, 1)
      assert {:error, :item_inventory_full} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})

      assert [%BezgelorProtocol.Packets.World.ServerItemError{error_code: :item_inventory_full}, %P.ServerCraftingFinish{pass: false}, %P.ServerCraftingCurrentCraft{}] =
               Crafting.refused_completion(cid, 1098, :item_inventory_full)

      assert %{"paid" => true} = Db.crafting_state(cid).current_craft
    end

    test "an unpaid craft stored before this change still takes its materials at completion", %{character: c, cid: cid} do
      Db.put_current_craft(cid, %{
        "schematic_id" => 1098,
        "station_unit_id" => 1,
        "kind" => "grid",
        "x" => 0.0,
        "y" => 0.0,
        "additives" => [],
        "catalyst_item_id" => 0
      })

      assert {:ok, _} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      assert count(cid, 14_266) == 2
      assert count(cid, 18_520) == 3
      assert [%P.ServerCraftingFinish{pass: false}] = Crafting.refused_completion(cid, 1098, :no_craft)
    end

    test "landing on the variant's coordinate discovers and crafts it", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      %{discovery_x: x, discovery_y: y} = Enum.find(Db.list_schematics(cid), &(&1.schematic_id == 1099))
      craft = Db.crafting_state(cid).current_craft
      Db.put_current_craft(cid, %{craft | "x" => x, "y" => y})

      assert {:ok, packets} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: nil})
      encodes!(packets)
      assert Enum.any?(packets, &match?(%P.ServerSchematicAddLearned{schematic_id: 1099}, &1))
      assert %P.ServerCraftingFinish{schematic_id: 1099, item_id: 18_521, hot_or_cold: 3} = List.last(packets)
      assert %{learned: true} = Enum.find(Db.list_schematics(cid), &(&1.schematic_id == 1099))
      assert %P.ServerProfessionsLoad{learned: learned, discovered: [{1099, ^x, ^y}], discovered_flags: [flags]} =
               Tradeskills.professions_load(cid)

      assert 1099 in learned
      assert flags != 0
    end

    # The coordinate window is an additive store (CraftingGrid.lua: GetAvailableAdditives with each
    # item's buy price, unaffordable ones coloured): the player owns no additive. Reports #261, #514
    # and the "bar at 100 %" crafts: the server asked for the item and refused (missing_materials).
    test "an additive is bought: no item needed, its buy price paid in credits when the craft completes", %{character: c, cid: cid} do
      # 17194: a tier-1 Cooking additive (vector 0, 0.75)
      additive = 17_194
      # its buy price, the client's GetBuyPrice (credits)
      assert [{1, price} | _] = BezgelorWorld.Vendor.buy_price(additive)
      assert price > 0
      assert count(cid, additive) == 0

      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})

      # Too few credits: refused, the cursor stays
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, price - 1)
      assert {:error, :insufficient_funds} = Crafting.add_additive(ctx(c), %{additive_item_id: additive})
      assert %{"additives" => [], "x" => +0.0} = Db.crafting_state(cid).current_craft

      # Enough: the cursor moves, nothing is paid yet
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 1)
      assert {:ok, [%P.ServerCraftingCurrentCraft{additive_count: 1, discovery_y: y}]} =
               Crafting.add_additive(ctx(c), %{additive_item_id: additive})

      assert y > 0.0
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == price

      # Completion pays for it with the materials, and tells the client its credits
      assert {:ok, packets} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
      encodes!(packets)
      assert %P.ServerCraftingFinish{pass: true} = List.last(packets)
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{}, &1))
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == 0
      assert count(cid, 14_266) == 2
    end

    test "every additive is priced in credits" do
      additives =
        for row <- BezgelorData.Store.list(:item_tradeskill), Map.get(row, :tradeskillAdditiveId, 0) != 0, do: row.id

      assert length(additives) > 100

      for item <- additives do
        assert [{1, amount} | _] = BezgelorWorld.Vendor.buy_price(item), "additive #{item}"
        assert amount > 0, "additive #{item}"
      end
    end

    test "abandon forgets the craft; what the start took stays taken", %{character: c, cid: cid} do
      {:ok, _} = Crafting.start(ctx(c), %{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0})
      assert [%P.ServerCraftingCurrentCraft{schematic_id: 1098}] = Crafting.resume(cid)
      assert {:ok, [%P.ServerCraftingCurrentCraft{schematic_id: 0}]} = Crafting.abandon(ctx(c))
      assert Crafting.resume(cid) == []
      assert count(cid, 14_266) == 2
      assert {:error, :no_craft} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
    end

    test "cooking is a hobby: no trainer needed", %{cid: cid} do
      assert Tradeskills.tiers(cid)[@cooking] == 1
    end
  end

  describe "supply satchel moves" do
    test "the admin tool sets a slot to the amount, up or down", %{cid: cid} do
      for amount <- [40, 5, 0] do
        assert :ok = Tradeskills.Admin.set_satchel(cid, 81_821, amount)
        assert Map.get(SupplySatchel.load(cid), 165, 0) == amount
      end
    end

    test "to the satchel and back", %{character: c, cid: cid} do
      give(cid, 81_821, 30)
      [item] = cid |> Inventory.load() |> Inventory.items() |> Enum.filter(&(&1.item_id == 81_821))
      assert {:ok, packets} = Moves.to_satchel(c, %{item_guid: item.id, amount: 20})
      encodes!(packets)
      assert Enum.any?(packets, &match?(%P.ServerSupplySatchelUpdate{material_id: 165, stack_count: 20}, &1))
      assert count(cid, 81_821) == 10

      assert {:ok, packets} = Moves.from_satchel(c, %{material_id: 165, amount: 5, location: 1, bag_index: 0})
      encodes!(packets)
      assert count(cid, 81_821) == 15
      assert SupplySatchel.load(cid) == %{165 => 15}
      assert {:error, :not_enough} = Moves.from_satchel(c, %{material_id: 165, amount: 99, location: 1, bag_index: 0})
    end
  end

  describe "talents and tradeskill achievements" do
    test "crafting feeds achievement type 35; its reward gives a talent point and a schematic", %{character: c, cid: cid} do
      assert BezgelorWorld.Progress.Engine.probes({:craft, 14_838, 4}) == [{:craft_item, 14_838, 0, 4}]
      assert BezgelorWorld.Progress.Engine.probes({:tradeskill_tier, 34}) == [{:tradeskill_tier, 34, 0, 1}]
      assert %{kind: :craft_item} = BezgelorData.AchievementTypes.info(35)

      {:ok, _} = Tradeskills.learn(c, @technologist, 0)
      # 1471: "craft 3 x 14838" (Technologist): 1 talent point, schematic 2954
      packets = Tradeskills.achievement_reward(cid, 1471)
      assert Enum.any?(packets, &match?(%P.ServerProfessionUpdate{profession: %{tradeskill_id: @technologist, talent_points: 1}}, &1))
      assert Enum.any?(packets, &match?(%P.ServerSchematicAddLearned{schematic_id: 2954}, &1))
      assert Tradeskills.achievement_reward(cid, 1) == []
    end

    test "pick and reset talents through the database", %{character: c, cid: cid} do
      {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
      assert {:error, :not_enough_points} = Tradeskills.pick_talent(c, @weaponsmith, 0, 360)
      Db.put_tradeskill(cid, @weaponsmith, %{talent_points: 3})
      assert {:ok, [%P.ServerProfessionUpdate{profession: %{talents: [360 | _]}} = u, %P.ServerProfessionModifiers{}]} = Tradeskills.pick_talent(c, @weaponsmith, 0, 360)
      encodes!([u])
      assert {:error, :insufficient_funds} = Tradeskills.reset_talents(c, @weaponsmith)
      # Resetting costs crafting vouchers (the tier's respecCost: 100 for the Weaponsmith's first tier)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :gold, 10_000)
      assert {:error, :insufficient_funds} = Tradeskills.reset_talents(c, @weaponsmith)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :crafting_vouchers, 150)
      assert {:ok, packets} = Tradeskills.reset_talents(c, @weaponsmith)
      encodes!(packets)
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{stat: 3, new_value: 50}, &1))
      assert BezgelorDb.Inventory.get_currency(cid, :crafting_vouchers) == 50
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == 10_000
      assert %{talents: []} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == @weaponsmith))
    end
  end
end
