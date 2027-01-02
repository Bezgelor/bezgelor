defmodule BezgelorData.ExpeditionLoot do
  @moduledoc """
  The items that belong to each expedition, by its world.

  **Weapons and armour** are read from the client's tables: the Prime items of an expedition share one item source
  (Item2.itemSourceId), which gives them their look. **Shields and accessories** have a source for their icon only, so
  those are listed here, after the best-in-slot spreadsheet players made in retail (last updated February 2018). Where
  the two disagree the spreadsheet wins (`add` and `leave_out`). docs/design/designed-values.md, "Loot".

  An id the client does not have, or whose level does not belong to each copy (`BezgelorData.ScaledItems`), is left out.
  """

  alias BezgelorData.{Loot, ScaledItems, Store}

  # Item2FamilyId
  @armour 1
  @weapon 2
  @gear 15

  @expeditions %{
    # They Came from Fragment Zero!
    3180 => %{source: 135, add: [91_777, 91_785, 91_791, 91_807]},
    # Outpost M-13; the Hailstone Cuirass is Coldblood Citadel's.
    1319 => %{source: 136, add: [91_798, 91_823], leave_out: [91_605]},
    # Infestation
    1232 => %{source: 137, add: [91_747, 91_797, 91_828]},
    # Evil from the Ether
    3404 => %{source: 138, add: [91_759, 91_764]},
    # Rage Logic
    1627 => %{source: 139, add: [91_749, 91_775]},
    # Space Madness
    2149 => %{source: 140, add: [91_750, 91_760]},
    # Deep Space Exploration; the Obliterator Autocannon is Coldblood Citadel's, whose source has this expedition's
    # Re-Executioner Autorifle (91935).
    2188 => %{source: 141, add: [91_935, 91_779, 91_819], leave_out: [91_737]},
    # The Gauntlet
    2183 => %{source: 142, add: [91_761, 91_790, 91_803]}
  }

  @doc "The worlds of the expeditions that have items of their own."
  @spec worlds() :: [pos_integer()]
  def worlds, do: Map.keys(@expeditions)

  @doc "The Item2 rows of the expedition in `world_id`, by id; none for any other world."
  @spec items(term()) :: [map()]
  def items(world_id), do: Map.get(lists(), world_id, [])

  @doc """
  Those a character can equip (`BezgelorData.Loot.looter/0`: a class, or a class and a faction). None without a class,
  and none of a kind of weapon or armour whose classes are not known.
  """
  @spec items_for(term(), Loot.looter()) :: [map()]
  def items_for(world_id, looter), do: world_id |> items() |> Enum.filter(&equips?(&1, looter))

  @doc "Can a looter equip this item of an instance's own list (`items/1`, `BezgelorData.DungeonLoot`)?"
  @spec equips?(map(), Loot.looter()) :: boolean()
  def equips?(_item, nil), do: false
  def equips?(item, {class, _faction}), do: equips?(item, class)

  # Item2 classRequired is a mask, bit (class id - 1); 0 is every class (`BezgelorCore.ItemClass`, which this app cannot
  # call).
  def equips?(item, class) do
    mask = Map.get(item, :class_required) || 0
    (mask == 0 or Bitwise.band(mask, Bitwise.bsl(1, class - 1)) != 0) and of_its_kind?(item, class)
  end

  # Most Item2 rows do not say which classes can use them: their category's proficiency does.
  defp of_its_kind?(%{family_id: family, category_id: category}, class)
       when family in [@armour, @weapon] do
    case Loot.category_proficiency(family, category) do
      nil -> false
      prof -> Loot.usable_by?(%{prof: prof}, class)
    end
  end

  # Shields and accessories are for every class.
  defp of_its_kind?(%{family_id: @gear}, _class), do: true
  defp of_its_kind?(_item, _class), do: false

  @doc "Build the lists, which read the whole item table, before a player finishes an expedition."
  @spec warm() :: non_neg_integer()
  def warm, do: map_size(lists())

  # Read once: the item table is large. Nothing is kept while it is empty (not loaded yet, or no client tables).
  defp lists do
    case :persistent_term.get(__MODULE__, nil) do
      nil ->
        lists = build()

        if Enum.any?(lists, fn {_world, items} -> items != [] end),
          do: :persistent_term.put(__MODULE__, lists)

        lists

      lists ->
        lists
    end
  end

  defp build do
    by_source =
      :items |> Store.list_referencing(:item_source_id) |> Enum.group_by(& &1.item_source_id)

    Map.new(@expeditions, fn {world_id, %{source: source, add: add} = expedition} ->
      added = for id <- add, {:ok, item} <- [Store.get(:items, id)], do: item

      items =
        (Map.get(by_source, source, []) ++ added)
        |> Enum.reject(&(&1.id in Map.get(expedition, :leave_out, [])))
        |> Enum.filter(&ScaledItems.scalable?/1)
        |> Enum.sort_by(& &1.id)

      {world_id, items}
    end)
  end
end
