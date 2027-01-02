defmodule BezgelorWorld.DayOne.Bags do
  @moduledoc """
  How the day-one bot looks after its bags, as a careful player would: pure decisions over the
  stored items (`BezgelorDb.Schema.InventoryItem` rows or maps with `:item_id, :slot, :quantity`),
  which the bot carries out through the client's own messages.

    * `bag_moves/3`: the bags in the inventory worth equipping (EquippedItem Bag0-3, 17-20): into
      an empty bag slot, or in place of a smaller bag when the inventory can take the smaller one
      back.
    * `reward_slots/2`: how many free slots a turn-in's item rewards can take (the server refuses a
      turn-in the bags cannot hold, `BezgelorWorld.Zone.PlayerQuests`).
    * `candidates/3`: what may go to make room, in the order a player gives things up: junk
      (quality 1), then gear it can't use (another class, another armour or weapon proficiency) or
      that is no better than what it wears, then the cheapest common items (quality 2).

  Never offered: quest items (Item2Family 24: 103 of the 108 items Quest2 pushes on accept), items
  that start or are used by a quest (Item2 `quest2IdActivation` / `quest2IdActivationRequired`),
  items an active quest needs (pushed on accept, quest-gated activation items, CollectItem and
  ObtainSchematic objectives), bags worth equipping and anything equipped (bags included).
  Currency is not an item on this server (`character_currencies`), so it is never in the bags.
  """

  alias BezgelorCore.ItemClass
  alias BezgelorData.{Loot, Store}
  alias BezgelorWorld.Quest.Info

  # EquippedItem Bag0-Bag3.
  @bag_slots 17..20
  @quest_family 24
  @junk_quality 1
  @common_quality 2

  # -- bags ------------------------------------------------------------------------------

  @doc """
  Bag moves worth making, `[{bag_item, equipped_slot}]`: each bag in the inventory, biggest first,
  goes into an empty bag slot, else replaces the smallest equipped bag that is smaller, when the
  inventory has room for the smaller bag's slots once it leaves (the server refuses a swap that
  would leave items without a slot, `BezgelorWorld.Inventory.can_move_item/4`). `free` is the
  inventory's free slots now.
  """
  @spec bag_moves([map()], [map()], integer()) :: [{map(), non_neg_integer()}]
  def bag_moves(bag_items, equipped_items, free) do
    equipped = for i <- equipped_items, i.slot in @bag_slots, into: %{}, do: {i.slot, i}

    bag_items
    |> Enum.filter(&equippable_bag?/1)
    |> Enum.sort_by(&(-bag_size(&1)))
    |> Enum.reduce({[], equipped, free}, fn bag, {moves, equipped, free} ->
      empty = Enum.find(@bag_slots, &(not Map.has_key?(equipped, &1)))

      smallest =
        equipped
        |> Map.values()
        |> Enum.min_by(&bag_size/1, fn -> nil end)

      cond do
        empty != nil ->
          # The bag leaves its slot and its own size joins the inventory.
          {[{bag, empty} | moves], Map.put(equipped, empty, bag), free + 1 + bag_size(bag)}

        smallest != nil and bag_size(bag) > bag_size(smallest) and
            free - bag_size(smallest) >= 0 ->
          {[{bag, smallest.slot} | moves], Map.put(equipped, smallest.slot, bag),
           free + bag_size(bag) - bag_size(smallest)}

        true ->
          {moves, equipped, free}
      end
    end)
    |> elem(0)
    |> Enum.reverse()
  end

  @doc "Is this an inventory bag (Item2Family flag Bag) that fits an EquippedItem bag slot?"
  @spec equippable_bag?(map()) :: boolean()
  def equippable_bag?(%{item_id: item_id}) do
    info = BezgelorWorld.Inventory.item_info(item_id)
    info.bag? and Enum.any?(@bag_slots, &(Bitwise.band(info.slot_flags, Bitwise.bsl(1, &1)) != 0))
  end

  @doc "A bag's size: the stored `max_stack` when equipped, else the item's MaxStackCount."
  @spec bag_size(map()) :: non_neg_integer()
  def bag_size(%{max_stack: n}) when is_integer(n) and n > 1, do: n
  def bag_size(%{item_id: item_id}), do: BezgelorWorld.Inventory.item_info(item_id).max_stack

  # -- turn-in rewards -------------------------------------------------------------------

  @doc """
  The free slots a turn-in's item rewards can take: every fixed item reward (Quest2Reward flags 0)
  and the chosen one (`choice`, a Quest2Reward id, 0 for none), each as many stacks as its count
  needs. A reward that would stack onto one already held is still counted: making a slot too many
  is cheaper than a refused turn-in.
  """
  @spec reward_slots(Info.t() | nil, non_neg_integer()) :: non_neg_integer()
  def reward_slots(nil, _choice), do: 0

  def reward_slots(info, choice) do
    rewards = Map.values(info.rewards)
    fixed = Enum.filter(rewards, &(Map.get(&1, :flags, 0) == 0))

    chosen =
      Enum.filter(rewards, &(&1.id == choice and choice != 0 and Map.get(&1, :flags, 0) != 0))

    (fixed ++ chosen)
    |> Enum.filter(&(Map.get(&1, :quest2RewardTypeId) == 1))
    |> Enum.map(fn r ->
      info = BezgelorWorld.Inventory.item_info(r.objectId)
      count = max(Map.get(r, :objectAmount, 1) || 1, 1)
      per_stack = if info.stackable?, do: info.max_stack, else: 1
      div(count + per_stack - 1, per_stack)
    end)
    |> Enum.sum()
  end

  # -- what may go -----------------------------------------------------------------------

  @doc """
  Item ids the active quests need: items pushed on accept, the quest-gated items their objectives
  are done with, and the items CollectItem / ObtainSchematic objectives count. `infos` are the
  active quests' `BezgelorWorld.Quest.Info` (nil entries are skipped).
  """
  @spec needed_items([Info.t() | nil]) :: MapSet.t()
  def needed_items(infos) do
    for info <- infos, info != nil, reduce: MapSet.new() do
      acc ->
        pushed = for {id, _} <- Info.pushed_items(info), do: id
        activation = Info.activation_items(info)
        collected = Enum.flat_map(info.objectives, &Info.collect_items/1)
        acc |> MapSet.union(MapSet.new(pushed ++ activation ++ collected))
    end
  end

  @doc """
  Is an item one that must never be discarded or sold (see the moduledoc)? `active` are the ids of
  the player's active quests: an item whose only quests are finished may go once no active quest
  needs it (revision 7).
  """
  @spec protected?(non_neg_integer(), MapSet.t(), MapSet.t()) :: boolean()
  def protected?(item_id, needed, active \\ MapSet.new()) do
    if MapSet.member?(needed, item_id) do
      true
    else
      case Store.get(:items, item_id) do
        {:ok, item} ->
          quests = activation_quests(item_id)

          cond do
            quests != [] -> Enum.any?(quests, &MapSet.member?(active, &1))
            item.family_id == @quest_family -> true
            true -> false
          end

        # An item we know nothing about is not ours to throw away.
        :error ->
          true
      end
    end
  end

  # The quests an item's activation belongs to (Item2 quest2IdActivation / ...Required).
  defp activation_quests(item_id) do
    [Store.item_quest_activation(item_id), Store.item_quest_activation_required(item_id)]
    |> Enum.reject(&(&1 in [0, nil]))
  end

  # An item a quest no longer active hands out (revision 7): worth less than gear, more than
  # nothing, and never an active quest's.
  defp finished_quest_item?(item_id, ctx) do
    quests = activation_quests(item_id)

    quests != [] and not Enum.any?(quests, &MapSet.member?(ctx.active, &1)) and
      not MapSet.member?(ctx.needed, item_id)
  end

  @doc """
  What may go to make room, in order, as `[{tier, item}]`: tier 1 junk (quality 1); tier 2 quality
  3+ non-gear the quests don't use, then gear the character can't use or that is no better than
  what it wears (and bags no bigger than any it wears when no bag slot is free); tier 3 items of
  finished quests nothing active needs, then common items (quality 2), cheapest first. Within a
  tier the cheapest go first too. `ctx`: `:class`, `:level`, `:needed` (`needed_items/1`),
  `:active` (the active quest ids). `equipped` are the equipped items.
  """
  @spec candidates([map()], [map()], map()) :: [{1 | 2 | 3, map()}]
  def candidates(bag_items, equipped_items, ctx) do
    worn = for i <- equipped_items, into: %{}, do: {i.slot, i}

    bag_items
    |> Enum.reject(&protected?(&1.item_id, ctx.needed, Map.get(ctx, :active, MapSet.new())))
    |> Enum.flat_map(fn item ->
      case Store.get(:items, item.item_id) do
        {:ok, data} ->
          case tier(item, data, worn, ctx) do
            nil -> []
            {tier, rank} -> [{tier, rank, item}]
          end

        :error ->
          []
      end
    end)
    |> Enum.sort_by(fn {tier, rank, item} -> {tier, rank, value(item), item.slot} end)
    |> Enum.map(fn {tier, _rank, item} -> {tier, item} end)
  end

  # A bag goes only when it is a spare (whatever its quality): a bigger one waits for room to swap.
  defp tier(item, data, worn, ctx) do
    cond do
      BezgelorWorld.Inventory.item_info(item.item_id).bag? -> if spare_bag?(item, worn), do: {2, 1}
      data.quality_id <= @junk_quality -> {1, 0}
      finished_quest_item?(item.item_id, ctx) -> {3, 0}
      data.quality_id >= 3 and worn_slots(data) == [] -> {2, 0}
      unwanted_gear?(data, worn, ctx) -> {2, 1}
      data.quality_id <= @common_quality and not upgrade?(data, worn, ctx) -> {3, 1}
      true -> nil
    end
  end

  # Gear (anything with an equipped slot) the class can't use, or no better than what is worn there.
  defp unwanted_gear?(data, worn, ctx) do
    cond do
      worn_slots(data) == [] ->
        false

      not usable_by_class?(data, ctx.class) ->
        true

      true ->
        case Enum.map(worn_slots(data), &Map.get(worn, &1)) do
          [] -> false
          slots -> Enum.all?(slots, &no_better?(data, &1))
        end
    end
  end

  # A bag in the inventory when all four bag slots hold a bag at least as big.
  defp spare_bag?(item, worn) do
    equipped = for s <- @bag_slots, b = Map.get(worn, s), do: b

    length(equipped) == Enum.count(@bag_slots) and
      Enum.all?(equipped, &(bag_size(&1) >= bag_size(item)))
  end

  # Worse than or equal to the worn item (same item type, power level then quality), so a player
  # would never put it on. An empty slot or a different item type is not a comparison.
  defp no_better?(_data, nil), do: false

  defp no_better?(data, worn_item) do
    case Store.get(:items, worn_item.item_id) do
      {:ok, w} ->
        w.type_id == data.type_id and
          {data.power_level || 0, data.quality_id} <= {w.power_level || 0, w.quality_id}

      :error ->
        false
    end
  end

  # Better than the worn item of its slot (an upgrade waiting for its level), or a slot nothing is
  # worn in: kept.
  defp upgrade?(data, worn, ctx) do
    slots = worn_slots(data)

    slots != [] and usable_by_class?(data, ctx.class) and
      Enum.any?(slots, fn s ->
        case Map.get(worn, s) do
          nil -> true
          w -> not no_better?(data, w)
        end
      end)
  end

  defp worn_slots(data) do
    case Store.get_item_slot(data.id) do
      slot when is_integer(slot) and slot > 0 ->
        BezgelorProtocol.EquippedSlot.indexes(slot) |> Enum.reject(&(&1 in @bag_slots))

      _ ->
        []
    end
  end

  @doc """
  Can a class use a piece of gear: `BezgelorCore.ItemClass` says whether the item's `class_required`
  mask allows the class, and the
  ItemProficiency its category needs (light/medium/heavy armour, a weapon kind: `BezgelorData.Loot`
  gear tables, from Item2Category `itemProficiencyId`) is one the class has
  (Class `startingItemProficiencies`).
  """
  @spec usable_by_class?(map(), non_neg_integer()) :: boolean()
  def usable_by_class?(data, class) do
    ItemClass.allows?(data.class_required, class) and
      case category_proficiency(data.category_id) do
        nil ->
          true

        0 ->
          true

        prof ->
          Loot.class_proficiency(class) == 0 or
            Bitwise.band(prof, Loot.class_proficiency(class)) != 0
      end
  end

  # Item2Category -> the ItemProficiency bit it needs, from the world-drop gear tables (every armour
  # and weapon category is there). Cached.
  defp category_proficiency(category_id) do
    map =
      case :persistent_term.get({__MODULE__, :category_proficiency}, nil) do
        nil ->
          map =
            for q <- 0..7, item <- Loot.gear(q, 0, 100), into: %{}, do: {item.category, item.prof}

          :persistent_term.put({__MODULE__, :category_proficiency}, map)
          map

        map ->
          map
      end

    Map.get(map, category_id)
  end

  @doc "What an item stack sells to a vendor for (credits, all units), the measure of the cheapest."
  @spec value(map()) :: non_neg_integer()
  def value(%{item_id: item_id} = item) do
    item_unit_value(item_id) * max(Map.get(item, :quantity) || 1, 1)
  end

  @doc "The vendor value of `count` of `item_id`, to compare a quest's reward choices."
  @spec reward_value(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def reward_value(item_id, count) do
    item_unit_value(item_id) * max(count, 1)
  end

  defp item_unit_value(item_id) do
    try do
      BezgelorWorld.Vendor.sell_price(item_id)
      |> Enum.map(fn {_type, amount} -> amount end)
      |> Enum.sum()
    rescue
      _ -> 0
    end
  end
end
