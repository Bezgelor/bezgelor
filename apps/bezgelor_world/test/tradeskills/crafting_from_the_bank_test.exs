defmodule BezgelorWorld.Crafting.FromTheBankTest do
  @moduledoc """
  A craft takes its materials and its power core from the supply satchel, then the bags, then the bank, where the client
  counts them. Catalysts come from the satchel and the bags only. A grid craft takes its materials when it starts, a
  circuit craft when it completes.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerItemDelete, ServerItemStackCountUpdate}
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{Crafting, Handler.TradeskillHandler, Inventory, SupplySatchel, Tradeskills}

  @weaponsmith 1
  @iron 81_821
  @wiring 81_866
  @core 84_106

  setup do
    {_account, character} = account_with_character()
    c = %{id: character.id, name: character.name, level: 10}
    cid = character.id
    {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
    Tradeskills.enter_world(cid, 50)
    {:ok, _} = Tradeskills.teach_schematic(cid, 1098, :admin)
    %{character: c, cid: cid}
  end

  defp give(cid, item_id, count, location \\ 1) do
    {:ok, model} =
      cid |> Inventory.load() |> Inventory.create(item_id, count, :admin, location: location)

    {:ok, _} = Inventory.commit(model)
  end

  defp satchel!(cid, item_id, count) do
    {satchel, _, _} = SupplySatchel.add(SupplySatchel.load(cid), item_id, count)
    BezgelorDb.Tradeskills.put_satchel(cid, satchel)
  end

  defp count(cid, item_id) do
    model = Inventory.load(cid)

    Inventory.item_count(model, item_id) + Inventory.bank_count(model, item_id) +
      SupplySatchel.count(SupplySatchel.load(cid), item_id)
  end

  defp bank_count(cid, item_id), do: cid |> Inventory.load() |> Inventory.bank_count(item_id)
  defp bag_count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp satchel_count(cid, item_id),
    do: cid |> SupplySatchel.load() |> SupplySatchel.count(item_id)

  defp ctx(c, extra \\ %{}) do
    base = %{
      character: c,
      session: %{},
      station_check: fn _, _, _ -> true end,
      rand01: fn -> 0.6 end,
      rand: fn -> 0.999 end
    }

    Map.merge(base, extra)
  end

  defp start(c, attrs \\ %{}) do
    req = Map.merge(%{spellcast_id: 0, schematic_id: 5599, station_unit_id: 1, count: 1}, attrs)
    Crafting.auto_craft(ctx(c), req)
  end

  defp complete(c, attrs \\ %{}) do
    req =
      Map.merge(
        %{
          schematic_id: 5599,
          station_unit_id: 1,
          power_core_item_id: @core,
          temp: 35,
          ap_sp_split_delta: 0,
          charge_counts: [0]
        },
        attrs
      )

    ctx = if Map.has_key?(c, :character), do: c, else: ctx(c)
    Crafting.complete(ctx, :circuit, req)
  end

  defp grid_start(c, attrs \\ %{}) do
    req = Map.merge(%{schematic_id: 1098, station_unit_id: 1, catalyst_item_id: 0}, attrs)
    Crafting.start(ctx(c), req)
  end

  test "materials split over satchel, bags and bank start and complete, all three empty", %{
    character: c,
    cid: cid
  } do
    satchel!(cid, @iron, 1)
    give(cid, @iron, 1, 1)
    give(cid, @iron, 2, 2)
    give(cid, @wiring, 2, 1)
    give(cid, @core, 1, 2)

    assert {:ok, _} = start(c)
    assert {:ok, _} = complete(c)
    assert {satchel_count(cid, @iron), bag_count(cid, @iron), bank_count(cid, @iron)} == {0, 0, 0}
    assert {bag_count(cid, @wiring), bank_count(cid, @wiring)} == {0, 0}
    assert bank_count(cid, @core) == 0
    assert count(cid, 81_281) == 1
  end

  test "the bank keeps what the recipe does not need", %{character: c, cid: cid} do
    satchel!(cid, @iron, 4)
    satchel!(cid, @wiring, 2)
    give(cid, @iron, 4, 2)
    give(cid, @core, 1)

    assert {:ok, _} = start(c)
    assert {:ok, _} = complete(c)
    assert bank_count(cid, @iron) == 4
    assert satchel_count(cid, @iron) == 0
    assert count(cid, 81_281) == 1
  end

  test "a power core only in the bank completes and is taken, exactly one", %{
    character: c,
    cid: cid
  } do
    give(cid, @iron, 4)
    give(cid, @wiring, 2)
    give(cid, @core, 2, 2)

    assert {:ok, _} = start(c)
    assert {:ok, _} = complete(c)
    assert bank_count(cid, @core) == 1
    assert count(cid, 81_281) == 1
  end

  test "one ore short: the start is refused, nothing changes", %{
    character: c,
    cid: cid
  } do
    give(cid, @iron, 2, 1)
    give(cid, @iron, 1, 2)
    give(cid, @wiring, 2, 1)

    assert {:error, :missing_materials} = start(c)

    assert {satchel_count(cid, @iron), bag_count(cid, @iron), bank_count(cid, @iron)} == {0, 2, 1}
    assert {bag_count(cid, @wiring), bank_count(cid, @wiring)} == {2, 0}
    assert Db.crafting_state(cid).current_craft == nil
  end

  test "materials or the core gone from the bank before a circuit craft completes: nothing is taken, and the chat says why",
       %{character: c, cid: cid} do
    request = %{schematic_id: 5599, station_unit_id: 1}
    give(cid, @iron, 4, 2)
    give(cid, @wiring, 2, 2)
    give(cid, @core, 1, 2)

    for {item, n, reason, text} <- [
          {@iron, 1, :missing_materials,
           "You don't have all the materials for this. Nothing was taken."},
          {@core, 1, :missing_power_core,
           "You don't have the power core for this. Nothing was taken."}
        ] do
      assert {:ok, _} = Crafting.start(ctx(c), request)

      {:ok, _} =
        cid |> Inventory.load() |> Inventory.remove_from_bank(item, n) |> Inventory.commit()

      assert {:error, ^reason} = complete(c)

      assert [%ServerChat{text: ^text}, %P.ServerCraftingFinish{pass: false, schematic_id: 5599}] =
               Crafting.refused_completion(cid, 5599, reason)

      assert Db.crafting_state(cid).current_craft == nil
      give(cid, item, n, 2)
    end

    assert {bank_count(cid, @iron), bank_count(cid, @wiring), bank_count(cid, @core)} == {4, 2, 1}
  end

  test "full bags at completion: nothing is taken", %{
    character: c,
    cid: cid
  } do
    give(cid, @iron, 4, 2)
    give(cid, @wiring, 2, 2)
    give(cid, @core, 1, 2)
    assert {:ok, _} = start(c)
    for _ <- 1..16, do: give(cid, 1, 1)
    assert {:error, :item_inventory_full} = complete(c)
    assert {bank_count(cid, @iron), bank_count(cid, @wiring), bank_count(cid, @core)} == {4, 2, 1}
  end

  test "a grid recipe pays from the bank", %{character: c, cid: cid} do
    give(cid, 14_266, 2, 2)
    give(cid, 15_482, 2, 2)

    assert {:ok, pads} = grid_start(c)
    assert Enum.any?(pads, &match?(%P.ServerCraftingCurrentCraft{schematic_id: 1098}, &1))
    assert bank_count(cid, 14_266) == 0
    assert bank_count(cid, 15_482) == 0

    assert {:ok, _} = Crafting.complete(ctx(c), :grid, %{schematic_id: 1098, station_unit_id: 1})
    assert count(cid, 18_520) == 3
  end

  test "a catalyst in the bank is refused", %{character: c, cid: cid} do
    give(cid, 14_266, 2)
    give(cid, 15_482, 2)
    catalyst = 24_441
    give(cid, catalyst, 1, 2)

    assert {:error, :missing_catalyst} =
             grid_start(c, %{catalyst_item_id: catalyst})

    assert bank_count(cid, catalyst) == 1
    assert Db.crafting_state(cid).current_craft == nil
  end

  describe "a craft stored before crafts were paid for at their start" do
    setup %{cid: cid} do
      craft = %{
        "schematic_id" => 1098,
        "station_unit_id" => 1,
        "kind" => "grid",
        "x" => 0.0,
        "y" => 0.0,
        "additives" => [],
        "catalyst_item_id" => 24_441
      }

      :ok = Db.put_current_craft(cid, craft)
      give(cid, 14_266, 2, 2)
      give(cid, 15_482, 2, 2)
      %{complete: %{schematic_id: 1098, station_unit_id: 1}}
    end

    test "pays from the bank when it completes", %{character: c, cid: cid, complete: message} do
      give(cid, 24_441, 1)
      assert {:ok, packets} = TradeskillHandler.run(ctx(c), :client_crafting_simple_craft, message)
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true}, &1))
      assert {count(cid, 14_266), count(cid, 15_482), count(cid, 24_441)} == {0, 0, 0}
    end

    test "does not take its catalyst from the bank", %{character: c, cid: cid, complete: message} do
      give(cid, 24_441, 1, 2)

      assert {:ok, packets} = TradeskillHandler.run(ctx(c), :client_crafting_simple_craft, message)
      assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: false}, &1))
      assert {bank_count(cid, 14_266), bank_count(cid, 15_482), bank_count(cid, 24_441)} == {2, 2, 1}
    end
  end

  # Lesser Life Rune: Health (3526): 2 x 78093 and 1 x 78096 each.
  test "a work order of two pays from the bank, all or nothing", %{character: c, cid: cid} do
    give(cid, 78_093, 3, 2)
    message = %{spellcast_id: 1, station_unit_id: 1, schematic_id: 3526, count: 2}
    ctx = ctx(%{c | level: 50})

    assert {:ok, packets} = TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, message)
    assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: false}, &1))
    assert bank_count(cid, 78_093) == 3

    give(cid, 78_093, 1)
    give(cid, 78_096, 3, 2)
    assert {:ok, packets} = TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, message)
    assert Enum.any?(packets, &match?(%P.ServerCraftingFinish{pass: true}, &1))
    assert {count(cid, 78_093), count(cid, 78_096), count(cid, 78_250)} == {0, 1, 2}
  end

  test "the client is told what is left of a stack in the bank, and which stack is gone", %{character: c, cid: cid} do
    give(cid, @iron, 6, 2)
    give(cid, @wiring, 2, 2)
    give(cid, @core, 1)
    [iron] = in_bank(cid, @iron)
    [wiring] = in_bank(cid, @wiring)

    assert {:ok, _} = start(c)
    assert {:ok, packets} = complete(c)
    assert Enum.any?(packets, &match?(%ServerItemStackCountUpdate{guid: ^iron, stack_count: 2}, &1))
    assert Enum.any?(packets, &match?(%ServerItemDelete{guid: ^wiring}, &1))
    assert {in_bank(cid, @iron), in_bank(cid, @wiring)} == {[iron], []}
  end

  test "housing and Settler payments leave the bank alone", %{cid: cid} do
    give(cid, @iron, 5, 2)
    give(cid, @iron, 1)

    assert {:error, {:missing, @iron, 1}} =
             BezgelorDb.Repo.transaction(fn ->
               with {:error, reason} <- Crafting.Payment.take(cid, [{@iron, 2}], :housing),
                    do: BezgelorDb.Repo.rollback(reason)
             end)

    assert {bag_count(cid, @iron), bank_count(cid, @iron)} == {1, 5}
  end

  # Weaponsmith talent 305: one basic material less. The client counts the lower need and offers the craft.
  test "a talent's saving counts when the craft starts", %{character: c, cid: cid} do
    iron_type = BezgelorData.Tradeskills.item_type(@iron)

    mods = [
      %{
        bonus_id: 305,
        type: 6,
        tradeskill_id: @weaponsmith,
        item_type_id: 0,
        material_type_id: iron_type,
        value: 1.0,
        int: 0
      }
    ]

    ctx = ctx(c, %{modifiers: mods})
    request = %{schematic_id: 5599, station_unit_id: 1}
    give(cid, @wiring, 2)
    give(cid, @iron, 2)

    assert {:error, :missing_materials} = Crafting.start(ctx, request)

    give(cid, @iron, 1, 2)
    assert {:ok, _} = Crafting.start(ctx, request)
  end

  # A talent that saves the whole cost (111 for recipe 404): the client offers the craft without the material.
  test "a material a talent saves whole is not asked for", %{character: c, cid: cid} do
    wiring_type = BezgelorData.Tradeskills.item_type(@wiring)
    ctx = ctx(c, %{modifiers: [modifier(6, wiring_type, 2.0)]})
    give(cid, @iron, 4)
    give(cid, @core, 1)

    assert {:ok, _} = Crafting.start(ctx, %{schematic_id: 5599, station_unit_id: 1})
    assert {:ok, _} = complete(ctx)
    assert {count(cid, @iron), count(cid, 81_281)} == {0, 1}
  end

  defp modifier(type, material_type, value),
    do: %{
      bonus_id: 1,
      type: type,
      tradeskill_id: @weaponsmith,
      item_type_id: 0,
      material_type_id: material_type,
      value: value,
      int: 0
    }

  defp in_bank(cid, item_id) do
    for item <- cid |> Inventory.load() |> Inventory.items(),
        item.item_id == item_id and item.location == 2,
        do: item.id
  end
end
