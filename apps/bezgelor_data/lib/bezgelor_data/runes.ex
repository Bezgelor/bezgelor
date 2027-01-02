defmodule BezgelorData.Runes do
  @moduledoc """
  Runes and rune slots (pure, from the client's tables).

  **Elements.** The client's rune slot types are the crafting groups' numbers:
  Air 1, Water 2, Earth 3, Fire 4, Logic 5, Life 6, Fusion 7 (3 bits in an
  item's RandomGlyphData; `Item.CodeEnumRuneType` and the network `RuneType`
  number them 7 to 13, the same order). A rune item's element is its Item2Type
  (reference): "Fire Rune - Basic" (352-358) and "- Set" (419-425) are single
  elements, "Steam Rune" and the other fifteen combinations (404-418, 426-441)
  fit either of their two elements, and a "Fusion Rune" fits any slot. The
  element is read from the type's id (`@type_elements`), never from its name,
  so the language of the server's text table does not matter.

  **Slots.** `ItemQuality` gives each quality `defaultRunes` and `maxRunes`
  (Good 1 and 2 up to Artifact 5 and 6; reference); a few dozen dungeon items
  carry fixed sockets (Item2.itemRuneInstanceId -> ItemRuneInstance, e.g.
  Life, Logic, Fusion); a slot the maker adds can be any element. Which
  elements a drop's own default slots have is not in a table (the
  ItemRuneSlotRandomization table is empty in this client): they are drawn at
  random, deterministically from the item's id, once (designed). A copy with
  a level of its own (`BezgelorData.ScaledItems.row/2`) has at most 3, whatever
  its quality (`add_limit/1`).
  """

  alias BezgelorData.Store

  @air 1
  @water 2
  @earth 3
  @fire 4
  @logic 5
  @life 6
  @fusion 7

  @rune_family 33
  @gear_families [1, 2, 26]
  @min_quality 3
  @max_slots 8

  # Item2Type -> the elements a rune of that type fits. Single elements, in the
  # order fire, water, earth, air, life, logic, fusion: 352-358 ("- Basic") and
  # 419-425 ("- Set"). Combinations, in the order below: 404-418 and 426-441
  # (432 is not a rune type).
  @single_order [@fire, @water, @earth, @air, @life, @logic, @fusion]
  @combo_order [
    [@fire, @water],
    [@fire, @earth],
    [@fire, @air],
    [@fire, @life],
    [@fire, @logic],
    [@water, @earth],
    [@water, @air],
    [@water, @life],
    [@water, @logic],
    [@earth, @air],
    [@earth, @life],
    [@earth, @logic],
    [@air, @life],
    [@air, @logic],
    [@life, @logic]
  ]
  @type_elements Map.new(
                   Enum.zip(352..358, @single_order) ++
                     Enum.zip(419..425, @single_order) ++
                     Enum.zip(404..418, @combo_order) ++
                     Enum.zip(Enum.to_list(426..431) ++ Enum.to_list(433..441), @combo_order),
                   fn
                     {type, [_, _] = pair} -> {type, pair}
                     {type, 7} -> {type, Enum.to_list(1..7)}
                     {type, element} -> {type, [element]}
                   end
                 )

  @doc "Element numbers: `%{air: 1, ..., fusion: 7}`."
  def elements,
    do: %{
      air: @air,
      water: @water,
      earth: @earth,
      fire: @fire,
      logic: @logic,
      life: @life,
      fusion: @fusion
    }

  @doc "The most rune slots the message carries."
  def max_slots, do: @max_slots

  @doc "The element name of a slot type (for logs and the portal)."
  def element_name(type), do: Enum.at(~w(none air water earth fire logic life fusion), type, "?")

  # -- runes ------------------------------------------------------------------------------

  @doc """
  The elements a rune item fits, or nil when the item is not a rune: a single
  element, two for a combination rune, every element for a Fusion rune.
  """
  @spec rune_elements(non_neg_integer()) :: [1..7] | nil
  def rune_elements(item_id) do
    case Store.get(:items, item_id) do
      {:ok, %{family_id: @rune_family, type_id: type}} -> Map.get(@type_elements, type)
      _ -> nil
    end
  end

  # Item2Type "Fusion Rune - Basic": its 220 runes are the ones with a special (Item2.itemSpecialId00).
  @special_type 358

  @doc "Does a rune item have a special of its own (Full Strength, Shredder, ...)?"
  @spec special?(non_neg_integer()) :: boolean()
  def special?(item_id),
    do:
      match?(
        {:ok, %{family_id: @rune_family, type_id: @special_type}},
        Store.get(:items, item_id)
      )

  @doc "Does a rune item count towards a rune set (its rune instance names a set and its power)?"
  @spec set?(non_neg_integer()) :: boolean()
  def set?(item_id) do
    with {:ok, %{itemRuneInstanceId: id}} <- Store.get(:item_rune_links, item_id),
         {:ok, instance} <- Store.get(:item_rune_instances, id) do
      (Map.get(instance, :itemSetId) || 0) > 0 and (Map.get(instance, :itemSetPower) || 0) > 0
    else
      _ -> false
    end
  end

  @doc """
  May a rune go on an item that has `others` installed? As the client's list of runes for a slot has it
  (`CraftingLib.GetValidRuneItems`, 0x14059ccb0): a set rune is there once per item, of the runes with a special there
  is one per item, and any other rune goes in as often as it fits.
  """
  @spec allowed_with?(non_neg_integer(), [non_neg_integer()]) :: boolean()
  def allowed_with?(rune, others) do
    cond do
      set?(rune) -> rune not in others
      special?(rune) -> not Enum.any?(others, &special?/1)
      true -> true
    end
  end

  @doc "Does a rune fit a slot of `slot_type`? A Fusion slot takes any rune, any slot takes a Fusion rune."
  @spec fits?([1..7], 1..7) :: boolean()
  def fits?(_rune_elements, @fusion), do: true
  def fits?(rune_elements, slot_type), do: @fusion in rune_elements or slot_type in rune_elements

  # -- items ------------------------------------------------------------------------------

  @doc "The fixed sockets of an item (slot types 1-7) from its ItemRuneInstance, or nil."
  @spec fixed_sockets(non_neg_integer()) :: [1..7] | nil
  def fixed_sockets(item_id) do
    with {:ok, %{itemRuneInstanceId: id}} <- Store.get(:item_rune_links, item_id),
         {:ok, instance} <- Store.get(:item_rune_instances, id),
         true <- instance.definedSocketCount > 0 do
      for i <- 0..(instance.definedSocketCount - 1),
          type = Map.get(instance, :"definedSocketType0#{i}", 0),
          type >= 7,
          do: type - 6
    else
      _ -> nil
    end
  end

  @doc "Can the item carry rune slots of its own (equippable armour and weapons of good quality or better)?"
  @spec gear?(map()) :: boolean()
  def gear?(%{family_id: family, quality_id: quality, type_id: type})
      when family in @gear_families and quality >= @min_quality do
    with {:ok, %{itemSlotId: slot}} <- Store.get(:item_types, type),
         {:ok, %{equippedSlotFlags: flags}} <- Store.get(:item_slots, slot) do
      flags != 0
    else
      _ -> false
    end
  end

  def gear?(_), do: false

  @doc """
  The most rune slots an item can have: its quality's `maxRunes`, or the limit of a
  copy with a level of its own (never fewer than its fixed sockets); 0 for an item
  that cannot carry runes.
  """
  @spec max_for(map()) :: non_neg_integer()
  def max_for(%{id: id} = item) do
    fixed = fixed_sockets(id) || []

    if fixed != [] or gear?(item) do
      most =
        scaled_limit(item) ||
          Map.get(Store.get(:item_qualities, item.quality_id) |> ok_or(%{}), :maxRunes, 0)

      min(max(most, length(fixed)), @max_slots)
    else
      0
    end
  end

  @doc """
  The most slots "add rune slot" may reach, as the client's own limit function
  computes it (WildStar64.exe 16042, `0x14040efb0`, traced 2026-11-30, bez-x8q7):
  the item's rune instance's `socketCountMax` when it is non-zero, else its
  quality's `maxRunes`, plus one when the item's flags have bit 12 (`0x1000`; no
  item in this client's Item2 has it), at most 8. Fixed sockets do not lower it:
  the Rune Rundown shoulders (one fixed Life socket, instance 139 with
  `socketCountMax` 0, quality 3 with `maxRunes` 2) may add one slot, which the
  client offers. 0 for an item that cannot carry runes (`max_for/1` is 0).

  A copy with a level of its own (Item2 flag 0x100000 and a level sent with it,
  `scaled?` in `BezgelorData.ScaledItems.row/2`) has a limit of its own there
  (`0x14040f09f`-`0x14040f0ca`): GameFormula 2382 `dataint03` (3), whatever its
  quality. Seen in the client: a Superb copy has 3 slots and no "add" button.
  """
  @spec add_limit(map()) :: non_neg_integer()
  def add_limit(%{id: id} = item) do
    if max_for(item) == 0 do
      0
    else
      min(scaled_limit(item) || quality_limit(item, id), @max_slots)
    end
  end

  defp quality_limit(item, id) do
    base =
      case rune_instance(id) do
        %{socketCountMax: max} when is_integer(max) and max > 0 -> max
        _ -> Map.get(Store.get(:item_qualities, item.quality_id) |> ok_or(%{}), :maxRunes, 0)
      end

    flag = if Bitwise.band(Map.get(item, :flags) || 0, 0x1000) != 0, do: 1, else: 0
    base + flag
  end

  # The client falls back on 3 as well, without the formula (`0x14040f0c5`).
  defp scaled_limit(%{scaled?: true}) do
    case Store.get_game_formula(2382) do
      {:ok, %{dataint03: limit}} -> limit
      _ -> 3
    end
  end

  defp scaled_limit(_item), do: nil

  @doc """
  The slots the client counts for an item before any slot was bought: its rune instance's
  `definedSocketCount` (an item with an instance), else its quality's `defaultRunes`, plus one for
  item flag bit 12, at most `add_limit/1` (the client's limit function `0x14040efb0`: A =
  that count, B = the add limit, A = min(A, B)). The client's slot count is
  `min(min(A + RandomGlyphData bits 3-5, B) + bits 0-2, B)` (0x14040cff6-0x14040d034), so a slot
  the player bought must be sent as one more in bits 3-5; the types and installed runes alone
  do not make the client draw it (bez-x8q7).
  """
  @spec base_slots(map()) :: non_neg_integer()
  def base_slots(%{id: id} = item) do
    base =
      case rune_instance(id) do
        %{definedSocketCount: n} when is_integer(n) -> n
        _ -> Map.get(Store.get(:item_qualities, item.quality_id) |> ok_or(%{}), :defaultRunes, 0)
      end

    flag = if Bitwise.band(Map.get(item, :flags) || 0, 0x1000) != 0, do: 1, else: 0
    min(base + flag, add_limit(item))
  end

  @doc """
  May an item with `slot_count` slots get one more? The client's add check compares
  the slot count, less the slots that do not count toward the limit (RandomGlyphData
  bits 0-2, `free`; this server sends 0), with `add_limit/1`, unsigned: more free
  slots than slots never allows an add.
  """
  @spec may_add_slot?(map(), non_neg_integer(), non_neg_integer()) :: boolean()
  def may_add_slot?(item, slot_count, free \\ 0) do
    slot_count >= free and slot_count - free < add_limit(item)
  end

  defp rune_instance(item_id) do
    with {:ok, %{itemRuneInstanceId: id}} <- Store.get(:item_rune_links, item_id),
         {:ok, instance} <- Store.get(:item_rune_instances, id) do
      instance
    else
      _ -> nil
    end
  end

  @doc """
  The slot types a fresh item has: its fixed sockets, or its quality's
  `defaultRunes` slots of random elements (never Fusion), drawn from `seed`
  (the item's database id, so the same item always has the same slots).

  Instance 140 (the 180 items of the Genetic Archives) counts five sockets and names the type
  of the first only, Fusion: the other four are drawn too. The client counts all five
  (`base_slots/1`), and a slot without a type is an error in its rune window.
  """
  @spec default_slots(map(), integer()) :: [1..7]
  def default_slots(%{id: id} = item, seed) do
    case fixed_sockets(id) do
      [_ | _] = fixed ->
        fixed ++ random_types(id, seed, base_slots(item) - length(fixed))

      _ ->
        if gear?(item) do
          # The client's own count: the item's rune instance's `definedSocketCount` (items 90178-90183 have an
          # instance of two untyped sockets), else the quality's `defaultRunes` (as `base_slots/1`).
          count =
            case rune_instance(id) do
              %{definedSocketCount: n} when is_integer(n) -> n
              _ -> Map.get(Store.get(:item_qualities, item.quality_id) |> ok_or(%{}), :defaultRunes, 0)
            end

          random_types(id, seed, min(count, scaled_limit(item) || count))
        else
          []
        end
    end
  end

  defp random_types(item_id, seed, count) do
    s = :rand.seed_s(:exsss, {seed, item_id, 17})

    {types, _} =
      Enum.map_reduce(List.duplicate(nil, max(count, 0)), s, fn _, s -> :rand.uniform_s(6, s) end)

    types
  end

  @doc """
  The slot types of an item and the rune in each (0 for none): the saved ones (`%{"slots" => types,
  "installed" => runes}`), else its `default_slots/2`. An item with sockets of its own (instance 140) that was
  saved with fewer slots than the client counts has the missing ones as a fresh item has them.
  """
  @spec slots(map(), integer(), map() | nil) :: {[1..7], [non_neg_integer()]}
  def slots(item, seed, saved) do
    {slots, installed} =
      case saved do
        %{"slots" => slots, "installed" => installed} -> {slots, installed}
        _ -> {[], []}
      end

    full = if slots == [] or fixed_sockets(item.id) != nil, do: default_slots(item, seed), else: []
    missing = Enum.drop(full, length(slots))
    {slots ++ missing, installed ++ List.duplicate(0, length(missing))}
  end

  defp ok_or({:ok, v}, _), do: v
  defp ok_or(_, default), do: default
end
