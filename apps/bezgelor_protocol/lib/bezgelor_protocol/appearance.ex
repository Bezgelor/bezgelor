defmodule BezgelorProtocol.Appearance do
  @moduledoc """
  How a worn costume changes what other players see (NexusForever
  `Player.AddVisual` + `Costume.GetItemVisual`), and the dye wire format.

  A costume has seven slots, in the client's order: 0 Chest, 1 Legs, 2 Head,
  3 Shoulder, 4 Feet, 5 Hands, 6 Weapon (ItemSlot 1, 2, 3, 4, 5, 6 and 20).
  Each holds an Item2 (or nothing) and packed dye ramps; the costume's
  visibility mask has bit n set when slot n is shown.

  The visuals a player shows are the equipped gear's (keyed by ItemSlot) with the
  costume laid over them, slot by slot:

    * a costume item with a display replaces the gear visual of its ItemSlot, with
      the costume's dyes, and is shown even where nothing is equipped;
    * a **hidden** slot (mask bit clear) shows nothing, whatever the gear or the
      costume item;
    * an empty, shown slot keeps the equipped gear. **Deviation from NexusForever:**
      the slot's dyes still apply to that gear (the client's costume editor
      prices and lets you dye the equipped piece through an empty slot; NexusForever
      drops those dyes).

  With no costume worn the gear shows as it is.

  `dye_data` packs three DyeColorRamp `rampIndex` values (10 bits each) and a flag
  in the top bit (NexusForever `CostumeItem.GenerateDyeData`):
  `0x80000000 | ramp2 << 20 | ramp1 << 10 | ramp0`. Zero means undyed.

  `colour_set_id` is the item's ItemColorSet, the default colours of its model. A visual names no
  item, so the client cannot look the set up: an undyed piece, and each undyed channel of a dyed
  one, gets the colours of the set in the message (ServerEntityCreate 0x140458de7,
  ServerEntityVisualUpdate 0x1403dbc6b). With 0 an undyed piece gets those of the ItemDisplay row
  (0x1401e4bad), which is without a set for every item that has one of its own, and the undyed
  channels of a dyed one stay empty. In the character list the client fills in an undyed piece
  only (0x140020334): `fill_dye/2`.
  """

  import Bitwise

  alias BezgelorData.Store

  @slots 7

  # costume slot => ItemSlot id
  @item_slots %{0 => 1, 1 => 2, 2 => 3, 3 => 4, 4 => 5, 5 => 6, 6 => 20}
  @costume_slots Map.new(@item_slots, fn {k, v} -> {v, k} end)

  @type visual :: {non_neg_integer(), non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @doc "Costume slots per costume."
  def slot_count, do: @slots

  @doc "The ItemSlot id of a costume slot (0..6)."
  @spec item_slot(0..6) :: non_neg_integer()
  def item_slot(costume_slot), do: Map.fetch!(@item_slots, costume_slot)

  @doc "The costume slot of an ItemSlot id, or nil (the item can't be in a costume)."
  @spec costume_slot(non_neg_integer()) :: 0..6 | nil
  def costume_slot(item_slot), do: Map.get(@costume_slots, item_slot)

  @doc "Pack three ramp indexes into the dye value; all zero packs to 0 (no dye)."
  @spec pack_dye_data([non_neg_integer()]) :: non_neg_integer()
  def pack_dye_data([0, 0, 0]), do: 0

  def pack_dye_data([r0, r1, r2]) do
    0x8000_0000 ||| (r2 &&& 0x3FF) <<< 20 ||| (r1 &&& 0x3FF) <<< 10 ||| (r0 &&& 0x3FF)
  end

  @doc "The three ramp indexes of a packed dye value."
  @spec unpack_dye_data(non_neg_integer()) :: [non_neg_integer()]
  def unpack_dye_data(0), do: [0, 0, 0]
  def unpack_dye_data(data), do: [data &&& 0x3FF, data >>> 10 &&& 0x3FF, data >>> 20 &&& 0x3FF]

  @doc """
  A dye with its undyed channels in the colours of the set, as the client mixes the two in the
  world. A value without the flag in the top bit is no dye and stays as it is.
  """
  @spec fill_dye(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def fill_dye(dye_data, colour_set_id) when dye_data < 0x8000_0000 or colour_set_id == 0,
    do: dye_data

  def fill_dye(dye_data, colour_set_id) do
    dye_data
    |> unpack_dye_data()
    |> Enum.zip(Store.get_color_set_ramps(colour_set_id))
    |> Enum.map(fn {ramp, default} -> if ramp == 0, do: default, else: ramp end)
    |> pack_dye_data()
  end

  @doc """
  The visuals a player shows: `gear` (`{item_slot, display_id, colour_set_id, dye_data}`
  of the equipped items) with `costume` laid over them. `costume` is a
  `BezgelorDb.Costumes` costume (`%{visibility_mask, items}`) or nil.
  """
  @spec apply_costume([visual()], map() | nil) :: [visual()]
  def apply_costume(gear, nil), do: gear

  def apply_costume(gear, %{visibility_mask: mask, items: items}) do
    Enum.reduce(0..(@slots - 1), gear, fn costume_slot, visuals ->
      item_slot = item_slot(costume_slot)
      piece = Map.get(items, costume_slot, %{})
      visible? = (mask &&& 1 <<< costume_slot) != 0

      cond do
        not visible? -> List.keydelete(visuals, item_slot, 0)
        piece_display(piece) > 0 -> put_visual(visuals, piece_visual(item_slot, piece))
        true -> dye_gear(visuals, item_slot, Map.get(piece, :dye_data, 0))
      end
    end)
  end

  @doc "The display id of a costume piece (0 when empty or the item has none)."
  @spec piece_display(map()) :: non_neg_integer()
  def piece_display(%{item2_id: item_id}) when is_integer(item_id) and item_id > 0,
    do: Store.get_item_display_id(item_id)

  def piece_display(_), do: 0

  defp piece_visual(item_slot, piece) do
    {item_slot, piece_display(piece), Store.get_item_color_set_id(piece.item2_id),
     Map.get(piece, :dye_data, 0)}
  end

  # Replace the visual of the same ItemSlot, or add it (keeps the order of the others).
  defp put_visual(visuals, {slot, _, _, _} = visual) do
    if List.keymember?(visuals, slot, 0),
      do: List.keyreplace(visuals, slot, 0, visual),
      else: visuals ++ [visual]
  end

  defp dye_gear(visuals, _slot, 0), do: visuals

  defp dye_gear(visuals, slot, dye_data) do
    case List.keyfind(visuals, slot, 0) do
      {^slot, display, colour_set, _dye} -> List.keyreplace(visuals, slot, 0, {slot, display, colour_set, dye_data})
      nil -> visuals
    end
  end

  @doc """
  The worn costume of a character (`BezgelorDb.WornCache`), or nil. Never raises: a
  database hiccup shows the plain gear.
  """
  @spec worn_costume(integer() | nil) :: map() | nil
  def worn_costume(character_id) when is_integer(character_id) do
    BezgelorDb.WornCache.costume(character_id)
  rescue
    _ -> nil
  catch
    :exit, _ -> nil
  end

  def worn_costume(_), do: nil
end
