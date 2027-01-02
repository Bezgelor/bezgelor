defmodule BezgelorWorld.Crafting.CircuitFlowTest do
  @moduledoc """
  Circuit crafts through the database (Weaponsmith): the sockets' groups at
  the start, a chosen property and charge, the power core, refusals that
  change nothing, a failed craft, a universal schematic, and the stats the
  crafted item gives.

  5599: 4 Iron Chunk (81821) + 2 Iron Wiring (81866) -> Novice's Training
  Brand (81281, one socket), fail output 81889. Power cores: 13940 Quartz
  (quality 3, level 12), 13943 Zephyrite-Sapphire (quality 4, level 22).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.Crafting.Circuit
  alias BezgelorWorld.Handler.TradeskillHandler
  alias BezgelorWorld.{Crafting, Inventory, ItemProperties, MetLocks, Tradeskills}

  @weaponsmith 1
  @fire 4
  @air 1
  @crit 34

  setup do
    {_account, character} = account_with_character()
    c = %{id: character.id, name: character.name, level: 10}
    cid = character.id
    {:ok, _} = Tradeskills.learn(c, @weaponsmith, 0)
    give(cid, 81_821, 4)
    give(cid, 81_866, 2)
    give(cid, 13_940, 2)
    %{character: c, cid: cid}
  end

  defp give(cid, item_id, count) do
    {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, count, :admin)
    {:ok, _} = Inventory.commit(model)
  end

  defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)

  defp ctx(c, extra \\ %{}) do
    base = %{character: c, session: %{}, station_check: fn _, _, _ -> true end, rand01: fn -> 0.6 end, rand: fn -> 0.999 end}
    Map.merge(base, extra)
  end

  defp start(ctx), do: Crafting.auto_craft(ctx, %{spellcast_id: 0, schematic_id: 5599, station_unit_id: 1, count: 1})

  defp request(attrs \\ %{}) do
    Map.merge(
      %{schematic_id: 5599, station_unit_id: 1, power_core_item_id: 13_940, temp: stats([@crit]), ap_sp_split_delta: 0, charge_counts: [0]},
      attrs
    )
  end

  # CraftStats as the client packs it (WildStar64 0x14059d660): one byte per socket, the property id plus one
  defp stats(props), do: props |> Enum.with_index() |> Enum.reduce(0, fn {p, i}, acc -> Bitwise.bor(acc, Bitwise.bsl(p + 1, 8 * i)) end)

  defp encodes!(packets) do
    for p <- packets do
      {op, bin} = BezgelorWorld.Housing.encode(p)
      assert is_atom(op) and is_binary(bin)
    end

    packets
  end

  test "starting picks the sockets' groups and sends them in GlyphData", %{character: c, cid: cid} do
    assert {:ok, [%P.ServerCraftingCurrentCraft{schematic_id: 5599, glyph_data: glyph} = p]} = start(ctx(c))
    encodes!([p])
    # rand01 0.6 picks the fourth of the six allowed groups: Fire
    assert Circuit.groups_from_glyph_data(glyph) == [@fire, 0, 0, 0, 0]
    assert %{"groups" => [@fire, 0, 0, 0, 0]} = Db.crafting_state(cid).current_craft
    # a relog resumes the same craft with the same groups
    assert [%P.ServerCraftingCurrentCraft{glyph_data: ^glyph}] = Crafting.resume(cid)
  end

  test "a chosen property and charge make the item, consuming materials and one core", %{character: c, cid: cid} do
    {:ok, _} = start(ctx(c))

    assert {:ok, packets} = Crafting.complete(ctx(c), :circuit, request(%{charge_counts: [1]}))
    encodes!(packets)
    assert %P.ServerCraftingFinish{pass: true, item_id: 81_281, earned_xp: 10} = List.last(packets)

    add = Enum.find(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{item_id: 81_281}, &1))
    # the item carries the choice as the client's craft request did: the property id plus one (#2158)
    assert Bitwise.band(add.random_circuit_data, 0xFF) == @crit + 1
    assert Bitwise.band(add.random_circuit_data, 0xFF_FFFF_FFFF) == stats([@crit])
    # five float multipliers: 1.0625 for the charged socket, 1.0 for the rest
    <<one::little-32>> = <<1.0::float-little-32>>
    <<charged::little-32>> = <<1.0625::float-little-32>>
    assert add.microchips == [charged, one, one, one, one]
    assert add.core_item_id == 13_940
    # the level its stats go by is the core's, a Quartz Power Core's
    assert {:ok, %{power_level: 12}} = BezgelorData.Store.get(:items, 13_940)
    assert add.effective_item_level == 12

    assert count(cid, 81_281) == 1
    assert count(cid, 81_821) == 0
    assert count(cid, 81_866) == 0
    assert count(cid, 13_940) == 1

    stored = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == 81_281))
    assert %{"props" => [@crit, 0, 0, 0, 0], "groups" => [@fire | _], "core" => 13_940, "level" => 12, "mults" => [m | _]} = stored.circuit
    assert_in_delta m, 1.0625, 1.0e-9

    # The item's stats follow from the choice (and the core's power level)
    plain = ItemProperties.properties(81_281)
    crafted = ItemProperties.properties(81_281, stored.circuit)
    assert crafted[@crit] > 0
    refute Map.has_key?(plain, @crit)
    assert Crafting.resume(cid) == []

    # The stored item reaches the client again with its circuit (a later ServerItemAdd)
    again = BezgelorProtocol.Packets.World.ServerItemAdd.from_db(stored)
    assert again.random_circuit_data == add.random_circuit_data
  end

  test "a stronger core makes a stronger item", %{character: c, cid: cid} do
    give(cid, 13_943, 1)
    {:ok, _} = start(ctx(c))
    assert {:ok, _} = Crafting.complete(ctx(c), :circuit, request(%{power_core_item_id: 13_943}))
    stored = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == 81_281))
    assert stored.circuit["level"] == 22
    weak = %{stored.circuit | "level" => 12}
    assert ItemProperties.properties(81_281, stored.circuit)[@crit] > ItemProperties.properties(81_281, weak)[@crit]
  end

  test "equipped crafted gear counts in the character's properties", %{character: c, cid: cid} do
    {:ok, _} = start(ctx(c))
    assert {:ok, _} = Crafting.complete(ctx(c), :circuit, request())
    stored = cid |> BezgelorDb.Inventory.get_items() |> Enum.find(&(&1.item_id == 81_281))

    with_gear = BezgelorWorld.Spell.PlayerProperties.for_character(%{id: cid, class: 1, level: 10}, [stored])
    without = BezgelorWorld.Spell.PlayerProperties.for_character(%{id: cid, class: 1, level: 10}, [])
    assert with_gear[@crit] > Map.get(without, @crit, 0.0)
  end

  # Reports #529, #911, #929, #1213 (the bar reached 100 % and nothing was made): the server read the
  # byte as the property itself, so the client's choice became the next property (uncraftable:
  # bad_property; craftable but of another group: a mismatch, over_cap).
  test "CraftStats carries each socket's property plus one; 0 is no property" do
    assert Crafting.props_from_stats(stats([@crit])) == [@crit, 0, 0, 0, 0]
    assert Crafting.props_from_stats(stats([@crit, 32, 5])) == [@crit, 32, 5, 0, 0]
    assert Crafting.props_from_stats(0) == [0, 0, 0, 0, 0]
    # the byte the client sends for Rating_CritChanceIncrease (34)
    assert Crafting.props_from_stats(35) == [@crit, 0, 0, 0, 0]
  end

  test "refusals change nothing: no core, not a core, missing core, too much charge, bad choices", %{character: c, cid: cid} do
    {:ok, _} = start(ctx(c))

    assert {:error, :no_power_core} = Crafting.complete(ctx(c), :circuit, request(%{power_core_item_id: 0}))
    assert {:error, :not_a_power_core} = Crafting.complete(ctx(c), :circuit, request(%{power_core_item_id: 81_821}))
    assert {:error, :missing_power_core} = Crafting.complete(ctx(c), :circuit, request(%{power_core_item_id: 13_943}))
    assert {:error, :over_cap} = Crafting.complete(ctx(c), :circuit, request(%{charge_counts: [4], temp: stats([32])}))
    assert {:error, :bad_property} = Crafting.complete(ctx(c), :circuit, request(%{temp: 0}))
    assert {:error, :charge_range} = Crafting.complete(ctx(c), :circuit, request(%{charge_counts: [0xFFFFFFFB]}))

    assert count(cid, 81_821) == 4
    assert count(cid, 81_866) == 2
    assert count(cid, 13_940) == 2
    assert count(cid, 81_281) == 0
    # the craft is still there to try again
    assert Db.crafting_state(cid).current_craft["schematic_id"] == 5599
    assert {:ok, _} = Crafting.complete(ctx(c), :circuit, request(%{charge_counts: [0xFFFFFFFE]}))
    assert count(cid, 81_281) == 1
  end

  test "a completion refused while earlier changes are saved keeps the craft, its groups and the materials", %{character: c, cid: cid} do
    {:ok, _} = start(ctx(c))
    kept = Crafting.resume(cid)
    MetLocks.next("inventory_items")

    assert {:ok, [%ServerChat{}, %P.ServerCraftingFinish{pass: false, schematic_id: 5599} | again]} =
             TradeskillHandler.run(ctx(c), :client_crafting_complex_craft, request())

    assert again == kept
    assert Crafting.resume(cid) == kept
    assert Enum.map([81_821, 81_866, 13_940, 81_281], &count(cid, &1)) == [4, 2, 2, 0]

    assert {:ok, packets} = TradeskillHandler.run(ctx(c), :client_crafting_complex_craft, request())
    assert %P.ServerCraftingFinish{pass: true, item_id: 81_281} = List.last(packets)
    assert Enum.map([81_821, 81_866, 13_940, 81_281], &count(cid, &1)) == [0, 0, 1, 1]
  end

  test "a failed craft costs the materials and the core and yields the fail item and fail XP", %{character: c, cid: cid} do
    # Talents allow a high failure cap (type 2); an Air socket with a Fire property at -1 step: 0.9375 x 1.25 = 1.17 of the budget
    mods = [%{bonus_id: 0, type: 2, tradeskill_id: @weaponsmith, item_type_id: 0, material_type_id: 0, value: 50.0, int: 0}]
    give(cid, 13_943, 2)
    unlucky = ctx(c, %{modifiers: mods, rand01: fn -> 0.0 end, rand: fn -> 0.0 end})
    {:ok, [%P.ServerCraftingCurrentCraft{glyph_data: glyph}]} = start(unlucky)
    assert Circuit.groups_from_glyph_data(glyph) == [@air, 0, 0, 0, 0]

    # chance 0.17 x 5 x 0.9 (a quality 4 core) = 0.77, under the 0.8 cap
    assert {:ok, packets} = Crafting.complete(unlucky, :circuit, request(%{charge_counts: [0xFFFFFFFF], power_core_item_id: 13_943}))
    encodes!(packets)
    assert %P.ServerCraftingFinish{pass: false, item_id: 81_889} = List.last(packets)
    assert count(cid, 81_889) == 1
    assert count(cid, 81_281) == 0
    assert count(cid, 81_821) == 0
    assert count(cid, 13_943) == 1
    fail_xp = BezgelorData.Tradeskills.tier(@weaponsmith, 1).failXp
    assert %{xp: ^fail_xp} = Enum.find(Tradeskills.list(cid), &(&1.tradeskill_id == @weaponsmith))

    # the same craft with a lucky roll succeeds
    give(cid, 81_821, 4)
    give(cid, 81_866, 2)
    lucky = Map.put(unlucky, :rand, fn -> 0.999 end)
    {:ok, _} = start(lucky)
    assert {:ok, packets} = Crafting.complete(lucky, :circuit, request(%{charge_counts: [0xFFFFFFFF], power_core_item_id: 13_943}))
    assert %P.ServerCraftingFinish{pass: true, item_id: 81_281} = List.last(packets)
  end

  test "a universal schematic needs no core but accepts no risk", %{character: c, cid: cid} do
    # 6391: Novice's Prototype Brand (universal, tier 0): 1 x 84111
    {:ok, _} = Tradeskills.teach_schematic(cid, 6391, :admin)
    give(cid, 84_111, 1)
    ctx = ctx(c, %{rand01: fn -> 0.0 end})
    assert {:ok, [%P.ServerCraftingCurrentCraft{}]} = Crafting.auto_craft(ctx, %{spellcast_id: 0, schematic_id: 6391, station_unit_id: 1, count: 1})

    request = %{schematic_id: 6391, station_unit_id: 1, power_core_item_id: 0, temp: stats([@crit]), ap_sp_split_delta: 1, charge_counts: [0xFFFFFFFC]}
    assert {:ok, packets} = Crafting.complete(ctx, :circuit, request)
    assert %P.ServerCraftingFinish{pass: true, item_id: 81_392} = List.last(packets)
    assert count(cid, 81_392) == 1
  end

  test "talents that reduce materials apply to circuit crafts (Weaponsmith 305: basic materials cost 1 less)", %{character: c, cid: cid} do
    iron_type = BezgelorData.Tradeskills.item_type(81_821)
    mods = [%{bonus_id: 305, type: 6, tradeskill_id: @weaponsmith, item_type_id: 0, material_type_id: iron_type, value: 1.0, int: 0}]
    ctx = ctx(c, %{modifiers: mods})
    {:ok, _} = start(ctx)
    assert {:ok, _} = Crafting.complete(ctx, :circuit, request())
    assert count(cid, 81_821) == 1
    assert count(cid, 81_866) == 0
  end

  describe "a start with materials the talents save" do
    # Weaponsmith 305, Material Efficiency (type 6): one basic material less of the types 521 (wiring) and 540
    @efficiency 305

    setup %{cid: cid} do
      assert [521, 540] ==
               for(%{bonus_id: @efficiency, type: 6} = m <- efficiency(), do: m.material_type_id)
               |> Enum.sort()

      Inventory.load(cid) |> Inventory.remove_count(81_866, 1, :admin) |> Inventory.commit()
      assert count(cid, 81_866) == 1
      :ok
    end

    defp efficiency, do: BezgelorWorld.Tradeskills.Modifiers.entries([@efficiency])

    test "one wiring is enough with the talent, for the start and the whole craft", %{
      character: c,
      cid: cid
    } do
      ctx = ctx(c, %{modifiers: efficiency()})

      assert {:ok, [%P.ServerCraftingCurrentCraft{schematic_id: 5599, glyph_data: glyph}]} =
               TradeskillHandler.run(ctx, :client_crafting_craft_item_auto_craft, start_request())

      assert [@fire | _] = Circuit.groups_from_glyph_data(glyph)

      assert {:ok, packets} =
               TradeskillHandler.run(ctx, :client_crafting_complex_craft, request())

      assert %P.ServerCraftingFinish{pass: true, item_id: 81_281} = List.last(packets)
      assert Enum.map([81_821, 81_866, 81_281], &count(cid, &1)) == [0, 0, 1]
    end

    test "without the talent it is not", %{character: c, cid: cid} do
      assert refused_start(ctx(c, %{modifiers: []})) ==
               {0, "You don't have all the materials for this."}

      assert Enum.map([81_821, 81_866, 81_281], &count(cid, &1)) == [4, 1, 0]
    end
  end

  describe "a refused start of a circuit craft clears the client's craft and says why" do
    test "materials", %{character: c, cid: cid} do
      Inventory.load(cid) |> Inventory.remove_count(81_821, 1, :admin) |> Inventory.commit()
      assert refused_start(ctx(c)) == {0, "You don't have all the materials for this."}
      assert Db.crafting_state(cid).current_craft == nil
    end

    test "the station", %{character: c} do
      far = ctx(c, %{station_check: fn _, _, _ -> false end})
      assert refused_start(far) == {0, "You need to be at a crafting station to make this."}
    end

    test "a schematic the character does not know", %{character: c} do
      # 5623: an Apprentice schematic, a tier above
      assert refused_start(ctx(c), 5623) == {0, "You don't know this schematic."}
    end

    test "with a craft in progress the client gets that one back, with its groups", %{
      character: c,
      cid: cid
    } do
      {:ok, [%P.ServerCraftingCurrentCraft{glyph_data: glyph}]} = start(ctx(c))

      assert {:ok,
              [
                %P.ServerCraftingCurrentCraft{schematic_id: 5599, glyph_data: ^glyph},
                %ServerChat{}
              ]} =
               TradeskillHandler.run(
                 ctx(c),
                 :client_crafting_craft_item_auto_craft,
                 start_request(5623)
               )

      assert Db.crafting_state(cid).current_craft["schematic_id"] == 5599
    end
  end

  defp start_request(schematic_id \\ 5599),
    do: %{spellcast_id: 0, schematic_id: schematic_id, station_unit_id: 1, count: 1}

  # {the schematic of the craft the client is left with, the chat line}
  defp refused_start(ctx, schematic_id \\ 5599) do
    assert {:ok, [%P.ServerCraftingCurrentCraft{} = craft, %ServerChat{text: text}] = packets} =
             TradeskillHandler.run(
               ctx,
               :client_crafting_craft_item_auto_craft,
               start_request(schematic_id)
             )

    encodes!(packets)
    {craft.schematic_id, text}
  end
end
