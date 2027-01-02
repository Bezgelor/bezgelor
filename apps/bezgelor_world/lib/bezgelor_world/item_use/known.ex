defmodule BezgelorWorld.ItemUse.Known do
  @moduledoc """
  Items that give a character what it has already: a pet or mount customization (UnlockPetFlair), a title
  (TitleGrant), a recipe (GiveSchematic), a mount or a vanity pet. The spell would run, give nothing and use the item up.

  Most of these items have no prerequisite that asks for it (all title items and 236 of the 332 flair specials, and a few
  mounts and vanity pets), and a dye item is used by another message, which refuses a known dye itself
  (`Handler.AccountHandler`). So the use is refused before the cast, and the chat says why (designed).

  A recipe whose schematics are all missing from the client's TradeskillSchematic2 (709 of the 994 recipe items) can teach
  nothing: it is refused as well and stays in the bag.
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Collections, PetCustomisations, Titles, Tradeskills}

  # Spell4Effects effectType; dataBits00 is the TradeskillSchematic2, the CharacterTitle, the PetFlair, and the Spell4 of
  # the mount and of the vanity pet.
  @give_schematic 0x26
  @title_grant 0x42
  @unlock_pet_flair 0x7B
  @unlock_mount 0x7D
  @unlock_vanity_pet 0x88

  @doc """
  Why this item spell has nothing to give the character: the line for the chat, or nil when it has. A spell that gives
  something else too (the Blue Steel Hoverboard and its three flairs) is not refused.
  """
  @spec refusal(integer(), non_neg_integer()) :: String.t() | nil
  def refusal(character_id, spell4_id) do
    rows = Store.get_spell4_effects(spell4_id)
    given = for row <- rows, do: Map.get(row, :dataBits00, 0)

    case rows |> Enum.map(& &1.effectType) |> Enum.uniq() do
      [@unlock_pet_flair] ->
        if given -- PetCustomisations.flairs(character_id) == [],
          do: "You already have this customization. The item was not used."

      [@title_grant] ->
        titles = for %{title_id: id, revoked: false} <- Titles.list(character_id), do: id
        if given -- titles == [], do: "You already have this title. The item was not used."

      [@give_schematic] ->
        learned =
          for %{schematic_id: id, learned: true} <- Tradeskills.list_schematics(character_id),
              do: id

        # A schematic the client's TradeskillSchematic2 has no row for cannot be learned (`Tradeskills.teach_schematic/3`).
        case Enum.filter(given, &BezgelorData.Tradeskills.schematic/1) do
          [] ->
            "This recipe has nothing to teach. The item was not used."

          schematics ->
            if schematics -- learned == [],
              do: "You already know this recipe. The item was not used."
        end

      [@unlock_mount] ->
        if had?(given, Collections.get_character_mounts(character_id)),
          do: "You already have this mount. The item was not used."

      [@unlock_vanity_pet] ->
        if had?(given, Collections.get_character_pets(character_id)),
          do: "You already have this pet. The item was not used."

      _ ->
        nil
    end
  end

  # A mount or a pet is one Spell4Base, whichever of its Spell4 rows an item gives.
  defp had?(given, collected) do
    known = MapSet.new(collected, &base_spell/1)
    bases = Enum.map(given, &base_spell/1)
    nil not in bases and Enum.all?(bases, &(&1 in known))
  end

  defp base_spell(spell4_id) do
    case Store.get(:spells, spell4_id) do
      {:ok, %{base_spell_id: base}} when is_integer(base) and base > 0 -> base
      _ -> nil
    end
  end
end
