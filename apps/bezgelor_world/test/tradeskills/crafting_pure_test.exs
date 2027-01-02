defmodule BezgelorWorld.Crafting.PureTest do
  @moduledoc "The pure crafting rules: grid results, hot/cold, discovery points, material plans (with a conservation property), harvest yields."
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorWorld.Crafting.{Grid, Materials}
  alias BezgelorWorld.Harvest.Yields
  alias BezgelorWorld.Zone.Harvest

  describe "grid" do
    test "an additive moves the cursor by its vector (radius 0: exactly)" do
      assert {1.0, 2.0} = Grid.apply_additive({0.0, 0.0}, %{vectorX: 1.0, vectorY: 2.0, radius: 0.0}, fn -> 0.5 end)
    end

    test "an additive lands within its radius of the estimate" do
      for _ <- 1..200 do
        {x, y} = Grid.apply_additive({1.0, 1.0}, %{vectorX: 0.0, vectorY: 0.75, radius: 0.25})
        assert Grid.distance({x, y}, {1.0, 1.75}) <= 0.25 + 1.0e-9
      end
    end

    test "the first child in table order whose circle holds the cursor wins" do
      a = %{id: 10, radius: 1.0, flags: 0}
      b = %{id: 11, radius: 1.0, flags: 2}
      centres = %{10 => {2.0, 0.0}, 11 => {2.5, 0.0}}
      centre = &Map.get(centres, &1.id)

      assert {:known, %{id: 10}} = Grid.result({2.4, 0.0}, [b, a], fn _ -> true end, centre)
      # An undiscovered discoverable child is found
      assert {:discovered, %{id: 11}} = Grid.result({3.2, 0.0}, [a, b], &(&1.id == 10), centre)
      # An unknown, non-discoverable child is never hit
      assert :miss = Grid.result({2.0, 0.0}, [a], fn _ -> false end, centre)
      assert :miss = Grid.result({-5.0, 0.0}, [a, b], fn _ -> true end, centre)
      # A discoverable child without a coordinate can't be hit
      assert :miss = Grid.result({2.5, 0.0}, [b], fn _ -> false end, fn _ -> nil end)
    end

    test "hot and cold towards the nearest undiscovered child" do
      child = %{id: 1, radius: 0.5}
      assert {2, 3} = Grid.hot_cold({0.0, 0.0}, [{child, {1.0, 0.0}}])
      assert {1, 1} = Grid.hot_cold({0.0, 0.0}, [{child, {0.0, 2.5}}])
      assert {0, 7} = Grid.hot_cold({0.0, 0.0}, [{child, {-6.0, 0.0}}])
      assert {0, 0} = Grid.hot_cold({0.0, 0.0}, [])
    end

    test "directions: N 1 ... NW 8, north is +Y" do
      o = {0.0, 0.0}
      assert [1, 2, 3, 4, 5, 6, 7, 8] ==
               Enum.map([{0, 1}, {1, 1}, {1, 0}, {1, -1}, {0, -1}, {-1, -1}, {-1, 0}, {-1, 1}], &Grid.direction(o, &1))

      assert Grid.direction(o, o) == 0
    end

    property "a discovery point lies in its band and sector" do
      check all inner <- float(min: 0.5, max: 5.0),
                width <- float(min: 0.0, max: 2.0),
                angle <- member_of([0.0, 45.0, 90.0, 135.0, 180.0, 270.0]) do
        child = %{vectorX: inner, vectorY: inner + width, discoverableAngle: angle}
        {x, y} = Grid.discovery_point(child)
        d = Grid.distance({x, y}, {0.0, 0.0})
        assert d >= inner - 0.01 and d <= inner + width + 0.01
        bearing = :math.atan2(y, x) * 180 / :math.pi()
        diff = abs(rem(trunc(bearing - angle + 540), 360) - 180)
        assert diff <= 23
      end
    end

    test "real data: cooking 1098's variant 1099 is discoverable with a band" do
      [child | _] = Enum.filter(Data.variants(1098), &(&1.id == 1099))
      assert Data.discoverable?(child)
      {x, y} = Grid.discovery_point(child)
      assert Grid.distance({x, y}, {0.0, 0.0}) <= 3.25 + 0.01
    end
  end

  describe "materials" do
    test "satchel first, then bags; exact amounts" do
      material_of = fn 100 -> 7; _ -> nil end
      assert {:ok, %{satchel: %{7 => 3}, bags: %{100 => 2, 200 => 1}}} =
               Materials.plan([{100, 5}, {200, 1}], %{100 => 9, 200 => 1}, %{7 => 3}, material_of)

      assert {:error, {:missing, 200, 1}} = Materials.plan([{200, 2}], %{200 => 1}, %{}, material_of)
      assert Materials.needs([{100, 2}, {200, 1}, {100, 1}], 3) == [{100, 9}, {200, 3}]
      assert Materials.craftable([{100, 2}], %{100 => 3}, %{7 => 2}, material_of) == 2
    end

    test "the plan over three places: satchel first, then bags, bank last" do
      material_of = fn
        100 -> 7
        _ -> nil
      end

      assert {:ok, %{satchel: %{7 => 3}, bags: %{100 => 4, 200 => 1}, bank: %{200 => 1}}} =
               Materials.plan(
                 [{100, 7}, {200, 2}],
                 %{100 => 9, 200 => 1},
                 %{7 => 3},
                 material_of,
                 %{100 => 2, 200 => 1}
               )

      assert {:ok, %{satchel: %{}, bags: %{}, bank: %{100 => 5}}} =
               Materials.plan([{100, 5}], %{}, %{}, material_of, %{100 => 5})

      assert {:error, {:missing, 100, 1}} =
               Materials.plan([{100, 5}], %{100 => 1}, %{7 => 3}, material_of, %{100 => 0})

      assert Materials.taken(%{satchel: %{7 => 1}, bags: %{100 => 1}, bank: %{100 => 1}}, fn 7 ->
               100
             end) == %{100 => 3}
    end

    property "conservation: a plan takes exactly what the recipe needs" do
      check all recipe <- list_of(tuple({integer(1..6), integer(1..5)}), min_length: 1, max_length: 5),
                count <- integer(1..10),
                bag_counts <- list_of(integer(0..80), length: 6),
                satchel_counts <- list_of(integer(0..80), length: 3),
                bank_counts <- list_of(integer(0..80), length: 6) do
        bank_stock = bank_counts |> Enum.with_index(1) |> Map.new(fn {n, i} -> {i, n} end)
        bag_stock = bag_counts |> Enum.with_index(1) |> Map.new(fn {n, i} -> {i, n} end)
        satchel_stock = satchel_counts |> Enum.with_index(1) |> Map.new(fn {n, i} -> {i, n} end)
        material_of = fn item -> if item <= 3, do: item, else: nil end
        needs = Materials.needs(recipe, count)

        have = fn item ->
          Map.get(bag_stock, item, 0) + Map.get(bank_stock, item, 0) +
            if(material_of.(item), do: Map.get(satchel_stock, item, 0), else: 0)
        end

        short = for {item, n} <- needs, have.(item) < n, do: {item, n - have.(item)}

        case Materials.plan(needs, bag_stock, satchel_stock, material_of, bank_stock) do
          {:ok, plan} ->
            assert short == []
            taken = Materials.taken(plan, & &1)
            assert taken == Map.new(needs)
            # never more than the stock
            for {m, n} <- plan.satchel, do: assert(n <= Map.get(satchel_stock, m, 0))
            for {i, n} <- plan.bags, do: assert(n <= Map.get(bag_stock, i, 0))
            for {i, n} <- plan.bank, do: assert(n <= Map.get(bank_stock, i, 0))
            # the bank only when satchel and bags hold no more
            for {i, _} <- plan.bank,
                do: assert(Map.get(plan.bags, i, 0) == Map.get(bag_stock, i, 0))

          {:error, {:missing, item, n}} ->
            assert hd(short) == {item, n}
        end
      end
    end
  end

  describe "harvest yields" do
    test "mining tier 1 gives iron chunks, sometimes a crystal or a gem" do
      node = Data.harvest_node(18_563)
      [primary | _] = Yields.roll(node, fn -> 0.0 end)
      assert %{item_id: 81_821, count: 2, source: :harvest} = primary
      assert [%{item_id: 81_821}, %{item_id: 81_822}, %{item_id: 81_823}] = Yields.roll(node, fn -> 0.01 end)
      assert [%{item_id: 81_821, count: 4}] = Yields.roll(node, fn -> 0.99 end)
    end

    test "an ore or relic node gives as many chunks as its health has steps, up to one more" do
      # Iron Node: steps of 770 (1,540 / 2,310 / 3,080); Standard Relic Node: 616 (up to 3,080, 5 steps).
      count = fn creature_id, max_health, r ->
        node = creature_id |> Data.harvest_node() |> Map.put(:max_health, max_health)
        hd(Yields.roll(node, fn -> r end)).count
      end

      assert {count.(18_563, 1_540, 0.0), count.(18_563, 1_540, 0.99)} == {2, 2}
      assert {count.(18_563, 2_310, 0.0), count.(18_563, 2_310, 0.99)} == {3, 4}
      assert {count.(18_563, 3_080, 0.0), count.(18_563, 3_080, 0.99)} == {4, 5}
      assert {count.(26_369, 3_080, 0.0), count.(26_369, 3_080, 0.99)} == {5, 5}
      # A health that is no such multiple keeps the general 2-4.
      assert {count.(18_563, 2_000, 0.0), count.(18_563, 2_000, 0.99)} == {2, 4}
    end

    test "relic hunter, survivalist and farming nodes" do
      assert %{item_id: 14_781} = hd(Yields.roll(Data.harvest_node(26_369)))
      assert %{item_id: 14_700} = hd(Yields.roll(Data.harvest_node(24_861)))
      assert %{item_id: 12_816} = hd(Yields.roll(Data.harvest_node(20_528)))
      assert [%{item_id: 12_816, count: c}] = Yields.roll(Data.harvest_node(26_130), fn -> 0.0 end)
      assert c == 3
    end

    test "the Fallen Trees give nothing and need no tradeskill" do
      node = Data.harvest_node(30_796)
      assert Yields.roll(node) == []
      assert Harvest.can_harvest?(node, %{level: 6}, %{})
    end

    # Titanium's prerequisite 35190 is (19, 4, tier row 21) AND (1, 4, 15): comparison
    # 4 is "at least" in the client's evaluator (semantic registry), so level 15.
    test "prerequisites: Mining tier 1 for iron, tier 2 and level 15 or more for titanium" do
      iron = Data.harvest_node(18_563)
      titanium = Data.harvest_node(20_408)
      refute Harvest.can_harvest?(iron, %{level: 20}, %{})
      assert Harvest.can_harvest?(iron, %{level: 3}, %{13 => 1})
      refute Harvest.can_harvest?(titanium, %{level: 20}, %{13 => 1})
      refute Harvest.can_harvest?(titanium, %{level: 14}, %{13 => 2})
      assert Harvest.can_harvest?(titanium, %{level: 15}, %{13 => 2})
    end
  end
end
