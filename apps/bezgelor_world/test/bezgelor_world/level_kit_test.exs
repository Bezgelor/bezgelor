defmodule BezgelorWorld.LevelKitTest do
  @moduledoc "What a character given a level gets (GitHub #2295): gear, abilities and AMPs, a place to start."
  use ExUnit.Case, async: true

  alias BezgelorCore.Zone
  alias BezgelorData.{Abilities, Amps, Loot, Store}
  alias BezgelorDb.ActionSets
  alias BezgelorWorld.LevelKit

  @classes [1, 2, 3, 4, 5, 7]
  # Chest, legs, head, shoulder, feet, hands; attachment, support system, implant; shield, weapon.
  @slots [0, 1, 2, 3, 4, 5, 7, 8, 10, 15, 16]
  @exile 167
  @dominion 166

  describe "gear/2" do
    test "every slot of every class at every level, and nothing the character is too low for" do
      for class <- @classes, level <- 6..50 do
        kit = LevelKit.gear(class, level)
        assert Enum.map(kit, & &1.slot) == @slots, "class #{class} at level #{level}"

        for piece <- kit do
          assert piece.required_level in (level - 6)..level
          {:ok, item} = Store.get(:items, piece.item_id)
          assert item.quality_id in [2, 3]
          assert item.class_required in [0, class]
          assert item.faction_required == 0
        end
      end
    end

    test "armour and the weapon are of the class's own kind" do
      for class <- @classes,
          piece <- LevelKit.gear(class, 30),
          piece.slot in [0, 1, 2, 3, 4, 5, 16] do
        assert piece.item_id |> Loot.gear_item() |> Loot.usable_by?(class)
      end
    end

    test "a higher level has better gear" do
      for class <- @classes do
        [low, high] =
          for level <- [12, 40], do: class |> LevelKit.gear(level) |> Enum.map(& &1.power_level)

        assert Enum.zip(low, high) |> Enum.all?(fn {a, b} -> a < b end)
      end
    end
  end

  describe "build/3" do
    test "fills the open slots and spends the points of the level" do
      for class <- @classes, level <- [4, 9, 10, 15, 30, 50] do
        assert {:ok, %{active: 0, sets: %{0 => set}}} =
                 LevelKit.build(ActionSets.new_state(), class, level)

        open = Enum.count(0..7, &Abilities.slot_unlocked?(&1, level))

        assert Enum.sort(Map.keys(set.slots)) == Enum.to_list(0..(open - 1)),
               "class #{class} at #{level}"

        # What is left buys no further tier of any ability on the bar.
        left = Abilities.tier_points(level) - Abilities.spent_tier_points(set.tiers)
        assert left >= 0

        for base <- Map.values(set.slots), next = Map.get(set.tiers, base, 1) + 1 do
          assert next > Abilities.max_tier(base) or Abilities.tier_level(next) > level or
                   Abilities.tier_cost(base, next) > left
        end

        assert Amps.power_used(set.amps) == Abilities.amp_power(level)
      end
    end

    test "the class's own AMPs, Assault before any other" do
      {:ok, %{sets: %{0 => set}}} = LevelKit.build(ActionSets.new_state(), 1, 20)
      amps = for id <- set.amps, {:ok, amp} <- [Amps.get(id)], do: amp
      assert amps != []
      assert Enum.all?(amps, &(&1.classId == 1 and &1.eldanAugmentationCategoryId == 3))
    end

    test "points given beside the level are spent too" do
      saved = %{ActionSets.new_state() | bonus_power: 5}
      {:ok, state} = LevelKit.build(saved, 7, 20)
      assert state.bonus_power == 5
      assert Amps.power_used(state.sets[0].amps) == Abilities.amp_power(20) + 5
    end
  end

  describe "place/3" do
    test "from level 6 each side has a transmat point meant for the level" do
      for {faction, other} <- [{@exile, 2}, {@dominion, 1}], level <- 6..49 do
        places = LevelKit.places(faction, level)
        assert places != [], "faction #{faction} at level #{level}"
        assert LevelKit.place(faction, 1, level) in places

        theirs =
          for node <- Store.list(:taxi_nodes),
              node.taxiNodeTypeEnum == 2 and node.taxiNodeFactionEnum == other,
              {:ok, at} <- [BezgelorProtocol.Teleport.world_location(node.worldLocation2Id)],
              do: at.position

        assert Enum.all?(places, &(&1.position not in theirs))
      end
    end

    test "Algoroc and Celestion at level 12, Ellevar and Deradune for the other side" do
      assert @exile |> LevelKit.places(12) |> Enum.map(& &1.world_id) |> Enum.uniq() == [51]
      assert @dominion |> LevelKit.places(12) |> Enum.map(& &1.world_id) |> Enum.uniq() == [22]
    end

    test "below the first zone it stays where it is; level 50 begins in its capital" do
      assert LevelKit.place(@exile, 1, 4) == nil
      assert LevelKit.place(@exile, 1, 50) == Zone.starting_location(5, @exile, 1)
      assert LevelKit.place(@dominion, 1, 50) == Zone.starting_location(5, @dominion, 1)
    end
  end
end
