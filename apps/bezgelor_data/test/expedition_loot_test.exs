defmodule BezgelorData.ExpeditionLootTest do
  @moduledoc """
  The items of each expedition. Which item belongs where, and to which class, is taken from the players' spreadsheet
  (docs/design/designed-values.md, "Loot") and the items' names, not from the code.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{ExpeditionLoot, ScaledItems}

  @warrior 1
  @engineer 2
  @esper 3
  @medic 4
  @stalker 5
  @spellslinger 7
  @classes [@warrior, @engineer, @esper, @medic, @stalker, @spellslinger]

  @fragment_zero 3180
  @outpost 1319
  @deep_space 2188
  @worlds [@fragment_zero, @outpost, 1232, 3404, 1627, 2149, @deep_space, 2183]
  # Item2FamilyId
  @weapon 2

  defp ids(items), do: Enum.map(items, & &1.id)

  test "the eight expeditions have items, all with a level of their own" do
    assert Enum.sort(ExpeditionLoot.worlds()) == Enum.sort(@worlds)

    for world <- @worlds do
      items = ExpeditionLoot.items(world)
      assert items != [], "world #{world}"
      assert Enum.all?(items, &ScaledItems.scalable?/1), "world #{world}"
      assert ids(items) == Enum.uniq(ids(items)), "world #{world}"
    end
  end

  test "no item belongs to two expeditions" do
    all = Enum.flat_map(@worlds, &ids(ExpeditionLoot.items(&1)))
    assert all == Enum.uniq(all)
  end

  test "every class has one weapon in every expedition" do
    for world <- @worlds, class <- @classes do
      weapons = Enum.filter(ExpeditionLoot.items_for(world, class), &(&1.family_id == @weapon))
      assert length(weapons) == 1, "world #{world}, class #{class}: #{inspect(ids(weapons))}"
    end
  end

  test "Fragment Zero's weapons go to the class that wields them, its heavy boots to the heavy armour classes" do
    for {item, classes} <- [
          # Skeech-Slayer Zweihander, Zero Sum Skeechcannon, De-Hagification Spinblade
          {91_710, [@warrior]},
          {91_936, [@engineer]},
          {91_684, [@esper]},
          # Xenobite Incentivizers, Pest Control Scalpels, Skeech Eliminators
          {91_720, [@medic]},
          {91_695, [@stalker]},
          {91_914, [@spellslinger]},
          # Egg Stompers; Distress Signal Jammer, a weapon attachment
          {91_644, [@warrior, @engineer]},
          {91_791, @classes}
        ] do
      given = Enum.filter(@classes, &(item in ids(ExpeditionLoot.items_for(@fragment_zero, &1))))
      assert given == classes, "item #{item}"
    end
  end

  test "the spreadsheet wins over the item source for the three they disagree on" do
    # Hailstone Cuirass and Obliterator Autocannon are Coldblood Citadel's, Re-Executioner Autorifle is not.
    refute 91_605 in ids(ExpeditionLoot.items(@outpost))
    refute 91_737 in ids(ExpeditionLoot.items(@deep_space))
    assert 91_935 in ids(ExpeditionLoot.items_for(@deep_space, @engineer))
  end

  test "a faction beside the class changes nothing: no item asks for one" do
    for world <- @worlds,
        do:
          assert(
            ExpeditionLoot.items_for(world, {@esper, 166}) ==
              ExpeditionLoot.items_for(world, @esper)
          )
  end

  test "nothing for an unknown world, a class that does not exist or no class" do
    # Stormtalon's Lair, the holiday expeditions, a made-up world
    for world <- [382, 3044, 3094, 999_999, nil], do: assert(ExpeditionLoot.items(world) == [])

    # (accessories ask for no class, so a made-up class still sees those)
    assert Enum.all?(ExpeditionLoot.items_for(@fragment_zero, 99), &(&1.family_id == 15))
    assert ExpeditionLoot.items_for(@fragment_zero, nil) == []
  end
end
