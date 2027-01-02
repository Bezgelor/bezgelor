defmodule BezgelorWorld.Vendor.Groups do
  @moduledoc """
  The groups of the two PvP quartermasters' shops, Perax (Creature2 54619, Thayd) and Dekaar (54622, Illium), which
  offer over a thousand items each (GitHub #2634: the client froze on opening and on buying).

  The client's window (Vendor.lua) draws every row of the open group at once and only a header line for a closed one. A
  shop without groups is one open list, "General". So these two shops send groups (ServerVendorItemsUpdated's
  categories): what kind of item it is, and its level.

  The names are the client's own, a series of texts in steps of five levels ("Weapons - Level 5" to "Weapons - Level 50",
  the same for light, medium and heavy armor and accessories) and four for gadgets (levels 22, 32, 42 and 50). The one
  captured retail vendor with groups (24491) uses the "Level 5" ones. Which group an item goes to is ours, as no source
  shows these two shops' groups: the highest named level that is not above the item's required level (the lowest named
  one for an item below it), and all gear (Item2 family 15) but gadgets counts as accessories. Designed
  (docs/design/designed-values.md).

  Only the group changes: which items are sold, their order and index, and their prices stay.
  """

  alias BezgelorData.Store

  @grouped [54_619, 54_622]

  # Item2Family 1 Armor (its categories 1 light, 2 medium, 3 heavy), 2 Weapon, 15 Gear; Item2Type 215 Gadget.
  @armor 1
  @weapon 2
  @gear 15
  @gadget 215

  @levels Enum.to_list(5..50//5)
  # Kinds in the order of their groups: the named levels and the text of each.
  @kinds [
    weapon: Enum.zip(@levels, 712_282..712_291),
    light: Enum.zip(@levels, 712_302..712_311),
    medium: Enum.zip(@levels, 712_312..712_321),
    heavy: Enum.zip(@levels, 712_322..712_331),
    accessory: Enum.zip(@levels, 712_332..712_341),
    gadget: Enum.zip([22, 32, 42, 50], 559_585..559_588)
  ]
  # The group names in the order the shop lists them: kind by kind, level rising.
  @order for {_kind, names} <- @kinds, {_level, text} <- names, do: text

  @doc "The vendors (Creature2 ids) whose shops have groups."
  @spec grouped() :: [pos_integer()]
  def grouped, do: @grouped

  @doc """
  The shop of vendor `creature_id` with its groups: `categories` in order, each with an item, and every item's
  `category_index` the index of its group. An item of no known kind keeps 0 (the client's "General"). Any other
  vendor's shop comes back as it is.
  """
  @spec arrange(map(), non_neg_integer()) :: map()
  def arrange(%{items: items} = shop, creature_id) when creature_id in @grouped do
    names = Map.new(items, &{&1.item_id, name(&1.item_id)})
    used = MapSet.new(Map.values(names))

    index =
      @order |> Enum.filter(&MapSet.member?(used, &1)) |> Enum.with_index(1) |> Map.new()

    categories =
      for {text, index} <- Enum.sort_by(index, &elem(&1, 1)),
          do: %{index: index, localised_text_id: text}

    items = Enum.map(items, &%{&1 | category_index: Map.get(index, names[&1.item_id], 0)})
    %{shop | categories: categories, items: items}
  end

  def arrange(shop, _creature_id), do: shop

  @doc "The text id of the group item `item_id` belongs to, or nil for an item of no known kind."
  @spec name(non_neg_integer()) :: pos_integer() | nil
  def name(item_id) do
    with {:ok, item} <- Store.get(:items, item_id),
         [{_lowest, first} | _] = names <- @kinds[kind(item)] do
      names
      |> Enum.take_while(fn {level, _text} -> level <= (item.required_level || 0) end)
      |> List.last({nil, first})
      |> elem(1)
    else
      _ -> nil
    end
  end

  defp kind(%{type_id: @gadget}), do: :gadget
  defp kind(%{family_id: @weapon}), do: :weapon
  defp kind(%{family_id: @armor, category_id: 1}), do: :light
  defp kind(%{family_id: @armor, category_id: 2}), do: :medium
  defp kind(%{family_id: @armor, category_id: 3}), do: :heavy
  defp kind(%{family_id: @gear}), do: :accessory
  defp kind(_item), do: nil
end
