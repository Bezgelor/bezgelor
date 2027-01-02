defmodule BezgelorWorld.DayOne.ScenarioKit do
  @moduledoc """
  The gear of a scenario start. A scenario (`DAY_ONE_START_AT`: a drill, or a segment of a levelling
  lane) creates a veteran-start character (the level 3 start kit) and sets its level with the GM command
  `character level N`; nothing in that gives it the gear a player of level N has earned, so a level 12
  segment would fight in level 3 clothes. In the levelling gear mode the bot therefore applies this kit
  once, after the level is set and before the first quest. `DAY_ONE_GEAR=overkill` (`Gear`) is a different
  question and does not use it.

  The rule (`select/4`, pure over the item rows, deterministic, no stats beyond what the items carry):

    * the slots are the ones the class wears: the six armor slots of its armor weight (chest, legs, head,
      shoulder, feet, hands), its primary weapon, and the four support slots (shield, weapon attachment,
      support system, implant);
    * per slot the candidates are items of the slot's Item2 type, quality Average or Good (ids 2 and 3,
      white and green: what levelling yields; no blue or better), wearable by the class
      (`BezgelorCore.ItemClass.allows?/2` on `class_required`), without a race or faction requirement, with a required level in `level-3..level`
      (widened to `level-6..level` when that is empty). Items of required level 0 are not candidates
      (they are test and event items, not levelling gear);
    * the choice prefers an item a player can get (a quest reward or sold by a vendor: the `obtainable` set),
      then the highest power level, then the highest quality, then the lowest item id. (A preference, not a
      gate: at these qualities and levels few quest or vendor items fall in the window.)

  A level at or below the veteran start level (3) selects nothing.

  The bot gives the items through the server paths a player uses: `item add` (a tester command, counted as
  a setup command) puts each into the bags, then the same ClientItemMove it sends for an upgrade equips it
  (`moves/2` pairs the kit with the bag items).
  """

  alias BezgelorCore.ItemClass
  alias BezgelorData.Store

  @start_level 3
  @window 3
  @wide_window 6
  @qualities [2, 3]

  # Class ids (Class.json): 1 Warrior, 2 Engineer, 3 Esper, 4 Medic, 5 Stalker, 7 Spellslinger.
  # Item2Type: the six armor types of a weight (chest, legs, head, shoulder, feet, hands) and the class weapon,
  # the same tables as `EncounterSim.Kit`.
  @heavy [15, 16, 17, 18, 19, 20]
  @medium [8, 9, 10, 11, 12, 13]
  @light [1, 2, 3, 4, 5, 6]
  @armor %{1 => @heavy, 2 => @heavy, 4 => @medium, 5 => @medium, 3 => @light, 7 => @light}
  @weapon %{1 => 51, 2 => 204, 3 => 46, 4 => 79, 5 => 48, 7 => 45}
  # EquippedItem indexes: armor 0-5, WeaponPrimary 16, and the support slots (the bit of the item slot's
  # equippedSlotFlags): Item2 type 53 shield -> 15, 298 weapon attachment -> 7, 299 support system -> 8,
  # 301 implant -> 10.
  @weapon_slot 16
  @support [{53, 15}, {298, 7}, {299, 8}, {301, 10}]

  @doc "The level a veteran-start character begins at."
  def start_level, do: @start_level

  @doc """
  The slots of a class as `[{item2_type, equipped_index}]`: armor, then the weapon, then the support
  slots. `[]` for a class with no gear table.
  """
  @spec slots(non_neg_integer()) :: [{non_neg_integer(), non_neg_integer()}]
  def slots(class) do
    case Map.get(@armor, class) do
      nil ->
        []

      armor ->
        Enum.with_index(armor, fn type, index -> {type, index} end) ++
          [{Map.fetch!(@weapon, class), @weapon_slot}] ++ @support
    end
  end

  @doc """
  The kit for `class` at `level` from `items` (maps with `:id`, `:type_id`, `:quality_id`, `:power_level`,
  `:required_level`, `:class_required` and optionally `:race_required`, `:faction_required`): a list of
  `%{item_id, slot, type_id, quality_id, power_level, required_level}` in slot order. Empty at or below
  the veteran start level and for a class without a table.
  """
  @spec select(non_neg_integer(), non_neg_integer(), [map()], MapSet.t()) :: [map()]
  def select(class, level, items, obtainable \\ MapSet.new())

  def select(class, level, items, obtainable) when is_integer(level) and level > @start_level do
    wanted = slots(class)
    types = MapSet.new(wanted, &elem(&1, 0))

    by_type =
      items
      |> Enum.filter(&(&1.type_id in types and eligible?(&1, class)))
      |> Enum.group_by(& &1.type_id)

    for {type, slot} <- wanted, item = pick(Map.get(by_type, type, []), level, obtainable), item != nil do
      %{
        item_id: item.id,
        slot: slot,
        type_id: type,
        quality_id: item.quality_id,
        power_level: item.power_level || 0,
        required_level: item.required_level
      }
    end
  end

  def select(_class, _level, _items, _obtainable), do: []

  defp eligible?(item, class) do
    item.quality_id in @qualities and ItemClass.allows?(item.class_required, class) and
      (Map.get(item, :race_required) || 0) == 0 and (Map.get(item, :faction_required) || 0) == 0 and
      (item.required_level || 0) > 0
  end

  defp pick(candidates, level, obtainable) do
    in_window = fn window ->
      Enum.filter(candidates, &(&1.required_level in max(level - window, 1)..level))
    end

    case in_window.(@window) do
      [] -> in_window.(@wide_window)
      found -> found
    end
    |> Enum.max_by(&{MapSet.member?(obtainable, &1.id), &1.power_level || 0, &1.quality_id, -&1.id}, fn -> nil end)
  end

  @doc "`select/4` over the server's item table (cached per class and level for the life of the node)."
  @spec for_character(non_neg_integer(), non_neg_integer()) :: [map()]
  def for_character(class, level) do
    key = {__MODULE__, class, level}

    case :persistent_term.get(key, nil) do
      nil ->
        kit = select(class, level, Store.list(:items), obtainable())
        :persistent_term.put(key, kit)
        kit

      kit ->
        kit
    end
  end

  # Item ids a player can get: quest reward items (reward type 1) and vendor stock.
  defp obtainable do
    key = {__MODULE__, :obtainable}

    case :persistent_term.get(key, nil) do
      nil ->
        quest = for r <- Store.list(:quest_rewards), r.quest2RewardTypeId == 1, do: r.objectId
        vendor = for v <- Store.list(:vendor_inventories), i <- v.items, do: i.item_id
        set = MapSet.new(quest ++ vendor)
        :persistent_term.put(key, set)
        set

      set ->
        set
    end
  end

  @doc "The kit as the report records it: `\"<item id>@<slot>\"` strings, in slot order."
  @spec label([map()]) :: [String.t()]
  def label(kit), do: Enum.map(kit, &"#{&1.item_id}@#{&1.slot}")

  @doc """
  The kit entries whose item is in the bags, as `{entry, bag_slot}` (one bag item per entry, the lowest
  bag slot first). `bag` is `[%{item_id, slot}]`.
  """
  @spec moves([map()], [map()]) :: [{map(), non_neg_integer()}]
  def moves(kit, bag) do
    {moves, _} =
      Enum.reduce(kit, {[], bag}, fn entry, {acc, left} ->
        case left |> Enum.filter(&(&1.item_id == entry.item_id)) |> Enum.min_by(& &1.slot, fn -> nil end) do
          nil -> {acc, left}
          found -> {acc ++ [{entry, found.slot}], List.delete(left, found)}
        end
      end)

    moves
  end
end
