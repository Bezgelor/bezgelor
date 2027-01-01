defmodule BezgelorWorld.Crafting.CircuitTest do
  @moduledoc """
  The circuit-board rules, pure: the client's arithmetic (GameFormula 1229,
  1246, 1247, 1253) on real items (Novice's Training Brand 81281, one socket,
  budget 1.0; Apprentice's Prototype Mortar 81411, two sockets, 0.5 each),
  and properties of the evaluation.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorWorld.Crafting.Circuit
  alias BezgelorWorld.Tradeskills.Modifiers

  @weaponsmith 1
  # Properties: 34 Rating_CritChanceIncrease (Fire), 32 Rating_AvoidReduce (Air),
  # 56 RatingIntensity (Logic), 5 BaseFocusPool (Life)
  @crit 34
  @avoid 32
  @intensity 56
  @fire 4
  @air 1
  @logic 5

  defp brand, do: Circuit.item(81_281)
  defp mortar, do: Circuit.item(81_411)

  defp spec(info, attrs) do
    Map.merge(
      %{info: info, mods: [], tradeskill_id: @weaponsmith, groups: [], props: [], charges: [], apsp: 0, core_quality: 4, universal?: false},
      Map.new(attrs)
    )
  end

  describe "the items" do
    test "a socketed item is a circuit item; ordinary gear and others are not" do
      assert %{item_id: 81_281, type_id: 51, support_cap: 0.5} = brand()
      assert Circuit.item(14_426) == nil
      assert Circuit.item(0) == nil
    end

    test "slots with their budget shares" do
      assert [%{index: 0, type: 4, data: 63, ratio: 1.0}] = Circuit.slots(brand())
      assert [%{ratio: 0.5}, %{ratio: 0.5}] = Circuit.slots(mortar())
      assert length(Circuit.sockets(Circuit.slots(mortar()))) == 2
    end

    test "craftable properties are the ten the client offers" do
      assert Enum.sort(Circuit.craftable_properties()) == [5, 29, @avoid, 33, @crit, 37, 47, @intensity, 57, 58]
      # Focus Recovery (6) and Armor (42) have a crafting group, but no craftable flag.
      for p <- [0, 1, 6, 42, 99_999], do: refute(Circuit.craftable_property?(p), "property #{p}")
    end

    test "a property matches the socket's group only through its flags and mask" do
      assert Circuit.property_in_group?(@crit, @fire)
      refute Circuit.property_in_group?(@crit, @air)
      # fusion accepts every group
      assert Circuit.property_in_group?(@crit, 7)
      assert Circuit.property_in_group?(@intensity, @logic)
      # RatingFocusRecovery (6) is an Air property without the craftable flag: the client counts it as a mismatch
      refute Circuit.property_in_group?(6, @air)
    end

    test "power cores are Item2Type 206, 390 and 527" do
      assert Circuit.power_core?(13_940)
      assert Circuit.power_core?(82_641)
      refute Circuit.power_core?(14_426)
      assert {3, 12} = Circuit.core_stats(13_940)
      assert {4, 22} = Circuit.core_stats(13_943)
    end
  end

  describe "settings (client values at a fresh character)" do
    test "defaults: charge steps of 32 up to 128 (4 steps), mismatch 25%, failure cap 30%" do
      s = Circuit.settings(brand(), [], @weaponsmith)
      assert %{charge_increment: 32, charge_cap: 128, charge_max_steps: 4, apsp_max: 1, apsp_granularity: 0} = s
      assert_in_delta s.mismatch_penalty, 0.25, 1.0e-9
      assert_in_delta s.fail_cap, 0.3, 1.0e-9
    end

    test "talents: precision halves the step, range widens the cap, the penalty and failure change" do
      # Weaponsmith 306 (more precise charge), 309 (range +1), 303 (penalty -5%), 304 (failure -10%), 307 (cap +12), 308 (more AP/SP options)
      mods = Modifiers.entries([306, 309, 303, 304, 307, 308])
      s = Circuit.settings(brand(), mods, @weaponsmith)
      assert s.charge_increment == 16
      assert s.charge_cap == 160
      assert s.charge_max_steps == 10
      assert_in_delta s.mismatch_penalty, 0.20, 1.0e-9
      # min(0.8, 0.3 + 0.12) x (1 - 0.10)
      assert_in_delta s.fail_cap, 0.42 * 0.9, 1.0e-9
      assert s.apsp_max == 2
    end

    test "the mismatch penalty never falls below 5%" do
      mods = Modifiers.entries([303]) ++ Modifiers.entries([303]) ++ Modifiers.entries([303, 303, 303, 303])
      assert_in_delta Circuit.settings(brand(), mods, @weaponsmith).mismatch_penalty, 0.05, 1.0e-9
    end

    test "charge multipliers: 1 + steps x increment / 512, at least 1/512" do
      s = Circuit.settings(brand(), [], @weaponsmith)
      assert Circuit.charge_multiplier(0, s) == 1.0
      assert_in_delta Circuit.charge_multiplier(1, s), 1.0625, 1.0e-9
      assert_in_delta Circuit.charge_multiplier(-4, s), 0.75, 1.0e-9
      # beyond the cap it saturates
      assert_in_delta Circuit.charge_multiplier(40, s), 1.25, 1.0e-9
      assert Circuit.charge_multiplier(-1000, s) >= 1 / 512
    end

    test "a power core's quality lowers the failure chance by 5% a step from good" do
      assert Circuit.core_factor(2) == 1.0
      assert_in_delta Circuit.core_factor(3), 0.95, 1.0e-9
      assert_in_delta Circuit.core_factor(4), 0.90, 1.0e-9
      assert_in_delta Circuit.core_factor(5), 0.85, 1.0e-9
    end
  end

  describe "evaluate" do
    test "a matching property with no charge is free and valid" do
      assert {:ok, r} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [0]))
      assert r.fail_chance == 0.0
      assert_in_delta r.crafted, 1.0, 1.0e-9
      assert r.mismatches == [false]
      # apsp delta 0 = all Assault: (2 x 0 - 1) x 0.5
      assert_in_delta r.support, -0.5, 1.0e-9
    end

    test "a small overcharge stays under the free ratio of 1.1" do
      assert {:ok, %{fail_chance: +0.0, crafted: c}} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [1]))
      assert_in_delta c, 1.0625, 1.0e-9
    end

    test "a large overcharge exceeds the failure cap and is refused" do
      assert {:error, :over_cap} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [4]))
    end

    test "a mismatch costs the penalty; paying with a negative charge makes it valid again" do
      # Air socket, crit (Fire) property: 1.25 x 1.0 = too much; at -4 steps 0.75 x 1.25
      assert {:error, :over_cap} = Circuit.evaluate(spec(brand(), groups: [@air], props: [@crit], charges: [0]))
      assert {:ok, r} = Circuit.evaluate(spec(brand(), groups: [@air], props: [@crit], charges: [-4]))
      assert r.mismatches == [true]
      assert_in_delta r.crafted, 0.75 * 1.25, 1.0e-9
    end

    test "talents raise the cap so a risky craft is possible, with a failure chance" do
      # +12 to the cap (307 twice is not possible; use 307 and 361-style type 2 rows): cap 0.42; type 8 -10% on the chance
      mods = Modifiers.entries([307, 304])
      spec = spec(brand(), groups: [@air], props: [@crit], charges: [-1], mods: mods)
      # crafted = 0.9688 x 1.25 = 1.2109 -> raw (0.2109 x 5 x 0.9 x 0.9) = 0.854 > cap 0.378
      assert {:error, :over_cap} = Circuit.evaluate(spec)

      # Two sockets share the penalty: 0.5 + 0.5 x 1.25 = 1.125 at no charge (chance 0.53 > cap 0.42)
      two = spec(mortar(), groups: [@fire, @fire], props: [@crit, @avoid], charges: [0, 0], mods: Modifiers.entries([307]), core_quality: 5)
      assert {:error, :over_cap} = Circuit.evaluate(two)
      three = spec(mortar(), groups: [@fire, @fire], props: [@crit, @avoid], charges: [0, -2], mods: [])
      assert {:ok, %{fail_chance: +0.0}} = Circuit.evaluate(three)
    end

    test "bad choices are refused" do
      assert {:error, :bad_property} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [0], charges: [0]))
      assert {:error, :bad_property} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [99_999], charges: [0]))
      assert {:error, :bad_property} = Circuit.evaluate(spec(brand(), groups: [@air], props: [6], charges: [0]))
      assert {:error, :bad_property} = Circuit.evaluate(spec(mortar(), groups: [@fire, @fire], props: [@crit, @crit], charges: [0, 0]))
      assert {:error, :charge_range} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [5]))
      assert {:error, :charge_range} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [-5]))
      assert {:error, :apsp_range} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [0], apsp: 2))
      assert {:ok, %{support: s}} = Circuit.evaluate(spec(brand(), groups: [@fire], props: [@crit], charges: [0], apsp: 1))
      assert_in_delta s, 0.5, 1.0e-9
    end

    test "a universal schematic accepts no failure chance at all" do
      uni = spec(brand(), groups: [@air], props: [@crit], charges: [-4], universal?: true)
      assert {:ok, %{fail_chance: +0.0}} = Circuit.evaluate(uni)
      assert {:error, :over_cap} = Circuit.evaluate(%{uni | charges: [0]})
    end
  end

  describe "groups" do
    test "GlyphData: a low byte of 1, three bits per socket, and back" do
      assert Circuit.glyph_data([4, 0, 0, 0, 0]) == 1 + Bitwise.bsl(4, 8)
      assert Circuit.glyph_data([1, 2, 3, 4, 5]) == 1 + Bitwise.bsl(1, 8) + Bitwise.bsl(2, 11) + Bitwise.bsl(3, 14) + Bitwise.bsl(4, 17) + Bitwise.bsl(5, 20)
      assert Circuit.groups_from_glyph_data(Circuit.glyph_data([1, 2, 3, 4, 5])) == [1, 2, 3, 4, 5]
    end

    test "each socket gets one of its allowed groups; talents that remove groups are honoured" do
      info = mortar()
      # Armorer-style removal rows for the Weaponsmith: 310 removes Fire (4), 313 Water (2), 311 Earth (3), 314 Air (1)
      mods = Modifiers.entries([310, 313, 311, 314])

      for _ <- 1..60 do
        assert [g1, g2, 0, 0, 0] = Circuit.pick_groups(info, mods, @weaponsmith, &:rand.uniform/0)
        assert g1 in [5, 6, 7] or g1 == 0
        assert g2 in [5, 6, 7] or g2 == 0
        assert g1 in 5..6 and g2 in 5..6
      end

      # Without talents all six groups appear in time
      seen = for _ <- 1..400, g <- Circuit.pick_groups(info, [], @weaponsmith, &:rand.uniform/0) |> Enum.take(2), into: MapSet.new(), do: g
      assert MapSet.equal?(seen, MapSet.new(1..6))
    end

    test "removing every group leaves the item's own" do
      mods = Modifiers.entries([310, 313, 311, 314, 312, 315])
      assert [g | _] = Circuit.pick_groups(brand(), mods, @weaponsmith, fn -> 0.0 end)
      assert g in 1..6
    end
  end

  describe "the crafted item" do
    test "stat budgets: each socket gives its property its share times the charge multiplier" do
      {:ok, r} = Circuit.evaluate(spec(mortar(), groups: [@fire, @air], props: [@crit, @avoid], charges: [1, -2]))
      data = Circuit.crafted_data(spec(mortar(), groups: [@fire, @air], props: [@crit, @avoid], charges: [1, -2]), r, core: 13_940, level: 12)
      budgets = Circuit.stat_budgets(mortar(), data)
      assert_in_delta budgets[@crit], 0.5 * 1.0625, 1.0e-9
      assert_in_delta budgets[@avoid], 0.5 * 0.875, 1.0e-9
      assert %{"core" => 13_940, "level" => 12, "charges" => [1, -2, 0, 0, 0]} = data
    end

    test "the item message fields: properties plus one in bytes 0-4, apsp in byte 6, float multipliers, the core" do
      data = %{"props" => [34, 32, 0, 0, 0], "mults" => [1.0625, 0.875], "apsp" => 1, "apsp_max" => 2, "core" => 13_940}
      f = BezgelorProtocol.Packets.World.NetworkItem.circuit_fields(data)
      assert Bitwise.band(f.random_circuit_data, 0xFF) == 35
      assert Bitwise.band(Bitwise.bsr(f.random_circuit_data, 8), 0xFF) == 33
      assert Bitwise.band(Bitwise.bsr(f.random_circuit_data, 16), 0xFFFFFF) == 0
      assert Bitwise.band(Bitwise.bsr(f.random_circuit_data, 48), 0xFF) == round(255 / 2)
      floats = for <<m::float-little-32 <- for(b <- f.microchips, into: <<>>, do: <<b::little-32>>)>>, do: m
      assert floats == [1.0625, 0.875, 1.0, 1.0, 1.0]
      assert f.core_item_id == 13_940
      assert BezgelorProtocol.Packets.World.NetworkItem.circuit_fields(nil) == %{}
    end
  end

  describe "properties" do
    property "the failure chance is a probability and a valid craft never exceeds the cap" do
      check all steps <- list_of(integer(-6..6), length: 2),
                groups <- list_of(member_of([1, 2, 3, 4, 5, 6, 7]), length: 2),
                quality <- integer(0..7),
                talents <- list_of(member_of([303, 304, 306, 307, 309]), max_length: 5) do
        spec =
          spec(mortar(),
            groups: groups,
            props: [@crit, @avoid],
            charges: steps,
            core_quality: quality,
            mods: Modifiers.entries(talents)
          )

        case Circuit.evaluate(spec) do
          {:ok, r} ->
            assert r.fail_chance >= 0.0 and r.fail_chance <= 1.0
            assert r.fail_chance <= r.fail_cap + 1.0e-9
            assert r.crafted > 0

          {:error, reason} ->
            assert reason in [:over_cap, :charge_range]
        end
      end
    end

    property "charge multipliers grow with the steps and the stat budgets conserve the budget at zero charge" do
      s = Circuit.settings(mortar(), [], @weaponsmith)

      check all a <- integer(-4..4), b <- integer(-4..4) do
        assert (a <= b) == (Circuit.charge_multiplier(a, s) <= Circuit.charge_multiplier(b, s))
      end

      {:ok, r} = Circuit.evaluate(spec(mortar(), groups: [@fire, @air], props: [@crit, @avoid], charges: [0, 0]))
      data = Circuit.crafted_data(spec(mortar(), groups: [@fire, @air], props: [@crit, @avoid], charges: [0, 0]), r)
      assert_in_delta data |> then(&Circuit.stat_budgets(mortar(), &1)) |> Map.values() |> Enum.sum(), 1.0, 1.0e-9
    end

    property "a roll fails exactly when it is below the chance" do
      check all chance <- float(min: 0.0, max: 1.0), roll <- float(min: 0.0, max: 0.999) do
        assert Circuit.fails?(chance, fn -> roll end) == (chance > 0.0 and roll < chance)
      end
    end

    property "GlyphData round-trips five groups" do
      check all groups <- list_of(integer(0..7), length: 5) do
        assert Circuit.groups_from_glyph_data(Circuit.glyph_data(groups)) == groups
      end
    end
  end
end
