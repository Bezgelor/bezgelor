defmodule BezgelorWorld.Zone.OutfitAuras do
  @moduledoc """
  A player's DisguiseOutfit auras (Spell4 effect 112): the Creature2OutfitInfo each names (`:outfit_info`, dataBits00) is worn
  over the player's gear while it lasts, slot by slot (`BezgelorData.Store.outfit_visuals/1`): Fragment Zero's Space Helmet
  (Spell4 77905 and 78215, outfit 9286: AMR_Helm_ShipHand_Bubble_Head in ArmorHead).

  The ItemDisplay an aura names in dataBits01 (`:weapon_display`) is held as the main weapon (WeaponPrimary, slot 20): every
  one of the 210 effect rows that name one names a display whose Item2Type goes in that slot (21 of them name an outfit as
  well). The Bone Pit's Spirit Zapper (Spell4 46317 and 40716, display 2332, a two-handed rifle) and the Galeras rocket
  launchers ("Rocket Launcher Equipped", 29104, display 594) are such auras.

  While such a weapon is held, the gathering tool (WeaponTool, slot 7) is not shown: the Spirit Zapper's beam
  (Spell4ClientMissile 5216, the laser pickaxe's beam) starts from the WeaponTool slot, and the client drew no beam
  while a stowed tool was there and drew it once the slot was empty (client test, 2026-12-20). The tool is a visual
  slot by our choice (`BezgelorProtocol.EquippedSlot`, report 1340); it comes back when the aura goes.

  The ItemDisplay an aura names in dataBits02 (`:body_display`) goes in the slot its Item2Type gives it. The Engineer's
  ExoSuit is such an aura: Mode: Eradicate (Spell4 47860) and Mode: Provoke (51513) name AMR_Mechsuit_000 (4807) for an
  Exile and AMR_Mechsuit_000_Dominion (7221) for a Dominion character, both of Item2Type 346, whose ItemSlot is
  EngineerMechSuit (64). Nothing is hidden for it: the gear stays in its own slots.

  The client is told with ServerEntityVisualUpdate when such an aura comes or goes (`aura_events/3`), and every later
  create and visual update of the player carries it (`overlay/2`).
  """

  alias BezgelorWorld.EquipmentRefresh

  # ItemSlot WeaponPrimary: where Item2Type puts each display a DisguiseOutfit names in dataBits01.
  @weapon_slot 20
  # ItemSlot WeaponTool: the gathering tool, left out while a DisguiseOutfit's weapon is held.
  @tool_slot 7
  # The slots of the displays the DisguiseOutfit rows name in dataBits02, from the client's ItemDisplay (item2TypeId) and
  # Item2Type (itemSlotId): the three mech suits go in EngineerMechSuit (64), AMR_Mechsuit_Head_NPC_ONLY_Eldan in
  # ArmorHead (3). The server's tables have no ItemDisplay. The one other display named there is a sword (1, "Guard
  # Upgrade" 55964), whose row names its weapon in dataBits01 already; it is left out.
  @body_slots %{4807 => 64, 7221 => 64, 7827 => 64, 7826 => 3}

  @doc "The visuals `{slot, display_id, colour_set_id, dye_data}` with the outfits of the player's DisguiseOutfit auras over them."
  @spec overlay([tuple()], map() | nil) :: [tuple()]
  def overlay(visuals, info) do
    outfit = outfit_visuals(info)

    visuals =
      if List.keymember?(outfit, @weapon_slot, 0),
        do: List.keydelete(visuals, @tool_slot, 0),
        else: visuals

    Enum.reduce(outfit, visuals, fn {slot, display, colour}, acc ->
      visual = {slot, display, colour, 0}

      if List.keymember?(acc, slot, 0),
        do: List.keyreplace(acc, slot, 0, visual),
        else: acc ++ [visual]
    end)
  end

  @doc "The item visuals of the player's DisguiseOutfit auras, oldest aura first."
  @spec outfit_visuals(map() | nil) :: [{non_neg_integer(), non_neg_integer(), non_neg_integer()}]
  def outfit_visuals(%{auras: auras}) do
    for aura <- aura_list(auras), visual <- aura_visuals(aura), do: visual
  end

  def outfit_visuals(_info), do: []

  defp aura_visuals(aura) do
    outfit =
      case Map.get(aura, :outfit_info) do
        id when is_integer(id) and id > 0 -> BezgelorData.Store.outfit_visuals(id)
        _ -> []
      end

    weapon =
      case Map.get(aura, :weapon_display) do
        display when is_integer(display) and display > 0 -> [{@weapon_slot, display, 0}]
        _ -> []
      end

    outfit ++ weapon ++ body_visuals(aura)
  end

  defp body_visuals(aura) do
    display = Map.get(aura, :body_display)

    case @body_slots do
      %{^display => slot} -> [{slot, display, 0}]
      _ -> []
    end
  end

  @doc "A DisguiseOutfit aura came or went: the zone sees the player's visuals again."
  @spec aura_events(map(), non_neg_integer(), list()) :: map()
  def aura_events(state, guid, events) do
    if Enum.any?(events, &outfit_event?/1),
      do: EquipmentRefresh.refresh_visuals(state, guid),
      else: state
  end

  defp outfit_event?({:added, aura}), do: outfit?(aura)
  defp outfit_event?({:removed, aura, _reason}), do: outfit?(aura)
  defp outfit_event?(_event), do: false

  defp outfit?(aura),
    do:
      is_map(aura) and
        ((Map.get(aura, :outfit_info) || 0) > 0 or (Map.get(aura, :weapon_display) || 0) > 0 or
           body_visuals(aura) != [])

  defp aura_list(auras) when is_map(auras), do: auras |> Map.values() |> List.flatten() |> Enum.filter(&is_map/1)
  defp aura_list(auras) when is_list(auras), do: auras |> List.flatten() |> Enum.filter(&is_map/1)
  defp aura_list(_auras), do: []
end
