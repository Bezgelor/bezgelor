defmodule BezgelorWorld.Tradeskills.TradeskillAchievementsTest do
  @moduledoc """
  The tradeskill achievement types beyond crafted items (35) and tiers (37)
  (#115): meals cooked by their type (35), crafting counts (76), crafted sets (40), learned schematics (44),
  salvage counts (77) and salvaged items by family and level (33), applied to
  real Achievement.tbl rows through `Progress.Engine`.
  """
  use ExUnit.Case, async: true

  alias BezgelorWorld.Progress.{Achievements, Engine}

  @now ~U[2026-10-12 12:00:00Z]
  @exile 167
  @dominion 166

  defp state(faction \\ @exile) do
    Engine.new(
      1,
      "Tester",
      %{level: 20, race: 1, class: 1, faction_id: faction, active_path: 0, world_id: 426},
      %{achievements: [], titles: [], active_title: 0, reputations: %{}}
    )
  end

  defp handle(state, event), do: elem(Engine.handle(state, event, @now), 0)
  defp done?(state, id), do: Achievements.completed?(state.achievements, id)
  defp have(state, id), do: state.achievements.rows |> Map.get(id, %{data0: 0}) |> Map.fetch!(:data0)

  describe "tiers reached (37)" do
    # 2708: Cooking tier 1 (TradeskillTier 65). Cooking comes with level 1, so it is held from world entry.
    test "a character given Cooking at world entry completes its tier-1 achievement" do
      assert handle(state(), {:tradeskill_tiers, %{2 => 1}}) |> done?(2708)
    end

    # 3193: Runecrafting tier 1 (TradeskillTier 76), granted at level 15.
    test "a tier reached before the refresh completes at the next refresh" do
      state = handle(state(), {:tradeskill_tiers, %{2 => 1}})
      refute done?(state, 3193)

      assert handle(state, {:tradeskill_tiers, %{2 => 1, 22 => 1}}) |> done?(3193)
    end

    test "a repeat refresh awards nothing" do
      {state, _effects} = Engine.handle(state(), {:tradeskill_tiers, %{2 => 1, 22 => 1}}, @now)
      {again, effects} = Engine.handle(state, {:tradeskill_tiers, %{2 => 1, 22 => 1}}, @now)

      assert again.achievements == state.achievements
      assert effects == []
    end

    # Technologist (16): tier 1 is 1470 (a talent point), tier 2 is 1481. Only the tiers reached count.
    test "a refresh credits every tier reached and none above it" do
      state = handle(state(), {:tradeskill_tiers, %{16 => 1}})
      assert done?(state, 1470)
      refute done?(state, 1481)

      assert handle(state, {:tradeskill_tiers, %{16 => 2}}) |> done?(1481)
    end

    test "a completed tier achievement pays its tradeskill reward" do
      {_state, effects} = Engine.handle(state(), {:tradeskill_tiers, %{16 => 1}}, @now)
      assert {:tradeskill_reward, 1470} in effects
    end
  end

  describe "meals cooked by their type (35)" do
    # 2550 "Meat Chef": cook 100 Meat Meals (Item2Type 285), for who has Cooking (Prerequisite 1048)
    @tough_jerky 14_428
    @sweet_jerky 17_193
    @spicy_jerky 17_192
    # 2556: cook 50 Algoroc Eats (Item2Type 290)
    @roan_steak 12_912

    defp cook, do: handle(state(), {:tradeskill_tiers, %{2 => 1}})

    test "a recipe and its variants count, a meal of another type does not" do
      meals = [@tough_jerky, @sweet_jerky, @spicy_jerky]
      state = Enum.reduce(meals, cook(), &handle(&2, {:craft, &1, 1}))
      assert have(state, 2550) == 3
      assert have(state, 2556) == 0

      state = handle(state, {:craft, @roan_steak, 1})
      assert have(state, 2550) == 3
      assert have(state, 2556) == 1
    end

    test "the hundredth meal completes it and pays its tradeskill reward" do
      state = handle(cook(), {:craft, @tough_jerky, 99})
      refute done?(state, 2550)

      {state, effects} = Engine.handle(state, {:craft, @tough_jerky, 1}, @now)
      assert done?(state, 2550)
      assert {:tradeskill_reward, 2550} in effects
    end

    # Dreadmoor Dishes, Coralus Cuisine and Murkmire Menu: hidden entries (flag 2), and the client
    # has no meal of their types. The Halon Ring's (2569) is hidden too: it has meals, but asks for a
    # level below 1 (Prerequisite 6232), which nobody has
    @out_of_reach [2564, 2565, 2568, 2569]

    test "every such entry names an item type, and a meal of that type counts for it" do
      meals = BezgelorData.Store.list(:items) |> Enum.group_by(& &1.type_id)

      rows =
        for %{achievementTypeId: 35, objectId: 0, prerequisiteIdObjective: id} = a when id > 0 <-
              BezgelorData.Store.list(:achievements),
            do: a

      assert length(rows) == 24

      for %{id: id, prerequisiteIdObjective: objective} <- rows, id not in @out_of_reach do
        assert {:ok, %{prerequisiteTypeId0: 135, objectId0: type}} =
                 BezgelorData.Store.get_prerequisite(objective)

        assert [%{id: meal} | _] = Map.get(meals, type), "#{id}: no item of type #{type}"

        assert cook() |> handle({:craft, meal, 1}) |> have(id) == 1,
               "achievement #{id} does not count item #{meal}"
      end
    end
  end

  describe "crafting counts (76)" do
    # 1198: craft 4 of Item2 14079 or 14080 (a count over the checklist, not one bit each)
    test "every craft of a listed item counts, and nothing else does" do
      state = state() |> handle({:craft, 14_079, 1}) |> handle({:craft, 99_999, 5})
      assert have(state, 1198) == 1
      refute done?(state, 1198)

      state = state |> handle({:craft, 14_080, 2})
      assert have(state, 1198) == 3

      state = handle(state, {:craft, 14_079, 3})
      assert done?(state, 1198)
      # capped at the target
      assert have(state, 1198) == 4
    end
  end

  describe "crafted sets (40)" do
    # 1230: craft each of Item2 33213, 33214 and 33215
    test "every piece sets its bit; the set completes with the last" do
      state = state() |> handle({:craft, 33_213, 1}) |> handle({:craft, 33_213, 1}) |> handle({:craft, 33_214, 1})
      refute done?(state, 1230)
      assert handle(state, {:craft, 33_215, 1}) |> done?(1230)
    end
  end

  describe "learned schematics (44)" do
    # 1224: learn each of schematics 2563 ..., Exile only (prerequisite 19)
    test "each schematic learned sets its bit" do
      rows = BezgelorData.Store.get_achievement_checklists(1224)
      schematics = Enum.map(rows, & &1.objectId)
      assert length(schematics) == 4

      state = Enum.reduce(Enum.drop(schematics, 1), state(), &handle(&2, {:schematic_learned, &1}))
      refute done?(state, 1224)
      assert handle(state, {:schematic_learned, hd(schematics)}) |> done?(1224)
    end

    test "the achievement belongs to its faction" do
      rows = BezgelorData.Store.get_achievement_checklists(1224)

      state =
        Enum.reduce(rows, state(@dominion), fn row, acc -> handle(acc, {:schematic_learned, row.objectId}) end)

      refute done?(state, 1224)
    end
  end

  describe "salvage counts (77)" do
    # 1190: salvage 3 of Item2 14069 or 14070
    test "salvaging the listed items counts" do
      state = state() |> handle({:salvage, 14_069, 1}) |> handle({:salvage, 14_070, 1}) |> handle({:salvage, 5, 1})
      assert have(state, 1190) == 2
      assert handle(state, {:salvage, 14_069, 1}) |> done?(1190)
    end
  end

  describe "salvaged items by family and level (33)" do
    # 1158: salvage 6 weapons (Item2Family 2) above level 10, once a Weaponsmith (Prerequisite 8252)
    @weapon 1218
    @armor 14_069

    test "counts the items that meet the objective prerequisite" do
      state = state() |> handle({:tradeskill_tiers, %{1 => 1}})
      state = Enum.reduce(1..5, state, fn _, acc -> handle(acc, {:salvage, @weapon, 1}) end)
      assert have(state, 1158) == 5
      refute done?(state, 1158)

      # armour does not count
      state = handle(state, {:salvage, @armor, 1})
      assert have(state, 1158) == 5

      assert handle(state, {:salvage, @weapon, 1}) |> done?(1158)
    end

    test "the player's own tradeskill tier is a condition" do
      state = Enum.reduce(1..6, state(), fn _, acc -> handle(acc, {:salvage, @weapon, 1}) end)
      assert have(state, 1158) == 0
    end

    test "grants complete a counting achievement without bits" do
      {state, change} = Achievements.grant(state().achievements, 1198, @now)
      assert change.completed?
      assert state.rows[1198].data0 == 4
    end
  end

  describe "achievements made of achievements (7)" do
    # 4382 "Elemental Logic Theory": complete 1473 (craft each Spirovine medical supply, Item2
    # 14840-14842) and 1480 (craft each Novice stat boost, 14850-14855)
    @spirovine [14_840, 14_841, 14_842]
    @stat_boosts [14_850, 14_851, 14_852, 14_853, 14_854, 14_855]

    defp craft_all(state, items), do: Enum.reduce(items, state, &handle(&2, {:craft, &1, 1}))

    test "completing every listed achievement completes it" do
      state = craft_all(state(), @spirovine)
      assert done?(state, 1473)
      refute done?(state, 4382)

      state = craft_all(state, @stat_boosts)
      assert done?(state, 1480)
      assert done?(state, 4382)
    end

    test "the order does not matter" do
      state = state() |> craft_all(@stat_boosts) |> craft_all(@spirovine)
      assert done?(state, 4382)
    end

    test "one of the two is not enough" do
      refute state() |> craft_all(@stat_boosts) |> done?(4382)
    end

    test "a character that finished both before the rule existed is caught up" do
      rows = [
        %{achievement_id: 1473, data0: 7, data1: 0, date_completed: @now},
        %{achievement_id: 1480, data0: 63, data1: 0, date_completed: @now}
      ]

      state =
        Engine.new(
          1,
          "Tester",
          %{level: 20, race: 1, class: 1, faction_id: @exile, active_path: 0, world_id: 426},
          %{achievements: rows, titles: [], active_title: 0, reputations: %{}}
        )

      refute done?(state, 4382)
      assert state |> handle({:achievement_sync}) |> done?(4382)
    end
  end

  describe "items consumed (80)" do
    # 2283 "Novice Pharmacognosy I": use one Basic Medishot: Instant Healing (Item2 14838);
    # Prerequisite 9326 wants a Technologist (tier row 34)
    test "using the item completes it" do
      state = state() |> handle({:tradeskill_tiers, %{16 => 1}}) |> handle({:item_consumed, 14_838})
      assert done?(state, 2283)
    end

    test "another item does not" do
      state = state() |> handle({:tradeskill_tiers, %{16 => 1}}) |> handle({:item_consumed, 14_840})
      refute done?(state, 2283)
    end

    test "the use is an event the engine counts" do
      assert Engine.probes({:item_consumed, 14_838}) == [{:item_consume, 14_838, 0, 1}]
    end
  end

  describe "crafts are counted, not the items they make (35)" do
    # 1472 "Spirovine Reactions": craft 2 sets of Item2 14974 (one craft makes 5)
    test "one craft of a schematic that makes several items counts once" do
      state = handle(state(), {:craft, 14_974, 1})
      assert have(state, 1472) == 1
      refute done?(state, 1472)
      assert state |> handle({:craft, 14_974, 1}) |> done?(1472)
    end
  end

  describe "tiers the character has (37)" do
    # 2708 "Cooking" ("You became a chef"): TradeskillTier 65, Cooking tier 1. Cooking is given
    # (Rules.granted/1), not learned at a trainer, so only the character's tiers announce it.
    test "a given tradeskill's tier completes its achievement" do
      assert state() |> handle({:tradeskill_tiers, %{2 => 1}}) |> done?(2708)
    end

    # 1470 "Novice Technologist" (tier row 34), 1481 (35, tier 2); 1500 (36, tier 3) not yet
    test "every tier up to the one reached counts, and no higher" do
      state = handle(state(), {:tradeskill_tiers, %{16 => 2}})
      assert done?(state, 1470)
      assert done?(state, 1481)
      refute done?(state, 1500)
    end

    test "the tiers sent again change nothing" do
      state = handle(state(), {:tradeskill_tiers, %{2 => 1}})
      {_state, effects} = Engine.handle(state, {:tradeskill_tiers, %{2 => 1}}, @now)
      assert effects == []
    end
  end
end
