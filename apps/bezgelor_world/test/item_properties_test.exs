defmodule BezgelorWorld.ItemPropertiesTest do
  use ExUnit.Case, async: true

  alias BezgelorData.Store
  alias BezgelorWorld.ItemProperties

  # A level-2 Warrior starter kit (the dev Tester's gear): five armor pieces
  # (family 1), a two-handed sword (family 2) and a shield (family 15).
  @chest 81359
  @sword 81346
  @shield 8534

  # Two weapons (family 2) for level 50 players: one without the PvP item flag, one with it.
  @pve_weapon 60_182
  @pvp_weapon 5312
  @item_pvp 0x8000

  # Two gadgets for level 50 players: one without the PvP item flag, one with it.
  @pve_gadget 61_119
  @pvp_gadget 86_196
  # A weapon attachment, a support system and an implant: the other accessories, of the gadget's family.
  @accessories [5317, 2031, 5316]

  # AssaultRating, SupportRating, PvPOffensiveRating, PvPDefensiveRating
  @ratings [35, 36, 48, 49]

  test "armor gives max health, armor and a little assault rating" do
    props = ItemProperties.properties(@chest)
    assert_in_delta props[7], 150.0, 1.0e-6
    assert_in_delta props[42], 62.5, 1.0e-6
    assert_in_delta props[35], 9.0, 1.0e-6
  end

  test "weapons give assault and support rating split by the item's support power" do
    props = ItemProperties.properties(@sword)
    assert_in_delta props[35], 167.0625, 1.0e-4
    assert_in_delta props[36], 55.6875, 1.0e-4
    refute Map.has_key?(props, 42)
  end

  # Client 16042, 0x14040e14b: only an item with ItemFlags 0x8000 gives up a share
  # (GameFormula 1265 datafloat01) of its rating; for the others the subtraction is skipped.
  test "an item without the PvP flag keeps its whole assault and support rating" do
    {item, total, _share} = weapon_rating(@pve_weapon)
    assert Bitwise.band(item.flags, @item_pvp) == 0

    props = ItemProperties.properties(@pve_weapon)
    assert_in_delta props[35] + props[36], total, 1.0e-3
    refute Map.has_key?(props, 48)
    refute Map.has_key?(props, 49)
  end

  test "a PvP item gives up its share of the rating for PvP offensive and defensive rating" do
    {item, total, share} = weapon_rating(@pvp_weapon)
    assert Bitwise.band(item.flags, @item_pvp) != 0
    assert share > 0

    f = formula(1265)
    props = ItemProperties.properties(@pvp_weapon)
    assert Enum.all?(@ratings, &(props[&1] > 0))
    assert_in_delta props[35] + props[36], total - share, 1.0e-3
    assert_in_delta props[48], share * f.datafloat02, 1.0e-3
    assert_in_delta props[49], share * f.datafloat03, 1.0e-3
  end

  # Client 16042, 0x14040dff1: besides armor, only an item whose equipped slot is in the mask 0x10580 has ratings.
  # A gadget's slot (ItemSlot 46) is not in it, and its tooltip lists no rating.
  test "a gadget gives no rating, with or without the PvP flag" do
    for {id, pvp?} <- [{@pve_gadget, false}, {@pvp_gadget, true}] do
      {:ok, item} = Store.get(:items, id)
      {:ok, type} = Store.get(:item_types, item.type_id)
      assert type.itemSlotId == 46
      assert item.power_level > 0
      assert (Bitwise.band(item.flags, @item_pvp) != 0) == pvp?

      assert ItemProperties.properties(id) == %{}, "gadget #{id} gives permanent properties"
    end
  end

  test "weapon attachments, support systems and implants keep their rating" do
    for id <- @accessories do
      {:ok, item} = Store.get(:items, id)
      {:ok, gadget} = Store.get(:items, @pve_gadget)
      assert item.family_id == gadget.family_id

      props = ItemProperties.properties(id)
      assert props[35] + props[36] > 0, "accessory #{id} gives no rating"
    end
  end

  test "shields give shield capacity, mitigation, regen and reboot time" do
    props = ItemProperties.properties(@shield)
    assert_in_delta props[41], 450.0, 1.0e-6
    assert_in_delta props[175], 0.625, 1.0e-6
    assert_in_delta props[176], 0.15, 1.0e-6
    assert_in_delta props[178], 5125.0, 1.0e-3
  end

  test "sum adds the items' properties; unknown items give nothing" do
    sum = ItemProperties.sum([@chest, @chest, @sword, 999_999_999])
    assert_in_delta sum[35], 2 * 9.0 + 167.0625, 1.0e-4
    assert ItemProperties.properties(999_999_999) == %{}
  end

  # A weapon's whole rating and the share a PvP item gives up, worked out from the game tables:
  # power level x GameFormula 1288's rate x the slot's modifier, with up to GameFormula 1265's
  # bonus for an even assault/support split.
  defp weapon_rating(id) do
    {:ok, item} = Store.get(:items, id)
    {:ok, type} = Store.get(:item_types, item.type_id)
    {:ok, slot} = Store.get(:item_slots, type.itemSlotId)
    {:ok, %{supportPowerPercentage: support}} = Store.get(:item_support_power, id)

    f = formula(1265)
    even_split = 1 + (1 - abs(support)) * f.datafloat0
    total = item.power_level * formula(1288).datafloat02 * slot.armorModifier * even_split
    {item, total, total * f.datafloat01}
  end

  defp formula(id) do
    {:ok, formula} = Store.get_game_formula(id)
    formula
  end

  describe "rune set bonuses" do
    # The runes (Item2 ids) of set `set`, by their power.
    defp set_runes(set) do
      for link <- BezgelorData.Store.list(:item_rune_links),
          {:ok, %{itemSetId: ^set} = instance} <- [BezgelorData.Store.get(:item_rune_instances, link.itemRuneInstanceId)],
          do: {link.id, instance.itemSetPower}
    end

    defp wearing(runes), do: [%{item_id: 0, circuit: nil, runes: %{"installed" => runes}, durability: 100}]

    test "set 18's critical severity offset adds to the 1.5 default instead of replacing it" do
      runes = set_runes(18) |> Enum.map(&elem(&1, 0))
      assert runes != [], "ItemSet.json / ItemSetBonus.json not extracted?"
      all = List.flatten(List.duplicate(runes, 4))

      {offsets, _} = BezgelorWorld.ItemProperties.set_bonuses(wearing(all))
      assert offsets[127] > 0

      props = BezgelorWorld.Spell.PlayerProperties.for_character(%{class: 1, level: 50}, wearing(all))
      assert_in_delta props[127], 1.5 + offsets[127], 0.0001
    end

    test "no runes, no bonus" do
      assert {%{} = offsets, %{} = scalars} = BezgelorWorld.ItemProperties.set_bonuses(wearing([]))
      assert offsets == %{} and scalars == %{}
    end
  end
end
