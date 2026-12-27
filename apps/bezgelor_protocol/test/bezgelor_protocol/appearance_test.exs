defmodule BezgelorProtocol.AppearanceTest do
  @moduledoc "A worn costume laid over the gear, and the dye wire format."
  use ExUnit.Case, async: true

  alias BezgelorProtocol.Appearance

  # Items: 1 is a chest piece (display 3954), 1128 legs (3234), 1251 a head piece (4452),
  # 39208 a weapon (232).
  @chest 1
  @legs 1128
  @head 1251
  @weapon 39208

  # {item slot, display id, colour set, dye data}
  @gear [{1, 100, 0, 0}, {2, 200, 0, 0}, {3, 300, 0, 0}, {20, 2000, 0, 0}]

  defp costume(items, mask \\ 0xFFFFFFFF), do: %{index: 0, visibility_mask: mask, items: items}

  describe "slots" do
    test "costume slots map to ItemSlots and back" do
      assert Enum.map(0..6, &Appearance.item_slot/1) == [1, 2, 3, 4, 5, 6, 20]
      assert Appearance.costume_slot(20) == 6
      assert Appearance.costume_slot(1) == 0
      assert Appearance.costume_slot(47) == nil
    end
  end

  describe "dye data" do
    test "no dye packs to zero" do
      assert Appearance.pack_dye_data([0, 0, 0]) == 0
      assert Appearance.unpack_dye_data(0) == [0, 0, 0]
    end

    test "three 10-bit ramp indexes and the flag in the top bit" do
      packed = Appearance.pack_dye_data([6, 44, 1023])
      assert packed == 0x8000_0000 + 1023 * 1_048_576 + 44 * 1024 + 6
      assert Appearance.unpack_dye_data(packed) == [6, 44, 1023]
    end

    test "a single dyed channel keeps the others at zero" do
      assert Appearance.unpack_dye_data(Appearance.pack_dye_data([0, 5, 0])) == [0, 5, 0]
    end
  end

  describe "apply_costume/2" do
    test "no costume leaves the gear alone" do
      assert Appearance.apply_costume(@gear, nil) == @gear
    end

    test "a costume piece replaces the gear in its slot, with its dyes" do
      display = BezgelorData.Store.get_item_display_id(@chest)
      assert display > 0
      dye = Appearance.pack_dye_data([6, 0, 0])

      visuals = Appearance.apply_costume(@gear, costume(%{0 => %{item2_id: @chest, dye_data: dye}}))

      assert {1, ^display, 0, ^dye} = List.keyfind(visuals, 1, 0)
      # the rest is as it was
      assert List.keyfind(visuals, 2, 0) == {2, 200, 0, 0}
      assert length(visuals) == 4
    end

    test "a costume piece is shown where nothing is equipped" do
      display = BezgelorData.Store.get_item_display_id(@legs)
      visuals = Appearance.apply_costume([{1, 100, 0, 0}], costume(%{1 => %{item2_id: @legs, dye_data: 0}}))
      assert {2, ^display, 0, 0} = List.keyfind(visuals, 2, 0)
    end

    test "the weapon slot is the primary weapon" do
      display = BezgelorData.Store.get_item_display_id(@weapon)
      visuals = Appearance.apply_costume(@gear, costume(%{6 => %{item2_id: @weapon, dye_data: 0}}))
      assert {20, ^display, 0, 0} = List.keyfind(visuals, 20, 0)
    end

    test "a hidden slot shows nothing, even with a costume piece in it" do
      # bit 0 (chest) and bit 2 (head) cleared
      mask = 0xFFFFFFFF - 1 - 4
      visuals = Appearance.apply_costume(@gear, costume(%{0 => %{item2_id: @chest, dye_data: 0}}, mask))

      assert List.keyfind(visuals, 1, 0) == nil
      assert List.keyfind(visuals, 3, 0) == nil
      assert List.keyfind(visuals, 2, 0) == {2, 200, 0, 0}
      assert List.keyfind(visuals, 20, 0) == {20, 2000, 0, 0}
    end

    test "an empty shown slot keeps the gear" do
      visuals = Appearance.apply_costume(@gear, costume(%{}))
      assert visuals == @gear
    end

    test "dyes on an empty slot colour the equipped gear (a deviation from NexusForever)" do
      dye = Appearance.pack_dye_data([0, 0, 9])
      visuals = Appearance.apply_costume(@gear, costume(%{2 => %{item2_id: 0, dye_data: dye}}))
      assert List.keyfind(visuals, 3, 0) == {3, 300, 0, dye}
    end

    test "dyes on an empty slot with nothing equipped change nothing" do
      dye = Appearance.pack_dye_data([1, 0, 0])
      assert Appearance.apply_costume([], costume(%{0 => %{item2_id: 0, dye_data: dye}})) == []
    end

    test "an item without a display leaves the gear alone" do
      # item 565 is a gadget with no display
      visuals = Appearance.apply_costume(@gear, costume(%{0 => %{item2_id: 565, dye_data: 0}}))
      assert List.keyfind(visuals, 1, 0) == {1, 100, 0, 0}
    end

    test "the head piece" do
      display = BezgelorData.Store.get_item_display_id(@head)
      # 319 of its own, 0 with tables extracted before the field was kept
      colours = BezgelorData.Store.get_item_color_set_id(@head)
      assert colours in [0, 319]
      visuals = Appearance.apply_costume(@gear, costume(%{2 => %{item2_id: @head, dye_data: 0}}))
      assert {3, ^display, ^colours, 0} = List.keyfind(visuals, 3, 0)
    end
  end
end
