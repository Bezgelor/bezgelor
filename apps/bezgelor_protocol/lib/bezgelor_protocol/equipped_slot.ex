defmodule BezgelorProtocol.EquippedSlot do
  @moduledoc """
  Equipped item positions. Equipped items are stored, and addressed by the
  client, by `EquippedItem` index (NexusForever `EquippedItem`, e.g. 16
  WeaponPrimary): the bag index in the Equipped location. An item's ItemSlot
  (Item2Type.itemSlotId, e.g. 20 WeaponPrimary) says which indexes it fits:
  the bits set in the ItemSlot's `equippedSlotFlags`.
  """

  alias BezgelorData.Store

  # EquippedItem indexes whose item shows on the character model
  # (NexusForever Inventory.IsVisualItemSlot): Chest, Legs, Head, Shoulder,
  # Feet, Hands, WeaponPrimary. The Tool slot (6) is added here: a gathering tool
  # is held in the hand (designed-values.md, report 1340).
  @visual [0, 1, 2, 3, 4, 5, 6, 16]

  @doc "Lowest EquippedItem index an ItemSlot id can be equipped into."
  @spec from_item_slot(non_neg_integer()) :: {:ok, non_neg_integer()} | :error
  def from_item_slot(item_slot_id) do
    case indexes(item_slot_id) do
      [index | _] -> {:ok, index}
      [] -> :error
    end
  end

  @doc "Every EquippedItem index an ItemSlot id can be equipped into, ascending."
  @spec indexes(non_neg_integer()) :: [non_neg_integer()]
  def indexes(item_slot_id) do
    case Store.get(:item_slots, item_slot_id) do
      {:ok, item_slot} ->
        flags = Map.get(item_slot, :equippedSlotFlags) || 0
        for i <- 0..31, Bitwise.band(flags, Bitwise.bsl(1, i)) != 0, do: i

      :error ->
        []
    end
  end

  @doc "Does an item at this EquippedItem index show on the model?"
  @spec visual?(non_neg_integer()) :: boolean()
  def visual?(index), do: index in @visual

  @doc """
  Item visuals `{item_slot_id, display_id}` of equipped items (maps with
  `:item_id` and `:slot`, the EquippedItem index), as NexusForever
  `Inventory.GetItemVisuals`: items in visual slots, keyed by the item's
  ItemSlot, with a display id (ItemDisplaySourceEntry-resolved).
  """
  @spec visuals([map()]) :: [{non_neg_integer(), non_neg_integer()}]
  def visuals(equipped_items) do
    for {item_slot, display_id, _colour_set_id, _dye_data} <- coloured_visuals(equipped_items),
        do: {item_slot, display_id}
  end

  @doc """
  The same visuals as `{item_slot_id, display_id, colour_set_id, dye_data}`, undyed: the colour
  set is the item's own (Item2 `itemColorSetId`), its model's default colours. The client takes
  them from the message alone (`BezgelorProtocol.Appearance`).
  """
  @spec coloured_visuals([map()]) :: [BezgelorProtocol.Appearance.visual()]
  def coloured_visuals(equipped_items) do
    for %{slot: index, item_id: item_id} <- equipped_items,
        visual?(index),
        item_slot = Store.get_item_slot(item_id),
        is_integer(item_slot) and item_slot > 0,
        display_id = Store.get_item_display_id(item_id),
        display_id > 0,
        do: {item_slot, display_id, Store.get_item_color_set_id(item_id), 0}
  end

  @doc "EquippedItem index of the primary weapon."
  def weapon_primary, do: 16
end
