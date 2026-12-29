defmodule BezgelorWorld.Zone.OutfitAurasTest do
  @moduledoc """
  A DisguiseOutfit aura's weapon (Spell4 effect 112, dataBits01: an ItemDisplay) is held in the main
  weapon's place (WeaponPrimary, slot 20), over the gear's: the Bone Pit's Spirit Zapper (46317,
  display 2332). While it is held the gathering tool (WeaponTool, slot 7) is not shown, so the zapper's beam,
  which starts from that slot, is drawn.
  """
  use ExUnit.Case, async: true

  @moduletag :no_client_data

  alias BezgelorWorld.Zone.OutfitAuras

  @zapper %{spell4_id: 46_317, type: 112, outfit_info: 0, weapon_display: 2332}

  test "an aura's weapon display is a visual of the main weapon's slot" do
    assert OutfitAuras.outfit_visuals(%{auras: %{1 => @zapper}}) == [{20, 2332, 0}]
  end

  test "it is drawn over the gear's weapon, the rest of the gear kept" do
    gear = [{3, 50, 0, 0}, {20, 100, 7, 0}]

    assert OutfitAuras.overlay(gear, %{auras: [@zapper]}) == [{3, 50, 0, 0}, {20, 2332, 0, 0}]
  end

  test "while it is held the tool is not shown; without the aura it is" do
    gear = [{3, 50, 0, 0}, {7, 3161, 0, 0}, {20, 100, 7, 0}]

    assert OutfitAuras.overlay(gear, %{auras: [@zapper]}) == [{3, 50, 0, 0}, {20, 2332, 0, 0}]
    assert OutfitAuras.overlay(gear, %{auras: []}) == gear
  end

  test "control: an aura without one changes nothing, the tool included" do
    aura = %{@zapper | weapon_display: 0}
    gear = [{3, 50, 0, 0}, {7, 3161, 0, 0}, {20, 100, 7, 0}]

    assert OutfitAuras.outfit_visuals(%{auras: [aura]}) == []
    assert OutfitAuras.overlay(gear, %{auras: [aura]}) == gear
  end

  test "a display named in dataBits02 goes in its own slot, the gear, weapon and tool kept" do
    gear = [{3, 50, 0, 0}, {7, 3161, 0, 0}, {20, 100, 7, 0}]

    for {display, slot} <- [{4807, 64}, {7221, 64}, {7827, 64}] do
      suit = %{
        spell4_id: 47_860,
        type: 112,
        outfit_info: 0,
        weapon_display: 0,
        body_display: display
      }

      assert OutfitAuras.overlay(gear, %{auras: [suit]}) == gear ++ [{slot, display, 0, 0}]
    end

    head = %{spell4_id: 69_978, type: 112, outfit_info: 0, weapon_display: 0, body_display: 7826}

    assert OutfitAuras.overlay(gear, %{auras: [head]}) == [
             {3, 7826, 0, 0},
             {7, 3161, 0, 0},
             {20, 100, 7, 0}
           ]
  end

  test "Guard Upgrade's row keeps the weapon of dataBits01; the sword of its dataBits02 is left out" do
    guard = %{spell4_id: 55_964, type: 112, outfit_info: 0, weapon_display: 146, body_display: 1}
    assert OutfitAuras.outfit_visuals(%{auras: [guard]}) == [{20, 146, 0}]
  end
end
