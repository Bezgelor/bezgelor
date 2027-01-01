defmodule BezgelorWorld.Crafting.SalvageTest do
  @moduledoc """
  Salvage: what the client's tables allow (pure), the yield rules and their
  properties, and the order through the database, with a conservation check:
  what leaves the bags and what arrives in the satchel and bags is exactly the
  item and the rolled yield.
  """
  use BezgelorDb.DataCase
  use ExUnitProperties

  alias BezgelorData.Loot
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorProtocol.Packets.World.ServerAccountCurrencyGrant
  alias BezgelorWorld.Account.{Currencies, Unlocks}
  alias BezgelorWorld.Crafting.{Circuit, LootBags, Salvage}
  alias BezgelorWorld.{Inventory, SupplySatchel}

  # Items: light armour 1463 (type 1, level 12), medium 8896 (8, 22, excellent), heavy 14111 (15, 32),
  # greatsword 5465 (51, 10), support system 13498 (299, 42), decor 15354 (155, 12, stacks of 99)
  @light 1463
  @medium 8896
  @heavy 14_111
  @sword 5465
  @support 13_498
  @decor 15_354
  @junk 14_426
  # Exceptional Technomancer's Polished Autocannon, excellent, power level 58: the heavy gun rows have 56 and 60
  @between 52_484

  defp row(item_id), do: BezgelorData.Store.get(:items, item_id) |> elem(1)

  defp info(item_id) do
    r = row(item_id)
    %{type_id: r.type_id, power_level: r.power_level, quality_id: r.quality_id}
  end

  # A random source that replays a list (repeating)
  defp seq(values) do
    {:ok, pid} = Agent.start_link(fn -> values end)
    fn -> Agent.get_and_update(pid, fn [h | t] -> {h, t ++ [h]} end) end
  end

  describe "pure rules" do
    test "what can be salvaged: a type at a level, or a named exception" do
      for id <- [@light, @medium, @heavy, @sword, @support, @decor], do: assert(Salvage.salvageable?(row(id)), "item #{id}")
      refute Salvage.salvageable?(row(@junk))
      refute Salvage.salvageable?(nil)
      # exceptions: Broken Standard-Issue Greatsword (a junk type), by id
      assert Data.salvage_exception(12_843)
      assert Salvage.salvageable?(%{id: 12_843, type_id: 199, power_level: 10})
      # the right type at an uncovered level
      refute Data.salvageable?(@sword, 51, 4)
      assert Data.salvageable?(@sword, 51, 120)
    end

    # Every item of a salvage type whose power level has no row of its own. The Salvage table holds a type and a
    # level and no materials, so what the row gives is our roll at the row's level. Item2 flag 0x100: the client
    # refuses the item whatever its level.
    test "every item between two rows is salvaged and gives what the row below it gives" do
      levels = Enum.group_by(BezgelorData.Store.list(:salvage), & &1.item2TypeId, & &1.level)

      {between, below} =
        for item <- BezgelorData.Store.list(:items),
            rows = levels[item.type_id],
            item.type_id != 0 and item.power_level not in rows and
              Bitwise.band(item.flags, 0x100) == 0,
            lower = Enum.filter(rows, &(&1 < item.power_level)) do
          {item, Enum.max(lower, fn -> nil end)}
        end
        |> Enum.split_with(fn {_, level} -> level != nil end)

      assert {length(between), length(below)} == {2168, 648}
      assert {@between, 56} in Enum.map(between, fn {item, level} -> {item.id, level} end)
      assert for({item, _} <- below, Salvage.salvageable?(item), do: item.id) == []
      assert for({item, _} <- between, not Salvage.salvageable?(item), do: item.id) == []

      assert for(
               {item, level} <- between,
               Data.salvage_level(item.type_id, item.power_level) != level,
               do: item.id
             ) == []

      # Each of the six chances at its least and its most, and a hundred rolls at random
      :rand.seed(:exsss, {4250, 1, 2})

      edges =
        for a <- [0.0, 0.999],
            b <- [0.0, 0.999],
            c <- [0.0, 0.999],
            d <- [0.0, 0.999],
            e <- [0.0, 0.999],
            f <- [0.0, 0.999],
            do: [a, b, c, d, e, f]

      rolls = edges ++ for _ <- 1..100, do: for(_ <- 1..6, do: :rand.uniform())

      gives = fn kind ->
        for roll <- rolls do
          at = :counters.new(1, [])

          Salvage.roll(kind, fn ->
            :counters.add(at, 1, 1)
            Enum.at(roll, :counters.get(at, 1) - 1)
          end)
        end
      end

      differ =
        for {{type, power, quality, level}, items} <-
              Enum.group_by(between, fn {i, level} ->
                {i.type_id, i.power_level, i.quality_id, level}
              end),
            kind = %{type_id: type, power_level: power, quality_id: quality},
            gives.(kind) != gives.(%{kind | power_level: level}),
            {item, _} <- items,
            do: item.id

      assert differ == []
    end

    test "an item the client marks as never salvaged is refused, with a row of its own or named by an exception" do
      marked =
        for item <- BezgelorData.Store.list(:items),
            Bitwise.band(item.flags, 0x100) != 0,
            Data.salvageable?(item.id, item.type_id, item.power_level || 0),
            do: item

      assert length(marked) == 1525
      # Aura Cloud (Green), a decoration, and one that SalvageException names
      assert [81_050, 92_539] -- Enum.map(marked, & &1.id) == []
      assert for(item <- marked, Salvage.salvageable?(item), do: item.id) == []
    end

    # A crafted item must not give back what it was made of
    test "no recipe for an item between two rows gives a salvage of more than it takes" do
      most = fn item ->
        item
        |> Map.take([:type_id, :power_level, :quality_id])
        |> Salvage.roll(seq([0.0, 0.999, 0.0, 0.0, 0.0, 0.0]))
        |> Map.new()
      end

      recipes =
        for recipe <- BezgelorData.Store.list(:tradeskill_schematics),
            {:ok, item} <- [BezgelorData.Store.get(:items, recipe.item2IdOutput)],
            level = Data.salvage_level(item.type_id, item.power_level || 0),
            level != item.power_level,
            do: {recipe, item, Map.new(Data.materials(recipe))}

      assert length(recipes) == 72

      for {recipe, item, takes} <- recipes, {material, count} <- takes do
        assert Map.get(most.(item), material, 0) < count,
               "recipe #{recipe.id}: #{count} of item #{material}"
      end
    end

    test "families by item type" do
      assert Salvage.family(3) == :cloth
      assert Salvage.family(10) == :leather
      assert Salvage.family(17) == :ore
      assert Salvage.family(51) == :ore
      assert Salvage.family(299) == :omni
      assert Salvage.family(301) == :omni
      assert Salvage.family(155) == :wood
      assert Salvage.family(199) == :ore
    end

    test "the material tier follows the Weaponsmith's item level minimums" do
      assert Enum.map([5, 19, 20, 29, 30, 39, 40, 49, 50, 120], &Salvage.tier_for_level/1) == [1, 1, 2, 2, 3, 3, 4, 4, 5, 5]
    end

    test "materials of each family are satchel materials of the right tier" do
      assert {81_821, 81_822, 81_823} = Salvage.materials(:ore, 1)
      assert {81_824, 81_825, 81_826} = Salvage.materials(:leather, 1)
      assert {81_863, 81_864, 81_865} = Salvage.materials(:cloth, 5)
      assert {14_781, 14_774, nil} = Salvage.materials(:omni, 1)
      assert {14_700, nil, nil} = Salvage.materials(:wood, 1)

      for family <- [:ore, :leather, :cloth, :omni, :wood], tier <- 1..5, item <- Tuple.to_list(Salvage.materials(family, tier)), item != nil do
        assert SupplySatchel.material_id(item), "#{family} #{tier}: item #{item} is not a satchel material"
      end
    end

    test "a roll: primary 1-2 (+1 for excellent), secondary 30%, rare 5%, a crit doubles" do
      # no crit (0.9 >= 0.05), count 1 + trunc(0.0 x 2) = 1, no secondary, no rare
      assert [{81_821, 1}] = Salvage.roll(info(@sword), seq([0.9, 0.0, 0.9, 0.9, 0.9, 0.99]))
      # an excellent item adds 1
      assert [{81_833, 3}] = Salvage.roll(info(@medium), seq([0.9, 0.99, 0.9, 0.9, 0.9, 0.99]))
      # everything: crit (0.01), count 2, secondary (0.1 < 0.3), rare (0.01 < 0.05): all doubled
      rolls = seq([0.01, 0.99, 0.1, 0.01, 0.99, 0.99])
      assert [{81_821, 4}, {81_822, 2}, {81_823, 2}] = Salvage.roll(info(@sword), rolls)
    end

    # The client says it twice: "Armor and weapons can be salvaged to produce crafting materials, including
    # Power Cores" (text 521656) and "Power cores are mostly found by salvaging items" (481383, quest 7515).
    # The chances are the archived item pages' (docs/design/designed-values.md, "Salvage").
    test "gear may hold the Basic core of its tier: 11%, 15% for excellent, 18% for superb" do
      # crit, count, secondary, rare, core
      core = fn item, quality, roll ->
        %{info(item) | quality_id: quality}
        |> Salvage.roll(seq([0.99, 0.0, 0.99, 0.99, roll, 0.99]))
        |> Enum.filter(fn {id, _} -> Circuit.power_core?(id) end)
      end

      for item <- [@light, @heavy, @sword, @support], quality <- [1, 2, 3] do
        assert [{_, 1}] = core.(item, quality, 0.109)
        assert [] = core.(item, quality, 0.111)
      end

      # superb and better: the Basic core under 18%, the Advanced one in the next 2%
      for quality <- [5, 6] do
        assert [{82_659, 1}] = core.(@sword, quality, 0.179)
        assert [{82_660, 1}] = core.(@sword, quality, 0.199)
        assert [] = core.(@sword, quality, 0.201)
      end

      # excellent: 15%, then 1%
      assert [{82_661, 1}] = core.(@medium, 4, 0.149)
      assert [{82_662, 1}] = core.(@medium, 4, 0.159)
      assert [] = core.(@medium, 4, 0.161)
    end

    test "the core's tier follows the power level, and the crafting window lists every one" do
      basic = fn level ->
        gear = %{type_id: 51, power_level: level, quality_id: 2}
        yield = Salvage.roll(gear, seq([0.99, 0.0, 0.99, 0.99, 0.0, 0.99]))
        assert [{id, 1}] = Enum.filter(yield, fn {id, _} -> Circuit.power_core?(id) end)
        id
      end

      assert Enum.map([5, 19, 20, 30], basic) == [82_659, 82_659, 82_661, 82_663]
      assert Enum.map([40, 50, 120], basic) == [82_665, 82_667, 82_667]

      # Item2Category 143 is what CraftingLib.GetAvailablePowerCores offers; no retired item (flag 0x4000)
      for id <- 82_659..82_668 do
        assert %{category_id: 143, flags: flags} = row(id)
        assert Bitwise.band(flags, 0x4000) == 0
      end
    end

    test "a crit doubles the core; decor, cloth salvageables and supply bags hold none" do
      assert {82_659, 2} in Salvage.roll(info(@sword), seq([0.01, 0.0, 0.99, 0.99, 0.05, 0.99]))

      for type <- [155, 453, 212, 199, 400] do
        yield = Salvage.roll(%{type_id: type, power_level: 20, quality_id: 5}, fn -> 0.0 end)
        refute Enum.any?(yield, fn {id, _} -> Circuit.power_core?(id) end), "type #{type}"
      end
    end

    # {least power level, fragment, chance}; WildStar: Reloaded, "Runecrafting fragments can now be obtained from
    # salvaging." The chances are an estimate (docs/design/designed-values.md, "Salvage").
    @fragments [
      {10, 78_096, 0.10},
      {20, 78_097, 0.10},
      {30, 78_098, 0.08},
      {40, 78_099, 0.05},
      {50, 78_100, 0.06},
      {80, 78_101, 0.06},
      {100, 78_102, 0.06},
      {120, 78_103, 0.06}
    ]

    test "gear gives the Rune Fragment of the highest level it reaches" do
      held = fn level, roll ->
        %{type_id: 51, power_level: level, quality_id: 2}
        |> Salvage.roll(seq([0.99, 0.0, 0.99, 0.99, 0.99, roll]))
        |> Enum.filter(fn {id, _} -> id in 78_096..78_103 end)
      end

      for {level, id, chance} <- @fragments do
        assert row(id).power_level == level
        assert held.(level, chance - 0.001) == [{id, 1}], "level #{level}"
        assert held.(level, chance + 0.001) == [], "level #{level}"
      end

      for {{_, lower, _}, {level, _, _}} <- Enum.zip(@fragments, tl(@fragments)),
          do: assert(held.(level - 1, 0.0) == [{lower, 1}], "level #{level - 1}")

      assert held.(9, 0.0) == []
      assert Salvage.fragment(nil, 0.0) == nil
    end

    test "a crit doubles the fragment, and the other results of the same rolls stay" do
      first = [0.01, 0.99, 0.1, 0.01, 0.05]
      with_fragment = Salvage.roll(info(@sword), seq(first ++ [0.0]))
      without = Salvage.roll(info(@sword), seq(first ++ [0.99]))
      assert with_fragment -- without == [{78_096, 2}]
      assert without -- with_fragment == []
    end

    test "decor, cloth salvageables, supply bags, scrap boxes and carcasses give no fragment and no extra roll" do
      for {type, rolls} <- [{155, 2}, {453, 4}, {212, 4}, {199, 4}, {400, 4}] do
        counter = :counters.new(1, [])

        next = fn ->
          :counters.add(counter, 1, 1)
          0.0
        end

        yield = Salvage.roll(%{type_id: type, power_level: 50, quality_id: 5}, next)
        refute Enum.any?(yield, fn {id, _} -> id in 78_096..78_103 end), "type #{type}"
        assert :counters.get(counter, 1) == rolls, "type #{type}"
      end
    end

    test "the fragments' share over many rolls" do
      :rand.seed(:exsss, {3467, 1, 2})
      n = 50_000

      for {level, id, chance} <- @fragments do
        gear = %{type_id: 51, power_level: level, quality_id: 2}
        hits = Enum.count(1..n, fn _ -> List.keymember?(Salvage.roll(gear), id, 0) end)

        assert_in_delta hits / n,
                        chance,
                        6 * :math.sqrt(chance * (1 - chance) / n),
                        "level #{level}"
      end
    end

    test "the crit chance is the quality's" do
      assert Salvage.crit_chance(1) == 0.0
      assert Salvage.crit_chance(2) == 0.0
      assert Salvage.crit_chance(3) == 0.05
      assert Salvage.crit_chance(99) == 0.0
    end

    property "every roll gives positive counts of materials of the item's family and tier" do
      check all id <- member_of([@light, @medium, @heavy, @sword, @support, @decor]),
                seed <- list_of(float(min: 0.0, max: 0.999), min_length: 1, max_length: 6) do
        i = info(id)
        yield = Salvage.roll(i, seq(seed))
        {p, s, r} = i.type_id |> Salvage.family() |> Salvage.materials(Salvage.tier_for_level(i.power_level))
        assert [{^p, count} | rest] = yield
        assert count >= 1 and count <= 4 * 2
        {cores, rest} = Enum.split_with(rest, fn {item, _} -> Circuit.power_core?(item) end)
        {fragments, rest} = Enum.split_with(rest, fn {item, _} -> item in 78_096..78_103 end)
        assert Enum.all?(rest, fn {item, n} -> item in [s, r] and n in [1, 2] end)
        assert length(cores) <= 1 and Enum.all?(cores, fn {_, n} -> n in [1, 2] end)
        assert length(fragments) <= 1 and Enum.all?(fragments, fn {_, n} -> n in [1, 2] end)
        assert yield |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() == length(yield)
      end
    end

    # The Nexus Survival Kit (83615, login day 1): a pre-launch PTR report ("Notes from Nexus", 2015-08-19)
    # found 5 Salted Steaks, 5 VendiShot Mk. V and 5 Go Juice in one. The steak (81911) and Mk. V (81921) are
    # the level-20 step of two Item2 ladders, VendiShot 81917-81926 (medishot type 328) and food 81907-81916
    # (type 74); the kit gives the highest step of each the opener can use (Crafting.LootBags, the step by level
    # a designed guess). Checked against the client's required levels at every level.
    test "a Nexus Survival Kit gives the highest VendiShot and food step the opener can use, and Go Juice" do
      highest? = fn id, ladder, level ->
        row(id).required_level <= level and (id == ladder.last or row(id + 1).required_level > level)
      end

      for level <- 1..60 do
        assert {[{shot, 5}, {food, 5}, {14_892, 5}], 0} = LootBags.for_level(:survival_kit, level)
        assert shot in 81_917..81_926 and row(shot).type_id == 328, "level #{level}"
        assert food in 81_907..81_916 and row(food).type_id == 74, "level #{level}"
        assert highest?.(shot, 81_917..81_926, level), "level #{level}: VendiShot #{shot}"
        assert highest?.(food, 81_907..81_916, level), "level #{level}: food #{food}"
      end

      # the report's items, the level-20 step
      assert {[{81_921, 5}, {81_911, 5}, {14_892, 5}], 0} = LootBags.for_level(:survival_kit, 20)
      assert %{type_id: 361, required_level: 5} = row(14_892)
    end

    # The Assorted Runecrafting Bag (83667, login day 14 and every ten days): no client table gives its contents.
    # It rolls as the challenge Runecrafting Bag (83755-83760, Lesser to Superb) of the highest rune tier the
    # opener can use (Crafting.LootBags, a designed guess). The tiers' levels are the client's: the Fire Rune:
    # Critical Hit of each tier (78240, 78256, ..., 78320) requires them. Checked at every level.
    test "an Assorted Runecrafting Bag rolls the Runecrafting Bag of the highest rune tier the opener can use" do
      for level <- 1..60 do
        tier = Enum.count(0..5, &(row(78_240 + 16 * &1).required_level <= level)) - 1
        assert tier >= 0, "level #{level}: no rune tier"
        bag = 83_755 + tier

        assert {:challenge, rule} = LootBags.for_level(:runecrafting_bag, level)

        assert rule == BezgelorCore.ChallengeBags.rule(bag),
               "level #{level}: Runecrafting Bag #{bag}"

        assert {:runecrafting, fragment, _, _, _} = rule

        assert fragment == 78_096 + tier and row(fragment).type_id == 515,
               "level #{level}: fragment #{fragment}"
      end

      assert %{by_level: :runecrafting_bag} = LootBags.contents(83_667)
    end

    # The Crafting Material Bag (83634, login day 19 and every ten days): nothing records its contents. It rolls as
    # the challenge Crafter's Bag (84758-84762, Novice to Expert) of the opener's step (Crafting.LootBags, a
    # designed guess). Checked at the last level of each step and at the first of the next.
    test "a Crafting Material Bag rolls the Crafter's Bag of the opener's level step" do
      assert %{by_level: :material_bag} = LootBags.contents(83_634)

      for {level, bag} <- [
            {1, 84_758},
            {19, 84_758},
            {20, 84_759},
            {29, 84_759},
            {30, 84_760},
            {39, 84_760},
            {40, 84_761},
            {49, 84_761},
            {50, 84_762}
          ] do
        rule = BezgelorCore.ChallengeBags.rule(bag)
        assert rule != nil
        assert {:challenge, ^rule} = LootBags.for_level(:material_bag, level), "level #{level}"
      end
    end

    # Every runecrafting bag of the client opens into rune materials: a bag named for a tier (Lesser to Divine,
    # and the Gladiator's Superb) into that tier's fragments, the Runecrafting Starter Bag of the first
    # runecrafting system into the Lesser ones, and the two assortments by the opener's level (designed guesses,
    # Crafting.LootBags and BezgelorCore.ChallengeBags). Before, the Item2Type 212 bags with no rule were
    # salvaged into crafting materials and the Runecrafting Bag (85262) was refused.
    test "every runecrafting bag opens into the rune fragments of its tier or of the opener's level" do
      name = fn id -> BezgelorData.Names.text(row(id).name_text_id) || "" end

      bags =
        for %{id: id} <- BezgelorData.Store.list(:items),
            name.(id) =~ ~r/Runecrafting.*Bag/,
            not BezgelorWorld.Marketplace.Rules.retired_item?(id),
            do: id

      assert length(bags) == 12, "runecrafting bags: #{inspect(Enum.sort(bags))}"
      tier_word = ~r/Lesser|Normal|Greater|Refined|High|Superb|Pure|Divine|Starter/

      for bag <- bags do
        case Regex.run(tier_word, name.(bag)) do
          [tier] ->
            tier = if tier == "Starter", do: "Lesser", else: tier

            assert %{challenge: {:runecrafting, fragment, _, _, _}} = LootBags.contents(bag),
                   "bag #{bag}"

            assert name.(fragment) == "#{tier} Rune Fragment", "bag #{bag}: fragment #{fragment}"

          nil ->
            assert %{by_level: :runecrafting_bag} = LootBags.contents(bag), "bag #{bag}"
        end
      end
    end

    # The path Upgrade Kits, the PathReward items of path levels 15 and 30. The archived Jabbithole pages of the
    # Soldier's, Scientist's and Explorer's kits (2015-03-17) record two items in each, each in half the recorded
    # openings: at 15 the path's AMP Power Upgrade and a Festival Tier 3 FABkit (20587), at 30 the path's Ability
    # Tier Point Unlock and a 14-slot bag. The Settler's kits have no page: the same Item2 blocks (derived).
    test "each path's Upgrade Kits give that path's upgrade and their second item" do
      name = fn id -> BezgelorData.Names.text(row(id).name_text_id) end
      paths = [{0, "Soldier's"}, {1, "Settler's"}, {2, "Scientist's"}, {3, "Explorer's"}]

      bags =
        for {path, who} <- paths,
            {level, upgrade} <- [{15, "AMP Power Upgrade"}, {30, "Ability Tier Point Unlock"}] do
          assert [kit] =
                   for(
                     r <- BezgelorData.Paths.level_rewards(path, level),
                     r.item2Id > 0,
                     do: r.item2Id
                   )

          assert name.(kit) == "#{who} Upgrade Kit", "path #{path} level #{level}: kit #{kit}"
          assert %{items: [{up, 1}, {second, 1}]} = LootBags.contents(kit), "kit #{kit}"
          assert name.(up) == "#{who} #{upgrade}", "kit #{kit}: upgrade #{up}"
          assert row(up).type_id == 462

          for id <- [kit, up, second],
              do: refute(BezgelorWorld.Marketplace.Rules.retired_item?(id), "item #{id}")

          if level == 15 do
            assert second == 20_587 and name.(second) == "Festival Tier 3 FABkit"
          else
            assert row(second).type_id == 134, "kit #{kit}: bag #{second}"

            assert BezgelorData.Names.text(row(second).tooltip_text_id) ==
                     "Expands your inventory by 14 slots."
          end

          second
        end

      # each path its own 14-slot bag
      assert bags |> Enum.reject(&(&1 == 20_587)) |> Enum.uniq() |> length() == 4
    end
  end

  describe "the order" do
    setup do
      {_account, character} = account_with_character()
      %{c: %{id: character.id, name: character.name}, cid: character.id}
    end

    defp give(cid, item_id, count \\ 1) do
      {:ok, model} = cid |> Inventory.load() |> Inventory.create(item_id, count, :admin)
      {:ok, _} = Inventory.commit(model)
    end

    # Every free slot of the bags taken
    defp fill_bags(cid) do
      case cid |> Inventory.load() |> Inventory.create(1, 1, :admin) do
        {:ok, model} ->
          {:ok, _} = Inventory.commit(model)
          fill_bags(cid)

        {:error, :item_inventory_full} ->
          :ok
      end
    end

    defp count(cid, item_id), do: cid |> Inventory.load() |> Inventory.item_count(item_id)
    defp guid(cid, item_id), do: cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id)) |> Map.fetch!(:id)

    defp total(cid, item_id), do: count(cid, item_id) + SupplySatchel.count(SupplySatchel.load(cid), item_id)

    test "the item goes and its materials arrive in the satchel", %{c: c, cid: cid} do
      give(cid, @sword)
      assert {:ok, packets, [{81_821, n} | _] = yield} = Salvage.salvage(c, guid(cid, @sword), rand: seq([0.9, 0.5, 0.9, 0.9, 0.99, 0.99]))
      assert n == 2
      assert count(cid, @sword) == 0
      assert SupplySatchel.count(SupplySatchel.load(cid), 81_821) == 2
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemDelete{reason: :salvage}, &1))
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.Tradeskills.ServerSupplySatchelUpdate{stack_count: 2}, &1))
      for p <- packets do
        {op, bin} = BezgelorWorld.Housing.encode(p)
        assert is_atom(op) and is_binary(bin)
      end

      assert yield == [{81_821, 2}]
    end

    test "a request for an item between two rows salvages it; one below the lowest row stays", %{
      c: c,
      cid: cid
    } do
      alias BezgelorProtocol.PacketWriter
      alias BezgelorWorld.Handler.TradeskillHandler

      state = %{
        session_data: %{
          character: Map.put(c, :level, 50),
          entity_guid: BezgelorCore.EntityId.player(cid)
        }
      }

      # Exile's Chestplate, power level 1: the lowest row is 5
      low = 1126

      request = fn item_id ->
        give(cid, item_id)
        item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == item_id))

        PacketWriter.new()
        |> PacketWriter.write_bits(item.location, 9)
        |> PacketWriter.write_uint32(item.index)
        |> PacketWriter.write_uint64(item.id)
        |> PacketWriter.to_binary()
        |> TradeskillHandler.UseLootBag.handle(state)
      end

      {chunk, _, _} = Salvage.materials(:ore, 5)
      assert {:reply_multi_world_encrypted, _, _} = request.(@between)
      assert count(cid, @between) == 0
      # one or two, one more for an excellent item, doubled by a critical success
      assert total(cid, chunk) in 2..6

      held = total(cid, chunk)
      request.(low)
      assert count(cid, low) == 1
      assert total(cid, chunk) == held
      assert {:error, :not_salvageable} = Salvage.salvage(c, guid(cid, low))
    end

    # The report: a level 20 character salvaged more than forty pieces of gear and got no power core
    test "forty pieces of salvaged gear give power cores", %{c: c, cid: cid} do
      alias BezgelorProtocol.PacketWriter
      alias BezgelorWorld.Handler.TradeskillHandler

      :rand.seed(:exsss, {2289, 20, 40})
      guid = BezgelorCore.EntityId.player(cid)
      state = %{session_data: %{character: Map.put(c, :level, 20), entity_guid: guid}}

      for i <- 1..40 do
        gear = Enum.at([@light, @medium, @sword], rem(i, 3))
        give(cid, gear)
        item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == gear))

        payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(item.location, 9)
          |> PacketWriter.write_uint32(item.index)
          |> PacketWriter.write_uint64(item.id)
          |> PacketWriter.to_binary()

        reply = TradeskillHandler.UseLootBag.handle(payload, state)
        assert {:reply_multi_world_encrypted, _, _} = reply
        assert count(cid, gear) == 0
      end

      cores = for id <- [82_659, 82_661], into: %{}, do: {id, total(cid, id)}
      held = cores |> Map.values() |> Enum.sum()
      assert held in 1..20, "cores held: #{inspect(cores)}"
      assert total(cid, 81_821) > 0
    end

    test "a stack loses one item; a full satchel slot spills into the bags", %{c: c, cid: cid} do
      give(cid, @decor, 5)
      limit = SupplySatchel.limit()
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_700, limit - 1)
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)

      assert {:ok, _, [{14_700, 2}]} = Salvage.salvage(c, guid(cid, @decor), rand: seq([0.9, 0.99, 0.9, 0.9]))
      assert count(cid, @decor) == 4
      # one went into the satchel (to 250), one into the bags
      assert SupplySatchel.count(SupplySatchel.load(cid), 14_700) == limit
      assert count(cid, 14_700) == 1
    end

    test "refusals change nothing", %{c: c, cid: cid} do
      give(cid, @junk, 3)
      assert {:error, :not_salvageable} = Salvage.salvage(c, guid(cid, @junk))
      assert {:error, :no_item} = Salvage.salvage(c, 999_999_999)
      assert count(cid, @junk) == 3

      # bags with no room for the materials of a stack that stays: nothing changes
      give(cid, @decor, 2)
      for _ <- 1..14, do: give(cid, 1, 1)
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_700, SupplySatchel.limit())
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      assert {:error, :item_inventory_full} = Salvage.salvage(c, guid(cid, @decor), rand: seq([0.9, 0.5, 0.9, 0.9]))
      assert count(cid, @decor) == 2
      assert count(cid, 14_700) == 0
    end

    # Production report 3: Protostar's Revolutionary Rucksack (a loot bag every new character gets)
    # could not be opened. Opening it gives the next rucksack, credits and (the first) the two
    # provisional mount licences, not materials (Crafting.LootBags, designed).
    test "a Protostar rucksack opens into the next one, credits and the provisional licences", %{c: c, cid: cid} do
      c3 = Map.put(c, :level, 3)
      give(cid, 80_875)
      gold = BezgelorDb.Inventory.get_currency(cid, :gold)

      assert {:ok, packets, yield} = Salvage.salvage(c3, guid(cid, 80_875))
      assert Enum.sort(yield) == [{49_854, 1}, {49_979, 1}, {80_876, 1}]
      assert count(cid, 80_875) == 0
      assert count(cid, 80_876) == 1 and count(cid, 49_854) == 1 and count(cid, 49_979) == 1
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == gold + 25 * 3 * 3
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemDelete{reason: :salvage}, &1))
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{}, &1))

      for p <- packets do
        {op, bin} = BezgelorWorld.Housing.encode(p)
        assert is_atom(op) and is_binary(bin)
      end

      # the last one holds only credits
      give(cid, 80_884)
      assert {:ok, _, []} = Salvage.salvage(Map.put(c, :level, 50), guid(cid, 80_884))
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == gold + 25 * 9 + 25 * 50 * 50
    end

    # Daily Rewards: the Plump Purse (84942, "A bag of money!", login day 17 and every 30 days) gives a hundred
    # kills of credits at the opener's level, 125 x level^2 copper (Crafting.LootBags, a designed guess).
    test "a Plump Purse gives 125 x level squared copper", %{c: c, cid: cid} do
      gold = BezgelorDb.Inventory.get_currency(cid, :gold)

      give(cid, 84_942, 2)
      assert {:ok, _packets, []} = Salvage.salvage(Map.put(c, :level, 50), guid(cid, 84_942))
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == gold + 125 * 50 * 50

      assert {:ok, _packets, []} = Salvage.salvage(Map.put(c, :level, 10), guid(cid, 84_942))
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == gold + 125 * 50 * 50 + 125 * 10 * 10
      assert count(cid, 84_942) == 0
    end

    # Daily Rewards: the Nexus Survival Kit (83615, login day 1) gives five VendiShots and five food of the
    # opener's step and five Go Juice: the items of a pre-launch PTR report, Salted Steak and VendiShot Mk. V
    # at the level-20 step (Crafting.LootBags; the step by level a designed guess).
    test "a Nexus Survival Kit gives VendiShots and food of the opener's step and Go Juice", %{
      c: c,
      cid: cid
    } do
      # VendiShot Mk. I and Unflavored Jerky, Mk. V and Salted Steak, Mk. X and Cold Pasta
      for {level, shot, food} <- [{1, 81_917, 81_907}, {20, 81_921, 81_911}, {50, 81_926, 81_916}] do
        give(cid, 83_615)

        assert {:ok, _packets, yield} =
                 Salvage.salvage(Map.put(c, :level, level), guid(cid, 83_615))

        assert Enum.sort(yield) == Enum.sort([{shot, 5}, {food, 5}, {14_892, 5}]), "level #{level}"
        assert count(cid, shot) == 5
        assert count(cid, food) == 5
      end

      assert count(cid, 83_615) == 0
      assert count(cid, 14_892) == 15
    end

    # The kit gives three stacks. Opening the last one frees its slot, which holds one of them: with the bags
    # otherwise full the open is refused and the kit is kept, with nothing given.
    test "a Nexus Survival Kit opened with full bags is kept", %{c: c, cid: cid} do
      give(cid, 83_615)
      for _ <- 1..15, do: give(cid, 1)

      assert {:error, :item_inventory_full} = Salvage.salvage(Map.put(c, :level, 50), guid(cid, 83_615))
      assert count(cid, 83_615) == 1

      for id <- [81_926, 81_916, 14_892], do: assert(count(cid, id) == 0, "item #{id}")
    end

    # Report 3374 (a level 30 Medic): the day 14 Assorted Runecrafting Bag was refused. It opens as the challenge
    # Runecrafting Bag of the opener's rune tier (Crafting.LootBags, a designed guess). With every roll at 0 the
    # bag gives the fewest fragments of its tier and the fewest signs, all of the first element (Sign of Fire).
    test "an Assorted Runecrafting Bag gives the fragments and signs of the opener's rune tier",
         %{c: c, cid: cid} do
      # Refined (83758) at level 30: 4-6 Refined Rune Fragments, 5-8 signs; Lesser (83755) at 5: 1-3 and 2-4
      for {level, fragment, fragments, signs} <- [{30, 78_099, 4, 5}, {5, 78_096, 1, 2}] do
        give(cid, 83_667)

        assert {:ok, _packets, yield} =
                 Salvage.salvage(Map.put(c, :level, level), guid(cid, 83_667), rand: seq([0.0]))

        assert yield == [{fragment, fragments}, {78_089, signs}], "level #{level}"
        assert total(cid, fragment) == fragments
      end

      assert count(cid, 83_667) == 0
      assert total(cid, 78_089) == 5 + 2
    end

    # A Pure Runecrafting Bag (Item2Type 212) was salvaged into crafting materials and the Runecrafting Bag
    # (85262) refused. With every roll at 0: the Pure bag's fewest Pure Rune Fragments (10) and signs (8) with a
    # Minor Set Focus, and the Runecrafting Bag at level 30 the Refined bag's (4 and 5).
    test "a Pure Runecrafting Bag and a Runecrafting Bag give rune fragments and signs",
         %{c: c, cid: cid} do
      for {bag, level, yield} <- [
            {83_761, 50, [{78_102, 10}, {78_089, 8}, {78_108, 1}]},
            {85_262, 30, [{78_099, 4}, {78_089, 5}]}
          ] do
        give(cid, bag)
        before = for {id, _} <- yield, do: total(cid, id)

        assert {:ok, _packets, ^yield} =
                 Salvage.salvage(Map.put(c, :level, level), guid(cid, bag), rand: seq([0.0]))

        assert count(cid, bag) == 0

        for {{id, n}, had} <- Enum.zip(yield, before),
            do: assert(total(cid, id) == had + n, "bag #{bag}: item #{id}")
      end
    end

    # Report 3374: a Scientist's Upgrade Kit was refused. Both Scientist's kits open into their two items.
    test "the Scientist's Upgrade Kits open into their upgrade and second item", %{c: c, cid: cid} do
      for {kit, items} <- [
            {49_995, [{49_987, 1}, {20_587, 1}]},
            {49_999, [{49_991, 1}, {19_276, 1}]}
          ] do
        give(cid, kit)
        assert {:ok, _packets, ^items} = Salvage.salvage(c, guid(cid, kit))
        assert count(cid, kit) == 0
        for {id, n} <- items, do: assert(count(cid, id) == n, "kit #{kit}: item #{id}")
      end
    end

    # The log is the only record of how many requests opened how many rucksacks (vm1, 2026-11-30: five of
    # the chain in 75 seconds, which the player remembered as one).
    test "a loot bag open is logged with its credits and where the request pointed", %{c: c, cid: cid} do
      previous = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: previous) end)

      c3 = Map.put(c, :level, 3)
      give(cid, 80_875)
      item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == 80_875))

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, _, _} = Salvage.use_item(c3, %{location: item.location, bag_index: item.index, item_guid: 0})
        end)

      assert log =~ "opened loot bag 80875 into 1 x 80876, 1 x 49854, 1 x 49979, 225 credits"
      assert log =~ "(location #{item.location} slot #{item.index}, guid 0)"

      # An ordinary item is salvaged, with no credits to say.
      give(cid, @sword)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert {:ok, _, _} = Salvage.salvage(c3, guid(cid, @sword))
        end)

      assert log =~ "salvaged item #{@sword} into "
      refute log =~ "credits"
    end

    test "a rucksack above the character's level stays shut", %{c: c, cid: cid} do
      give(cid, 80_876)
      assert {:error, :level_too_low} = Salvage.salvage(Map.put(c, :level, 4), guid(cid, 80_876))
      assert count(cid, 80_876) == 1
      assert count(cid, 80_877) == 0
    end

    test "ClientItemUseLootBag: the item at the location the client names, or by its guid", %{c: c, cid: cid} do
      c3 = Map.put(c, :level, 3)
      give(cid, 80_875)
      item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == 80_875))

      assert {:ok, _, _} = Salvage.use_item(c3, %{location: item.location, bag_index: item.index, item_guid: 0})
      assert count(cid, 80_875) == 0 and count(cid, 80_876) == 1

      # an empty slot: the guid names it
      give(cid, @sword)
      assert {:ok, _, [{81_821, _} | _]} = Salvage.use_item(c3, %{location: 1, bag_index: 999, item_guid: guid(cid, @sword)})
      assert count(cid, @sword) == 0

      assert {:error, :no_item} = Salvage.use_item(c3, %{location: 1, bag_index: 999, item_guid: 0})
    end

    # Owner's retest 2026-11-30: a salvage with full bags was refused with nothing sent, so the item
    # "returned to the inventory with no resulting items". The client now gets its inventory-full error.
    test "ClientItemUseLootBag with no room tells the client the bags are full", %{c: c, cid: cid} do
      give(cid, @decor, 2)
      for _ <- 1..15, do: give(cid, 1, 1)
      {satchel, _, 0} = SupplySatchel.add(%{}, 14_700, SupplySatchel.limit())
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      guid = guid(cid, @decor)

      result = Salvage.salvage(c, guid, rand: seq([0.9, 0.5, 0.9, 0.9]))
      assert {:error, :item_inventory_full} = result

      assert {:ok, [%BezgelorProtocol.Packets.World.ServerItemError{error_code: :item_inventory_full, item_guid: ^guid}]} =
               BezgelorWorld.Handler.TradeskillHandler.loot_bag_result(result, %{session: nil}, %{item_guid: guid})

      assert count(cid, @decor) == 2
    end

    test "challenge caches give one rune in the bags, never salvage materials", %{c: c, cid: cid} do
      for {cache, rune} <- [
            {84_699, 78_255},
            {84_727, 81_208},
            {84_735, 81_213},
            {84_739, 81_219}
          ] do
        give(cid, cache)
        assert {:ok, _, [{^rune, 1}]} = Salvage.salvage(c, guid(cid, cache), rand: fn -> 1.0 end)
        assert count(cid, cache) == 0
        assert count(cid, rune) == 1
      end

      assert SupplySatchel.load(cid) == %{}
    end

    test "a fragment goes into the satchel, and into the bags when its slot is full", %{
      c: c,
      cid: cid
    } do
      rolls = [0.01, 0.0, 0.99, 0.99, 0.99, 0.0]
      give(cid, @sword)

      assert {:ok, packets, [{81_821, 2}, {78_096, 2}]} =
               Salvage.salvage(c, guid(cid, @sword), rand: seq(rolls))

      assert SupplySatchel.count(SupplySatchel.load(cid), 78_096) == 2
      material = SupplySatchel.material_id(78_096)

      assert [%{stack_count: 2}] =
               Enum.filter(
                 packets,
                 &match?(
                   %BezgelorProtocol.Packets.World.Tradeskills.ServerSupplySatchelUpdate{
                     material_id: ^material
                   },
                   &1
                 )
               )

      limit = SupplySatchel.limit()
      {satchel, _, 0} = SupplySatchel.add(%{}, 78_096, limit - 1)
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      give(cid, @sword)
      assert {:ok, _, _} = Salvage.salvage(c, guid(cid, @sword), rand: seq(rolls))
      assert SupplySatchel.count(SupplySatchel.load(cid), 78_096) == limit
      assert count(cid, 78_096) == 1
    end

    # The sword's own slot is free once it is gone; the first material takes it, and the fragment finds none.
    test "no room for the fragment: the item stays and nothing arrives", %{c: c, cid: cid} do
      give(cid, @sword)
      for _ <- 1..15, do: give(cid, 1, 1)
      {satchel, _, 0} = SupplySatchel.add(%{}, 81_821, SupplySatchel.limit())
      {satchel, _, 0} = SupplySatchel.add(satchel, 78_096, SupplySatchel.limit())
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)
      before = SupplySatchel.load(cid)
      guid = guid(cid, @sword)

      # the same rolls without the fragment fit, so it is the fragment that has no room
      rolls = [0.99, 0.0, 0.99, 0.99, 0.99, 0.0]
      assert {:error, :item_inventory_full} = Salvage.salvage(c, guid, rand: seq(rolls))
      assert count(cid, @sword) == 1 and count(cid, 81_821) == 0 and count(cid, 78_096) == 0
      assert SupplySatchel.load(cid) == before

      assert {:ok, _, [{81_821, 1}]} =
               Salvage.salvage(c, guid, rand: seq([0.99, 0.0, 0.99, 0.99, 0.99, 0.99]))
    end

    test "ClientItemUseLootBag for gear gives its fragment once", %{c: c, cid: cid} do
      alias BezgelorProtocol.{PacketReader, PacketWriter}
      alias BezgelorWorld.Handler.TradeskillHandler

      :rand.seed(:exsss, {3467, 6, 0})
      guid = BezgelorCore.EntityId.player(cid)
      state = %{session_data: %{character: c, entity_guid: guid}}
      material = SupplySatchel.material_id(78_096)

      last =
        Enum.reduce(1..60, nil, fn _, last ->
          give(cid, @sword)

          item =
            cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == @sword))

          payload =
            PacketWriter.new()
            |> PacketWriter.write_bits(item.location, 9)
            |> PacketWriter.write_uint32(item.index)
            |> PacketWriter.write_uint64(item.id)
            |> PacketWriter.to_binary()

          reply = TradeskillHandler.UseLootBag.handle(payload, state)
          assert {:reply_multi_world_encrypted, packets, _} = reply
          assert count(cid, @sword) == 0

          Enum.reduce(packets, last, fn
            {:server_supply_satchel_update, data}, last ->
              r = PacketReader.new(data)
              {:ok, id, r} = PacketReader.read_bits(r, 14)
              {:ok, n, _} = PacketReader.read_bits(r, 16)
              if id == material, do: n, else: last

            _, last ->
              last
          end)
        end)

      assert total(cid, 78_096) > 0
      assert last == total(cid, 78_096)
    end

    test "challenge crafting and runecrafting rewards go to the satchel by tier", %{
      c: c,
      cid: cid
    } do
      # First family and lowest counts. A hoard uses its named tier even at power 29 or 46.
      hoards = [84_698, 84_722, 84_726, 84_734, 84_738]

      for {hoard, i} <- Enum.with_index(hoards) do
        for {bag, material, amount} <- [
              {84_758 + i, 81_821 + 9 * i, 3},
              {hoard, 81_823 + 9 * i, 1}
            ] do
          give(cid, bag)

          assert {:ok, _, [{^material, ^amount}]} =
                   Salvage.salvage(c, guid(cid, bag), rand: fn -> 0.0 end)

          assert count(cid, bag) == 0
          assert SupplySatchel.count(SupplySatchel.load(cid), material) == amount
        end
      end

      for {signs, i} <- Enum.with_index([2, 3, 4, 5, 6, 8]) do
        bag = 83_755 + i
        fragment = 78_096 + i
        before = SupplySatchel.load(cid)
        give(cid, bag)
        assert {:ok, _, items} = Salvage.salvage(c, guid(cid, bag), rand: fn -> 0.0 end)
        assert Enum.sort(items) == [{78_089, signs}, {fragment, i + 1}]
        assert count(cid, bag) == 0
        after_open = SupplySatchel.load(cid)

        for {id, n} <- items do
          assert SupplySatchel.count(after_open, id) - SupplySatchel.count(before, id) == n
        end
      end
    end

    test "a runecrafting bag is kept if only part of its contents fits", %{c: c, cid: cid} do
      give(cid, 83_755)
      for _ <- 1..15, do: give(cid, 1)
      {satchel, _, 0} = SupplySatchel.add(%{}, 78_089, SupplySatchel.limit())
      {satchel, _, 0} = SupplySatchel.add(satchel, 78_096, SupplySatchel.limit())
      BezgelorDb.Tradeskills.put_satchel(cid, satchel)

      assert {:error, :item_inventory_full} =
               Salvage.salvage(c, guid(cid, 83_755), rand: fn -> 0.0 end)

      assert count(cid, 83_755) == 1
      assert count(cid, 78_089) == 0
      assert count(cid, 78_096) == 0
      assert SupplySatchel.load(cid) == satchel
    end

    test "every Challenger's bag and crate gives the promised slot, class and tier" do
      # Equipped inventory indices in the order of the eleven named bags in each tier.
      slots = [15, 7, 8, 10, 4, 5, 3, 2, 1, 0, 16]

      for id <- 85_149..85_244, class <- [1, 2, 3, 4, 5, 7], roll <- [0.0, 1.0] do
        assert %{gear: spec} = LootBags.contents(id)
        bag = row(id)
        crate = id >= 85_237
        quality = if crate or roll == 1.0, do: bag.quality_id, else: bag.quality_id + 1
        assert reward = LootBags.roll_gear(spec, class, fn -> roll end)
        gear = row(reward)
        assert gear.required_level == bag.power_level
        assert gear.quality_id == quality
        assert gear.power_level == bag.power_level + 2 * (quality - 3)

        wearable = BezgelorWorld.DayOne.ScenarioKit.slots(class)
        assert {_, slot} = List.keyfind(wearable, gear.type_id, 0)

        if crate do
          assert Loot.gear_item(reward)
        else
          assert slot == Enum.at(slots, rem(id - 85_149, 11))
        end
      end
    end

    test "Challenger's gear bags give one level-six item for the character's class" do
      for class <- [1, 2, 3, 4, 5, 7] do
        {_, character} = account_with_character(class: class, level: 6)
        cid = character.id
        c = %{id: cid, name: character.name, level: 6}

        give(cid, 85_152, 4)

        for {roll, quality} <- [{0.10, 3}, {0.09, 4}], variant <- [0.0, 0.99] do
          rand = seq([roll, variant])
          assert {:ok, _, [{id, 1}]} = Salvage.salvage(c, guid(cid, 85_152), rand: rand)
          assert %{type_id: 301, required_level: 6, quality_id: ^quality} = row(id)
          # In each Item2 set the class weapon immediately follows its matching implant.
          assert %{q: ^quality, rl: 6} = weapon = Loot.gear_item(id + 1)
          assert Loot.usable_by?(weapon, class)
          assert count(cid, id) == 1
        end

        assert count(cid, 85_152) == 0
        give(cid, 85_237)
        assert {:ok, _, [{id, 1}]} = Salvage.salvage(c, guid(cid, 85_237), rand: fn -> 0.0 end)
        assert %{required_level: 6, quality_id: 4} = row(id)
        assert %{q: 4, rl: 6} = gear = Loot.gear_item(id)
        assert Loot.usable_by?(gear, class)
        assert count(cid, 85_237) == 0 and count(cid, id) == 1
        assert SupplySatchel.load(cid) == %{}
      end
    end

    test "repeating a bag's guid does not salvage the gear that replaced it", %{c: c, cid: cid} do
      give(cid, 85_237)
      request = %{location: 1, bag_index: 0, item_guid: guid(cid, 85_237)}

      assert {:ok, _, [{gear, 1}]} = Salvage.use_item(c, request)
      assert %{item_id: ^gear} = Inventory.get_item(Inventory.load(cid), 1, 0)
      assert {:error, :no_item} = Salvage.use_item(c, request)
      assert count(cid, gear) == 1
      assert SupplySatchel.load(cid) == %{}
    end

    test "full bags leave a stack of Challenger's gear bags intact", %{c: c, cid: cid} do
      give(cid, 85_152, 2)
      for _ <- 1..15, do: give(cid, 1)
      assert {:error, :item_inventory_full} = Salvage.salvage(c, guid(cid, 85_152))
      assert count(cid, 85_152) == 2
    end

    test "ClientItemUseLootBag explains a refused daily reward and keeps it", %{c: c, cid: cid} do
      alias BezgelorProtocol.PacketWriter
      alias BezgelorWorld.Handler.TradeskillHandler

      state = %{session_data: %{character: c, entity_guid: BezgelorCore.EntityId.player(cid)}}

      # Loot bags with no contents: 75012 Phageform Mount Customization and 91009 Contract Commission. 83618 Elder
      # Gem Voucher and 84943 Renown Certificate stood here; the amounts of the login vouchers are known from the
      # live game (Crafting.LootBags.currency_bag/1). 84947 Satchel of OmniBits used to stand here; since 2026-12-12 the three OmniBits
      # bags open into OmniBits on the account (Crafting.LootBags, the owner's call), so the Satchel is no longer
      # refused. 84942 Plump Purse and 83615 Nexus Survival Kit stood here too: they open now (contents by level).
      for id <- [75_012, 91_009] do
        give(cid, id)
        item = cid |> Inventory.load() |> Inventory.items() |> Enum.find(&(&1.item_id == id))

        payload =
          PacketWriter.new()
          |> PacketWriter.write_bits(item.location, 9)
          |> PacketWriter.write_uint32(item.index)
          |> PacketWriter.write_uint64(item.id)
          |> PacketWriter.to_binary()

        text = "Opening this item isn't enabled on this server. It's still in your inventory."
        notice = BezgelorProtocol.Packets.World.Chat.ServerChat.system(text)

        assert {:reply_multi_world_encrypted, [BezgelorWorld.Housing.encode(notice)], state} ==
                 TradeskillHandler.UseLootBag.handle(payload, state)

        assert count(cid, id) == 1
      end
    end

    # The login vouchers whose tooltips name a currency and no amount. The amounts are those of the WildStar Wiki's
    # pages of 4 November 2017 (docs/design/designed-values.md, "Loot bags"). They were refused before (report 3964).
    @login_vouchers [
      # Elder Gem Voucher
      {83_618, 3, :elder_gems, 15},
      # Crafting Vouchers
      {84_945, 4, :crafting_vouchers, 200},
      # Renown Certificate
      {84_943, 2, :renown, 2100},
      # Medal of Glory
      {84_944, 7, :glory, 50}
    ]

    test "a login voucher pays the amount known from the live game and is used up", %{c: c, cid: cid} do
      for {bag, type, field, amount} <- @login_vouchers do
        before = BezgelorDb.Inventory.get_currency(cid, field)
        give(cid, bag, 2)

        assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}"
        assert count(cid, bag) == 1, "bag #{bag}: one opening uses up one"
        assert BezgelorDb.Inventory.get_currency(cid, field) == before + amount, "bag #{bag}"

        # the client is told the new total
        told = BezgelorProtocol.Packets.World.ServerCombatReward.currency(type, before + amount)
        assert told in packets, "bag #{bag}"
      end

      assert SupplySatchel.load(cid) == %{}
    end

    # A voucher gives no item, so it needs no room.
    test "a login voucher opens with full bags", %{c: c, cid: cid} do
      for {bag, _type, field, amount} <- @login_vouchers do
        before = BezgelorDb.Inventory.get_currency(cid, field)
        give(cid, bag, 2)
        fill_bags(cid)

        assert {:ok, _packets, []} = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}"
        assert count(cid, bag) == 1, "bag #{bag}"
        assert BezgelorDb.Inventory.get_currency(cid, field) == before + amount, "bag #{bag}"

        assert {:ok, _packets, []} = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}: the last of the stack"
      end
    end

    # The client's CurrencyType gives none of the four a cap, so the most is what the wallet stores.
    test "a login voucher that doesn't fit in the wallet is refused whole and kept", %{c: c, cid: cid} do
      most = 2_147_483_647

      for {bag, _type, field, amount} <- @login_vouchers do
        assert BezgelorDb.Schema.CharacterCurrency.currency_info(field).max == nil

        give(cid, bag, 2)
        held = BezgelorDb.Inventory.get_currency(cid, field)
        {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, field, most - amount + 1 - held)

        assert {:error, :currency_full} = result = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}"
        assert count(cid, bag) == 2, "bag #{bag} is kept"
        assert BezgelorDb.Inventory.get_currency(cid, field) == most - amount + 1, "bag #{bag}: nothing paid"

        # the player is told why
        assert {:ok, [%{text: text}]} = BezgelorWorld.Handler.TradeskillHandler.loot_bag_result(result, %{}, %{})
        assert text =~ "still in your inventory"

        # one less and it fits to the last coin
        {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, field, -1)
        assert {:ok, _packets, []} = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}"
        assert BezgelorDb.Inventory.get_currency(cid, field) == most
        assert count(cid, bag) == 1
      end
    end

    # 71833 Expedition Merits pays copper and Renown: with no room for the Renown the copper isn't paid either.
    test "a bag of credits and a currency is refused whole and kept", %{c: c, cid: cid} do
      c = Map.put(c, :level, 50)
      give(cid, 71_833)
      held = BezgelorDb.Inventory.get_currency(cid, :renown)
      {:ok, _} = BezgelorDb.Inventory.modify_currency(cid, :renown, 2_147_483_647 - held)
      gold = BezgelorDb.Inventory.get_currency(cid, :gold)

      assert {:error, :currency_full} = Salvage.salvage(c, guid(cid, 71_833))
      assert count(cid, 71_833) == 1
      assert BezgelorDb.Inventory.get_currency(cid, :gold) == gold
      assert BezgelorDb.Inventory.get_currency(cid, :renown) == 2_147_483_647
    end

    # Two clicks before the first answer name the same item.
    test "two quick clicks on one login bag pay once", %{c: c, cid: cid} do
      for {bag, _type, field, amount} <- @login_vouchers do
        before = BezgelorDb.Inventory.get_currency(cid, field)
        give(cid, bag)
        guid = guid(cid, bag)

        results = 1..2 |> Enum.map(fn _ -> Task.async(fn -> Salvage.salvage(c, guid) end) end) |> Task.await_many(30_000)

        assert [{:error, :no_item}, {:ok, _packets, []}] = Enum.sort_by(results, &elem(&1, 0)), "bag #{bag}"
        assert count(cid, bag) == 0, "bag #{bag}"
        assert BezgelorDb.Inventory.get_currency(cid, field) == before + amount, "bag #{bag}: paid once"
      end

      give(cid, 83_634)
      guid = guid(cid, 83_634)

      results =
        1..2
        |> Enum.map(fn _ -> Task.async(fn -> Salvage.salvage(c, guid, rand: fn -> 0.0 end) end) end)
        |> Task.await_many(30_000)

      assert [{:error, :no_item}, {:ok, _packets, yield}] = Enum.sort_by(results, &elem(&1, 0))
      assert count(cid, 83_634) == 0
      assert Enum.sum(for {id, _} <- Enum.uniq_by(yield, &elem(&1, 0)), do: total(cid, id)) == 3
    end

    test "a Crafting Material Bag gives three to five materials and is used up", %{c: c, cid: cid} do
      for roll <- [0.0, 0.99] do
        give(cid, 83_634)
        assert {:ok, _packets, yield} = Salvage.salvage(c, guid(cid, 83_634), rand: fn -> roll end)
        assert count(cid, 83_634) == 0
        assert yield |> Enum.map(&elem(&1, 1)) |> Enum.sum() == if(roll == 0.0, do: 3, else: 5)

        for {id, _} <- yield do
          assert id in 81_821..81_865, "#{id} is a crafting material"
          assert total(cid, id) > 0
        end
      end
    end

    # The Fruit Basket (47155, "Guardians of the Grove") was refused: no contents. It gives what the Expert Crafter's
    # Bag gives (84762: three to five materials of the top step) and a Superb Runecrafting Bag, which opens in turn.
    test "a Fruit Basket gives three to five materials of the top step and a Superb Runecrafting Bag",
         %{c: c, cid: cid} do
      for {roll, materials} <- [{0.0, [{81_857, 3}]}, {0.999, [{81_865, 5}]}] do
        give(cid, 47_155)
        before = for {id, _} <- materials, do: total(cid, id)

        assert {:ok, _packets, yield} =
                 Salvage.salvage(Map.put(c, :level, 50), guid(cid, 47_155), rand: seq([roll]))

        assert yield == materials ++ [{83_760, 1}]
        assert count(cid, 47_155) == 0
        assert count(cid, 83_760) == 1
        for {{id, n}, had} <- Enum.zip(materials, before), do: assert(total(cid, id) == had + n)

        assert {:ok, _packets, [{78_101, _} | _]} =
                 Salvage.salvage(Map.put(c, :level, 50), guid(cid, 83_760), rand: seq([roll]))
      end
    end

    # The Prestigious Bags of Signs and of Fragments (73833, 73834; sold for Prestige) were refused: no contents.
    test "the Prestigious Bags give 24 to 30 signs and 10 to 12 Pure Rune Fragments", %{c: c, cid: cid} do
      for {bag, roll, yield} <- [
            {73_833, 0.0, [{78_089, 24}]},
            {73_833, 0.999, [{78_095, 30}]},
            {73_834, 0.0, [{78_102, 10}]},
            {73_834, 0.999, [{78_102, 12}]}
          ] do
        give(cid, bag)
        before = for {id, _} <- yield, do: total(cid, id)

        assert {:ok, _packets, ^yield} =
                 Salvage.salvage(Map.put(c, :level, 50), guid(cid, bag), rand: seq([roll]))

        assert count(cid, bag) == 0
        for {{id, n}, had} <- Enum.zip(yield, before), do: assert(total(cid, id) == had + n)
      end
    end

    test "a stack of Crafting Material Bags loses one, and full bags and a full satchel keep it", %{c: c, cid: cid} do
      give(cid, 83_634, 3)
      assert {:ok, _packets, [_ | _]} = Salvage.salvage(c, guid(cid, 83_634), rand: fn -> 0.0 end)
      assert count(cid, 83_634) == 2

      # full bags alone: the materials go into the satchel
      fill_bags(cid)
      assert {:ok, _packets, [_ | _]} = Salvage.salvage(c, guid(cid, 83_634), rand: fn -> 0.0 end)
      assert count(cid, 83_634) == 1

      # no room in either (two bags, so that the opened one leaves no free slot): nothing changes
      model = cid |> Inventory.load()
      {:ok, model} = Inventory.create(model, 83_634, 1, :admin)
      {:ok, _} = Inventory.commit(model)

      full =
        Enum.reduce(81_821..81_865, SupplySatchel.load(cid), fn id, satchel ->
          {satchel, _, _} = SupplySatchel.add(satchel, id, SupplySatchel.limit())
          satchel
        end)

      BezgelorDb.Tradeskills.put_satchel(cid, full)
      full = SupplySatchel.load(cid)

      assert {:error, :item_inventory_full} = Salvage.salvage(c, guid(cid, 83_634), rand: fn -> 0.0 end)
      assert count(cid, 83_634) == 2
      assert SupplySatchel.load(cid) == full
    end

    # Daily Rewards (1.1.3 report): the login days give loot bags whose contents no client table holds. Opening
    # one used to roll crafting materials (84949 Hefty Sack of Service Tokens into Galactium Chunk, 83615 Nexus
    # Survival Kit into Iron Chunk) and the bag was gone. The only one left of those the 365 days hand out:
    # (83632, the Common Dye Bag, opens now: it is a dye box; 83616, the Housing Decor Bag, opens now: it is a decor
    # chest, test/housing/decor_chests_test.exs; 83615 Nexus Survival Kit, 84942 Plump Purse, 83634 Crafting
    # Material Bag and 83667 Assorted Runecrafting Bag open now too, into contents by the opener's level)
    @daily_bags [75_012]

    test "a loot bag with no designed contents is refused and kept, never salvaged into materials", %{c: c, cid: cid} do
      for bag <- @daily_bags do
        give(cid, bag)
        assert {:error, :not_openable} = Salvage.salvage(c, guid(cid, bag)), "loot bag #{bag}"
        assert count(cid, bag) == 1, "loot bag #{bag} is kept"
      end

      assert SupplySatchel.load(cid) == %{}
    end

    # The player's report (Eldarion Proudshield, 2026-12-05): boxes opened "into 1-2 ore". A container that is
    # not gear (Item2Type outside the Salvage table) reached the generic materials roll and was consumed for ore.
    # Production's journal shows 1,099 such salvage events by 422 characters. Every container below is named by
    # SalvageException or is a loot-bag type and has no contents the client holds: refuse it and keep it.
    @containers [
      # PvP gear kit (447), tradeskill loot bag (448), rune sack (531), lockbox (562), coffer (563). (A dye
      # collection, 349, opens now: it rolls a dye of its quality.)
      27_493, 38_292, 74_048, 91_285, 91_331
    ]

    # The client lists these as salvageable containers (owner's call, 2026-12-09): they roll the generic
    # materials as in 1.2.0. 14695 supply bag (212), 13365 scrap box (199), 42995 carcass (400).
    @rolling_containers [14_695, 13_365, 42_995]

    test "a container that is not gear is refused and kept, never rolled into crafting materials", %{c: c, cid: cid} do
      for box <- @containers do
        give(cid, box)
        assert {:error, :not_openable} = Salvage.salvage(c, guid(cid, box)), "container #{box}"
        assert count(cid, box) == 1, "container #{box} is kept"
      end

      assert SupplySatchel.load(cid) == %{}
    end

    test "a supply bag, a scrap box and a carcass roll materials and are used up", %{c: c, cid: cid} do
      for box <- @rolling_containers do
        give(cid, box)
        assert {:ok, _packets, yield} = Salvage.salvage(c, guid(cid, box)), "container #{box}"
        assert yield != [], "container #{box} gives materials"
        assert count(cid, box) == 0, "container #{box} is used up"
      end
    end

    test "gear and cloth salvageables still roll materials; containers do not" do
      for gear <- [@light, @medium, @heavy, @sword, @support, @decor], do: assert(Salvage.rolls_materials?(row(gear).type_id))
      assert Salvage.rolls_materials?(453)
      for box <- @rolling_containers, do: assert(Salvage.rolls_materials?(row(box).type_id), "container #{box}")
      for box <- @containers, do: refute(Salvage.rolls_materials?(row(box).type_id), "container #{box}")
    end

    # Vouchers: the box's own tooltip names one amount of one currency, so the contents are the client's text
    # ("Right-click to claim 50,000 Renown!"). 50028 Bag of Renown, 49685 Pouch of Prestige, 71870 (25 Glory),
    # 86301 Basic Crate of CoGS Sim-Cards (300 of the currency item).
    test "a voucher box opens into the currency its tooltip names", %{c: c, cid: cid} do
      assert %{currencies: [{2, 50_000}]} = LootBags.voucher(50_028)
      assert %{currencies: [{5, 5000}]} = LootBags.voucher(49_685)
      assert %{currencies: [{7, 25}]} = LootBags.voucher(71_870)
      assert %{items: [{sim_card, 300}]} = LootBags.voucher(86_301)
      assert row(sim_card).name_text_id != nil

      give(cid, 50_028)
      before = BezgelorDb.Inventory.get_currency(cid, :renown)
      assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, 50_028))
      assert count(cid, 50_028) == 0
      assert BezgelorDb.Inventory.get_currency(cid, :renown) == before + 50_000
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerCombatReward{}, &1))

      give(cid, 86_301)
      assert {:ok, _, [{^sim_card, 300}]} = Salvage.salvage(c, guid(cid, 86_301))
      assert total(cid, sim_card) == 300
    end

    test "a box whose tooltip names no amount, or a random one, is not a voucher and stays shut", %{c: c, cid: cid} do
      # 75012 Phageform Mount Customization (no currency), 91009 Contract Commission ("a small amount of Prestige")
      for box <- [75_012, 91_009] do
        assert LootBags.voucher(box) == nil, "box #{box}"
        give(cid, box)
        assert {:error, :not_openable} = Salvage.salvage(c, guid(cid, box))
        assert count(cid, box) == 1
      end
    end

    # Dye boxes: a crate whose tooltip names its dyes ("one random dye from the Protostar Premium Dye collection:
    # Black Beetle, Lava, Chrome, or Sunset") teaches one of them; any other dye bag (a Common Dye Bag, Item2Type
    # 450) puts a tradeable dye item into the bags.
    test "a dye crate that names its dyes gives one of them", %{c: c, cid: cid} do
      assert %{dye: {:named, ramps}} = LootBags.dye_bag(84_620)
      assert length(ramps) == 4 and 372 in ramps and 370 in ramps and 369 in ramps
      assert %{dye: {:item, 3}} = LootBags.dye_bag(83_632)
      # a sack with a hat and a dye is not a dye box; a loot bag of gear is not either
      assert LootBags.dye_bag(91_341) == nil
      assert LootBags.dye_bag(80_875) == nil

      account_id = BezgelorDb.Characters.get_character(cid).account_id
      give(cid, 84_620)
      assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, 84_620), rand: fn -> 0.0 end)
      assert count(cid, 84_620) == 0
      assert [entry] = Unlocks.list(account_id)
      assert {:ok, %{unlockObject: ramp}} = BezgelorData.Store.get_generic_unlock_entry(entry)
      assert ramp in ramps
      assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerGenericUnlockAccount{entry_id: ^entry}, &1))
      # #2443: the new dye is named, as the client shows nothing of it
      assert said?(packets, "You learned the dye #{Unlocks.dye_name(entry)}.")

      # The owner's call (2026-12-09): the roll may land on a dye the account knows; the crate is then used up and
      # the player is told, also with every dye known.
      give(cid, 84_620)
      assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, 84_620), rand: fn -> 0.0 end)
      assert count(cid, 84_620) == 0
      assert Unlocks.list(account_id) == [entry]
      assert said?(packets, "You already know the dye #{Unlocks.dye_name(entry)}.")
      Unlocks.unlock_all(account_id)
      give(cid, 84_620)
      assert {:ok, _, []} = Salvage.salvage(c, guid(cid, 84_620))
      assert count(cid, 84_620) == 0
    end

    # #3137: a dye crate was used up and the bags showed nothing: the dye was learned on the spot, or, when the
    # account knew it, there was none. The client's own text of the Duffel Bag of Distinguished Dyes is "Contains a
    # tradeable dye": the crate gives the dye as an item. The roll stays the owner's call of 2026-12-09, like
    # creature loot: it may land on a dye the account knows, which can then be passed on.
    test "every dye crate gives one tradeable dye item, known or not", %{c: c, cid: cid} do
      account_id = BezgelorDb.Characters.get_character(cid).account_id

      # Trunk of Tarnished Tints, Case of Coordinated Colors, Duffel Bag of Distinguished Dyes, Pouch of Pristine
      # Pigments, each in its ids; Madame Fay's Dyebag, Common Dye Bag, Madame Fay's Dye Bag, Lopp Dye Bag, Shade's
      # Eve Devilish Dye Pack
      crates =
        [37_107, 73_722, 37_106, 73_721, 37_097, 73_719, 73_720, 37_108, 73_717, 73_718] ++
          [81_223, 83_632, 84_627, 85_264, 84_766]

      for known? <- [false, true], crate <- crates do
        if known?, do: Unlocks.unlock_all(account_id)
        known = Unlocks.list(account_id)
        give(cid, crate)

        assert {:ok, packets, [{dye, 1}]} =
                 Salvage.salvage(c, guid(cid, crate), rand: fn -> 0.5 end),
               "crate #{crate}"

        assert count(cid, crate) == 0
        assert count(cid, dye) == 1, "crate #{crate} left dye #{dye} in the bags"
        assert %{type_id: 332} = row(dye)
        refute BezgelorWorld.Trade.Rules.soulbound?(dye)
        assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerItemAdd{}, &1))
        assert Unlocks.list(account_id) == known, "the crate teaches nothing by itself"

        {:ok, _} =
          cid |> Inventory.load() |> Inventory.remove_count(dye, 1, :admin) |> Inventory.commit()
      end
    end

    # #2989: a cheap Trunk of Tarnished Tints gave the same dyes as a Pouch of Pristine Pigments. The Expedition
    # Supplies of quality 3, 4 and 5 are recorded with dyes of quality 2, 2 to 3 and 2 to 4: a box holds the dyes
    # below its own quality. The texts of the dye bags of quality 3 agree ("a rather common dye", "a random Common
    # Dye!").
    test "a dye crate holds the dyes of a lower quality than its own", %{c: c, cid: cid} do
      quality = &row(&1).quality_id

      for {box, best} <- [{55_396, 2}, {55_397, 3}, {55_398, 4}] do
        dyes =
          for {id, _} <- BezgelorData.Store.decor_chest(box).contents,
              row(id).type_id == 332,
              do: quality.(id)

        assert quality.(box) == best + 1

        assert dyes |> Enum.uniq() |> Enum.sort() == Enum.to_list(2..best),
               "recorded dyes of box #{box}"
      end

      # Trunk of Tarnished Tints, Common Dye Bag, Madame Fay's and the Lopp Dye Bag; Case of Coordinated Colors;
      # Duffel Bag of Distinguished Dyes; Pouch of Pristine Pigments
      for {crates, best} <- [
            {[37_107, 73_722, 83_632, 84_627, 85_264], 2},
            {[37_106, 73_721], 3},
            {[37_097, 73_719, 73_720], 4},
            {[37_108, 73_717, 73_718], 5}
          ],
          crate <- crates do
        assert %{dye: {:item, crate_quality}} = LootBags.dye_bag(crate)
        dyes = crate_quality |> Unlocks.crate_dyes() |> Map.values()

        assert dyes |> Enum.map(quality) |> Enum.uniq() |> Enum.sort() == Enum.to_list(2..best),
               "crate #{crate}"

        for roll <- [0.0, 0.25, 0.5, 0.75, 0.999] do
          give(cid, crate)
          assert {:ok, _, [{dye, 1}]} = Salvage.salvage(c, guid(cid, crate), rand: fn -> roll end)
          assert dye in dyes, "crate #{crate} gave dye #{dye}"

          {:ok, _} =
            cid
            |> Inventory.load()
            |> Inventory.remove_count(dye, 1, :admin)
            |> Inventory.commit()
        end
      end
    end

    test "a dye crate opened with full bags is kept", %{c: c, cid: cid} do
      give(cid, 37_108, 2)
      for _ <- 1..15, do: give(cid, 1)
      assert {:error, :item_inventory_full} = Salvage.salvage(c, guid(cid, 37_108))
      assert count(cid, 37_108) == 2
    end

    test "a second opening of the same dye crate gives nothing, a stack gives one dye for each crate", %{c: c, cid: cid} do
      dyes = fn -> Enum.count(Inventory.items(Inventory.load(cid)), &(row(&1.item_id).type_id == 332)) end

      give(cid, 37_107)
      only = guid(cid, 37_107)
      assert {:ok, _, [{_, 1}]} = Salvage.salvage(c, only, rand: fn -> 0.0 end)
      assert {:error, :no_item} = Salvage.salvage(c, only, rand: fn -> 0.0 end)
      assert {count(cid, 37_107), dyes.()} == {0, 1}

      give(cid, 37_107, 2)
      stack = guid(cid, 37_107)
      assert {:ok, _, [{dye, 1}]} = Salvage.salvage(c, stack, rand: fn -> 0.999 end)
      assert {count(cid, 37_107), count(cid, dye)} == {1, 1}
    end

    # #2989: the crates gave the dyes of the store too. A crate's dyes are those the client has both as a bound and
    # as a tradeable item, without the store's. The archived pages of the Expedition Supplies (decor_chests.json)
    # record 135 dyes that came out of a box: every one of them is such a dye.
    test "a crate's dyes are the tradeable ones, none of the store's, and hold every dye a box is known to have given" do
      dyes = Unlocks.crate_dyes()
      items = Map.values(dyes)
      assert length(items) > 100
      assert length(Enum.uniq(items)) == length(items)

      sold =
        for a <- BezgelorData.Store.list(:account_items),
            a.item2Id != 0,
            into: MapSet.new(),
            do: a.item2Id

      assert Enum.filter(items, &MapSet.member?(sold, &1)) == []
      # Sunset, Chrome, Lava and Black Beetle: the Protostar Premium Dye collection
      for dye <- [74_717, 74_718, 74_719, 74_721], do: refute(dye in items, "store dye #{dye}")

      for {entry, item} <- dyes do
        assert {:ok, %{genericUnlockEntryId00: ^entry}} =
                 item
                 |> BezgelorData.Store.item_generic_unlock_set()
                 |> BezgelorData.Store.get_generic_unlock_set()
      end

      recorded =
        for box <- [55_396, 55_397, 55_398],
            {id, _} <- BezgelorData.Store.decor_chest(box).contents,
            row(id).type_id == 332,
            uniq: true,
            do: id

      assert length(recorded) == 135
      assert recorded -- items == []
    end

    defp said?(packets, text) do
      Enum.any?(packets, fn
        %BezgelorProtocol.Packets.World.Chat.ServerChat{} = chat -> inspect(chat, limit: :infinity) =~ text
        _ -> false
      end)
    end

    # Report 1331: a Protostar dye collection gave 2 Iron Chunks "instead of 5 dyes". The owner's call (2026-12-14,
    # option B on the issue): a dye collection ("Right-click to unlock instructions for dyeing one of five colors.")
    # rolls one learnable dye of its quality. Its quality picks the DyeColorRamp price step: average 0.35, good
    # 0.55, excellent 0.75, superb 1.0.
    test "a dye collection rolls one dye of its quality", %{c: c, cid: cid} do
      account_id = BezgelorDb.Characters.get_character(cid).account_id
      cost_of = fn entry ->
        {:ok, %{unlockObject: ramp}} = BezgelorData.Store.get_generic_unlock_entry(entry)
        {:ok, %{costMultiplier: cost}} = BezgelorData.Store.get_dye_color_ramp(ramp)
        cost
      end

      # 33856 Protostar Promotional Collection (average), 30413 Stonebreaker (good), 30403 Antevian (excellent),
      # 29666 Abraxas (superb)
      for {box, cost} <- [{33_856, 0.35}, {30_413, 0.55}, {30_403, 0.75}, {29_666, 1.0}] do
        assert %{dye: {:cost, ^cost}} = LootBags.dye_collection(box), "collection #{box}"
        pool = Unlocks.learnable_entry_ids(cost)
        assert length(pool) >= 5, "collection #{box} has at least five dyes to give"
        assert Enum.all?(pool, &(cost_of.(&1) == cost))

        before = Unlocks.list(account_id)
        give(cid, box)
        assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, box), rand: fn -> 0.5 end), "collection #{box}"
        assert count(cid, box) == 0
        assert [entry] = Unlocks.list(account_id) -- before
        assert cost_of.(entry) == cost, "collection #{box} gave a dye of its quality"
        assert Enum.any?(packets, &match?(%BezgelorProtocol.Packets.World.ServerGenericUnlockAccount{entry_id: ^entry}, &1))
      end

      assert SupplySatchel.load(cid) == %{}
      # The Damaged Protostar Dye Collection is the quest's salvage item, not a collection to roll
      assert LootBags.dye_collection(34_057) == nil
    end

    test "the dye roll is weighted by rarity: a cheap ramp is likelier than a full-price one" do
      weights = for id <- Unlocks.learnable_entry_ids(), do: {id, Unlocks.dye_weight(id)}
      assert Enum.all?(weights, fn {_, w} -> w > 0 end)
      assert weights |> Enum.map(&elem(&1, 1)) |> Enum.uniq() |> length() > 1
      cheap = weights |> Enum.max_by(&elem(&1, 1)) |> elem(1)
      dear = weights |> Enum.min_by(&elem(&1, 1)) |> elem(1)
      assert cheap > dear

      pool = Enum.map(weights, &elem(&1, 0))
      picks = for n <- 0..99, do: LootBags.roll_dye(pool, fn -> n / 100 end)
      assert Enum.all?(picks, &(&1 in pool))
      assert length(Enum.uniq(picks)) > 1
    end

    # The token sacks hold service tokens, the account currency (AccountCurrencyType 9, "Service Token"),
    # not materials. The amounts are designed (the owner's call): 30 and 140, the client's own small and
    # moderate service-token bundles (AccountItem rows with 30 and 140 tokens).
    test "a service token sack opens into service tokens on the account, not materials", %{c: c, cid: cid} do
      account_id = BezgelorDb.Characters.get_character(cid).account_id
      before = Currencies.balances(account_id)[9] || 0

      give(cid, 84_946)
      assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, 84_946))
      assert count(cid, 84_946) == 0
      assert Currencies.balances(account_id)[9] == before + 30
      assert SupplySatchel.load(cid) == %{}
      assert Enum.any?(packets, &match?(%ServerAccountCurrencyGrant{}, &1))

      give(cid, 84_949)
      assert {:ok, _, []} = Salvage.salvage(c, guid(cid, 84_949))
      assert Currencies.balances(account_id)[9] == before + 30 + 140
    end

    # The Daily Rewards' OmniBits bags (Packet 84948 "a moderate sum", Satchel 84947 "a goodly amount", Bag 84623
    # "a random amount") were refused, so the daily reward could not be used (reports 1514, 1800). OmniBits are the
    # account currency 6. The amounts are designed (the owner's call).
    test "the OmniBits bags open into OmniBits on the account", %{c: c, cid: cid} do
      account_id = BezgelorDb.Characters.get_character(cid).account_id
      before = Currencies.balances(account_id)[6] || 0

      for {bag, amount} <- [{84_948, 25}, {84_947, 50}, {84_623, 20}] do
        give(cid, bag)
        assert {:ok, packets, []} = Salvage.salvage(c, guid(cid, bag)), "bag #{bag}"
        assert count(cid, bag) == 0
        assert Enum.any?(packets, &match?(%ServerAccountCurrencyGrant{}, &1))
        assert (Currencies.balances(account_id)[6] || 0) >= before + amount
      end

      assert Currencies.balances(account_id)[6] == before + 25 + 50 + 20

      assert SupplySatchel.load(cid) == %{}
    end

    test "a quest's salvage item gives the items the quest collects (9048: Unusable Crafting Prototype)", %{c: c, cid: cid} do
      # Reports 129 and 149: the ordinary roll gave ore, so quests 9035/9044/9048/9049 never progressed
      assert BezgelorWorld.Crafting.QuestSalvage.contents(32_895) == [{32_896, 1}, {32_897, 1}]
      give(cid, 32_895)
      assert {:ok, _packets, yield} = Salvage.salvage(c, guid(cid, 32_895))
      assert yield == [{32_896, 1}, {32_897, 1}]
      assert count(cid, 32_895) == 0
      assert total(cid, 32_896) == 1
      assert total(cid, 32_897) == 1
    end

    test "a quest's salvage item named in its text gives the items the quest collects (9083: Damaged Protostar Dye Collection)",
         %{c: c, cid: cid} do
      # Report 1331: the Damaged Protostar Dye Collection gave Iron Chunks. Chromatic Magnificence (9083 in Thayd,
      # 9102 in Illium) says "recover the $(item=34057) ..., salvage it to obtain $(item=34058)" and collects 34058.
      # The quest does not push 34057 (it is picked up), so the quest's text names it.
      assert BezgelorWorld.Crafting.QuestSalvage.contents(34_057) == [{34_058, 1}]
      give(cid, 34_057)
      assert {:ok, _packets, [{34_058, 1}]} = Salvage.salvage(c, guid(cid, 34_057))
      assert count(cid, 34_057) == 0
      assert total(cid, 34_058) == 1
    end

    test "only an exception item that a quest pushes or tells the player to salvage is a quest salvage" do
      all = BezgelorWorld.Crafting.QuestSalvage.all()
      assert Map.keys(all) |> Enum.sort() == [32_895, 34_057]
      assert BezgelorWorld.Crafting.QuestSalvage.contents(@sword) == nil
      # The Protostar Promotional Collection (the quest's reward, "one of five colors") names no dyes: not a quest salvage
      assert BezgelorWorld.Crafting.QuestSalvage.contents(33_856) == nil
    end

    test "conservation: the items that leave and arrive are exactly the item and the rolled yield", %{c: c, cid: cid} do
      before = for id <- [@light, @medium, @heavy, @sword, @support, @decor], into: %{}, do: {id, 0}

      Enum.reduce(1..24, before, fn i, _acc ->
        item = Enum.at([@light, @medium, @heavy, @sword, @support, @decor], rem(i, 6))
        rand_values = [rem(i * 37, 100) / 100, rem(i * 53, 100) / 100, rem(i * 11, 100) / 100, rem(i * 29, 100) / 100]
        expected = Salvage.roll(info(item), seq(rand_values))

        give(cid, item)
        held = for {m, _} <- expected, into: %{}, do: {m, total(cid, m)}
        items_before = count(cid, item)

        assert {:ok, _, ^expected} = Salvage.salvage(c, guid(cid, item), rand: seq(rand_values))
        assert count(cid, item) == items_before - 1

        for {m, n} <- expected, do: assert(total(cid, m) == held[m] + n)
        # nothing else appeared
        before
      end)
    end
  end
end
