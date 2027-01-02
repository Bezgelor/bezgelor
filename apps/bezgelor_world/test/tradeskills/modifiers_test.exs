defmodule BezgelorWorld.Tradeskills.ModifiersTest do
  @moduledoc """
  Tradeskill bonuses, pure: the effects of real TradeskillBonus rows (cooking
  talents 151, 152, 162; Technologist 60; Architect 104; the circuit talents)
  and properties over every bonus row.
  """
  use ExUnit.Case, async: true
  use ExUnitProperties

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorWorld.Tradeskills.Modifiers

  @cooking 2
  @technologist 16
  @architect 17
  @weaponsmith 1

  # item ids standing for materials: 1 meat (208), 2 produce (221), 3 omni-plasm (202)
  defp type_of(1), do: 208
  defp type_of(2), do: 221
  defp type_of(3), do: 202
  defp type_of(_), do: 0

  defp entries(ids), do: Modifiers.entries(ids)
  defp all_ids, do: Enum.map(BezgelorData.Store.list(:tradeskill_bonuses), & &1.id)

  describe "reading the table" do
    test "a row has one entry per used effect slot, with its objects" do
      assert [%{type: 6, tradeskill_id: 2, item_type_id: 0, material_type_id: 208, value: 1.0}, %{type: 10, item_type_id: 285, value: 1.7}] =
               Data.bonus_entries(152)

      assert [] = Data.bonus_entries(153)
      assert [] = Data.bonus_entries(9_999_999)
    end

    test "bonus ids: picked talents of active tradeskills, plus achievement grants" do
      ts = [
        %{tradeskill_id: 2, active: true, talents: [162, 0, 151]},
        %{tradeskill_id: 1, active: false, talents: [359]}
      ]

      assert Modifiers.bonus_ids(ts) == [162, 151]
      # bonus 283 (Technologist extra catalyst) is granted by achievement 1470
      assert 283 in Modifiers.bonus_ids(ts, [1470])
      assert Modifiers.bonus_ids(ts, [999_999_999]) == [162, 151]
    end

    test "a talent picked in two tiers counts twice, a granted bonus once" do
      # Weaponsmith 304 (failure chance -10%) is a talent of the 12, 21 and 30 point tiers
      ts = [%{tradeskill_id: @weaponsmith, active: true, talents: [0, 0, 0, 304, 0, 0, 304]}]
      assert Modifiers.bonus_ids(ts, [1470, 1470]) == [304, 304, 283]
      assert ts |> Modifiers.for_tradeskills() |> Modifiers.sum(8, @weaponsmith) == 20.0
    end

    test "the wire form keeps type, objects and values" do
      assert [%{type: 5, tradeskill_id: 14, item_type_id: 0, item_material_id: 0, coefficient: c, fixed_value: 0}] = Modifiers.wire(entries([217]) |> Enum.filter(&(&1.type == 5)))
      assert_in_delta c, 1.05, 1.0e-6
    end
  end

  describe "crafting effects" do
    test "experience: x1.05 for success (Outfitter 217), x1.08 for failure" do
      mods = entries([217, 216])
      assert_in_delta Modifiers.xp_multiplier(mods, 14, 0, :pass), 1.05, 1.0e-9
      assert_in_delta Modifiers.xp_multiplier(mods, 14, 0, :fail), 1.08, 1.0e-9
      # another tradeskill is unaffected
      assert Modifiers.xp_multiplier(mods, @weaponsmith, 0, :pass) == 1.0
      assert Modifiers.scale_xp(100, 1.05) == 105
      assert Modifiers.scale_xp(0, 1.5) == 0
    end

    test "experience for one output type only (Architect decor 107)" do
      mods = entries([107])
      assert_in_delta Modifiers.xp_multiplier(mods, @architect, 155, :pass), 1.15, 1.0e-9
      assert Modifiers.xp_multiplier(mods, @architect, 164, :pass) == 1.0
    end

    test "output multiplier: meat meals x1.7, everything x1.4 (Cooking 152, 162)" do
      mods = entries([152, 162])
      # meat meal: 1.7 x 1.4 = 2.38 -> 3 x 2.38 = 7.14 -> 7
      assert Modifiers.output_count(mods, @cooking, 285, 3) == 7
      # other meals only the 1.4
      assert Modifiers.output_count(mods, @cooking, 286, 3) == 4
      # never below the base
      assert Modifiers.output_count([], @cooking, 285, 3) == 3
      assert Modifiers.output_count(entries([162]), @weaponsmith, 285, 2) == 2
    end

    test "cheaper materials by type, down to none (Cooking 152: meat costs 1 less)" do
      mods = entries([152])
      assert [{1, 3}, {2, 2}] = Modifiers.reduce_materials([{1, 4}, {2, 2}], mods, @cooking, 285, &type_of/1)
      # one that is saved whole is not needed: the client's CraftItem skips it
      assert [{2, 2}] =
               Modifiers.reduce_materials([{1, 1}, {2, 2}], mods, @cooking, 285, &type_of/1)

      # the reduction names the material's type, not the output's
      assert [{1, 3}] = Modifiers.reduce_materials([{1, 4}], mods, @cooking, 286, &type_of/1)
      # another tradeskill: none
      assert [{1, 4}] = Modifiers.reduce_materials([{1, 4}], mods, @technologist, 285, &type_of/1)
    end

    test "a chance that a type costs nothing (Technologist 60: 15% omni-plasm for medishots)" do
      mods = entries([60])
      mats = [{1, 5}, {3, 2}]
      assert [3] = Modifiers.free_materials(mats, mods, @technologist, 328, &type_of/1, fn -> 0.1 end)
      assert [] = Modifiers.free_materials(mats, mods, @technologist, 328, &type_of/1, fn -> 0.2 end)
      # boosts (329) only 5%
      assert [] = Modifiers.free_materials(mats, mods, @technologist, 329, &type_of/1, fn -> 0.1 end)
      assert [3] = Modifiers.free_materials(mats, mods, @technologist, 329, &type_of/1, fn -> 0.04 end)
      # cooking 151: every material
      assert [1, 2] = Modifiers.free_materials([{1, 1}, {2, 1}], entries([151]), @cooking, 0, &type_of/1, fn -> 0.0 end)
    end
  end

  describe "grid effects" do
    test "axes follow the client's hit zones: east 1, north 2, west 3, south 4" do
      assert [1, 2, 3, 4, 0] == Enum.map([{0.75, 0.0}, {0.0, 0.75}, {-1.0, 0.0}, {0.0, -1.0}, {0.0, 0.0}], &Modifiers.axis/1)
      assert Modifiers.axis({0.8, 0.8}) == 1
      assert Modifiers.axis({-0.6, 0.7}) == 2
    end

    test "Cooking: Spicy (east, axis 1) ingredients 20% stronger and 10% more accurate (147)" do
      mods = entries([147])
      assert_in_delta Modifiers.additive_potency(mods, @cooking, 1), 1.2, 1.0e-9
      assert Modifiers.additive_potency(mods, @cooking, 2) == 1.0
      assert_in_delta Modifiers.additive_spread(mods, @cooking, 1), 0.9, 1.0e-9
      assert Modifiers.additive_spread(mods, @cooking, 3) == 1.0
    end

    test "cost multipliers below 1 never exceed 1 and apply to their axis" do
      mods = entries([146, 150])
      assert_in_delta Modifiers.additive_cost(mods, @cooking, 4), 0.9, 1.0e-9
      assert_in_delta Modifiers.additive_cost(mods, @cooking, 3), 0.9, 1.0e-9
      assert Modifiers.additive_cost(mods, @cooking, 1) == 1.0
      assert Modifiers.additive_cost([], @cooking, 1) == 1.0
    end

    test "target sizes: all x1.2 (Architect 105), discoverable x1.25 (Cooking 148), axis x1.1 (Architect 115)" do
      assert_in_delta Modifiers.target_radius(entries([105]), @architect, 0, false), 1.2, 1.0e-9
      assert_in_delta Modifiers.target_radius(entries([148]), @cooking, 0, true), 1.25, 1.0e-9
      assert Modifiers.target_radius(entries([148]), @cooking, 0, false) == 1.0
      mods = entries([115])
      assert_in_delta Modifiers.target_radius(mods, @architect, 3, false), 1.1, 1.0e-9
      assert Modifiers.target_radius(mods, @architect, 2, false) == 1.0
      # a spread bonus (value below 1) doesn't shrink targets
      assert Modifiers.target_radius(entries([147]), @cooking, 1, false) == 1.0
    end

    test "an extra additive slot (Cooking 158)" do
      assert Modifiers.extra_additives(entries([158]), @cooking) == 1
      assert Modifiers.extra_additives(entries([158]), @technologist) == 0
    end
  end

  describe "properties over every bonus row" do
    property "materials are reduced or not needed, never raised" do
      check all ids <- list_of(member_of(all_ids()), max_length: 12),
                ts <- member_of([1, 2, 12, 14, 16, 17, 21]),
                out <- member_of([0, 155, 285, 328, 391]),
                mats <- list_of({member_of([1, 2, 3]), integer(1..9)}, min_length: 1, max_length: 5) do
        mods = entries(ids)
        mats = mats |> Enum.uniq_by(&elem(&1, 0))
        reduced = Modifiers.reduce_materials(mats, mods, ts, out, &type_of/1)

        counts = Map.new(mats)
        assert length(reduced) <= length(mats)
        for {item, m} <- reduced, do: assert(m >= 1 and m <= Map.fetch!(counts, item))

        # only one that is saved whole is left out
        for {item, n} <- mats, not List.keymember?(reduced, item, 0) do
          assert Modifiers.sum(mods, 6, ts, item_type: out, material_type: type_of(item)) >= n
        end

        if Modifiers.select(mods, 6, ts, item_type: out) == [], do: assert(reduced == mats)
      end
    end

    property "output never drops below the base; XP multipliers are positive" do
      check all ids <- list_of(member_of(all_ids()), max_length: 12),
                ts <- member_of([1, 2, 12, 14, 16, 17, 21]),
                out <- member_of([0, 155, 285, 328, 391]),
                base <- integer(1..20) do
        mods = entries(ids)
        assert Modifiers.output_count(mods, ts, out, base) >= base
        assert Modifiers.xp_multiplier(mods, ts, out, :pass) > 0
        assert Modifiers.xp_multiplier(mods, ts, out, :fail) > 0
        assert Modifiers.additive_cost(mods, ts, 1) <= 1.0
        assert Modifiers.target_radius(mods, ts, 2, true) > 0
      end
    end

    property "freed materials are always among the craft's materials" do
      check all ids <- list_of(member_of(all_ids()), max_length: 12),
                ts <- member_of([1, 2, 16, 17]),
                out <- member_of([0, 155, 285, 328, 329]),
                roll <- float(min: 0.0, max: 1.0) do
        mods = entries(ids)
        mats = [{1, 3}, {2, 2}, {3, 4}]
        free = Modifiers.free_materials(mats, mods, ts, out, &type_of/1, fn -> roll end)
        assert Enum.all?(free, &(&1 in [1, 2, 3]))
        assert free == Enum.uniq(free)
      end
    end

    test "every effect the table can express encodes as a ServerProfessionModifiers entry" do
      all = entries(all_ids())
      assert length(all) > 200
      wire = Modifiers.wire(all)
      assert Enum.all?(wire, &(&1.type in 1..65 and &1.fixed_value >= 0))
      packet = %BezgelorProtocol.Packets.World.Tradeskills.ServerProfessionModifiers{modifiers: wire}
      {_op, bin} = BezgelorWorld.Housing.encode(packet)
      assert byte_size(bin) == 4 + length(wire) * 24
    end
  end
end
