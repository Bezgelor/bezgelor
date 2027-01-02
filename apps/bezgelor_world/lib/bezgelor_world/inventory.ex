defmodule BezgelorWorld.Inventory do
  @moduledoc """
  A player's inventory rules, ported from NexusForever `Game/Entity/Inventory.cs`
  and `Bag.cs`: moving (equip, unequip, move, swap, stack merge), splitting and
  deleting items, with `CanMoveItem` validation, bag resizing and the server
  packets the client expects.

  NexusForever keeps the inventory in memory and saves it periodically; here
  the database is the source of truth. Each operation loads the character's
  items into a model (`load/1`), runs NexusForever's logic on it purely
  (`move/3`, `split/4`, `delete/2` on the model), and `commit/2` writes the
  difference in one transaction and returns the packets. Loot commits with
  `write_behind: true`: the client is told first and the write is queued
  (`BezgelorDb.WriteBehind`); until it lands, `load/1` returns the queued
  state, so the next operation builds on what the client sees. For a character
  that is in the world, `load/1` reads the inventory from the session cache
  (`BezgelorDb.Inventory.load_items/1`): no flush, no query, so a zone process
  never waits on the database for it. Every commit leaves the cache holding what
  the client was told, and every other write to the character's items
  invalidates it (`BezgelorDb.Inventory`).

  Locations (InventoryLocation): Equipped 0 (31 slots, bag index =
  EquippedItem), Inventory 1 (16 slots plus the size of each bag in
  EquippedItem Bag0-3), PlayerBank 2 (32 plus BankBag0-9).
  """

  alias BezgelorData.{RandomStats, Store}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.ItemNumber
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorDb.WriteBehind

  alias BezgelorProtocol.Packets.World.{
    ServerItemAdd,
    ServerItemDelete,
    ServerItemFlags,
    ServerItemMove,
    ServerItemStackCountUpdate,
    ServerItemSwap
  }

  require Logger

  # Item2 bind_flags: bind on equip (the gear that binds when worn; bind on pickup is 0x08).
  @bind_on_equip 0x10

  @equipped 0
  @inventory 1
  @bank 2

  # InventoryLocation capacities (NexusForever InventoryLocationAttribute)
  # Equipped has 31 slots: EquippedItem runs 0-30 (BankBag9 is 30). NexusForever
  # says 30, which makes the tenth bank bag slot unusable.
  @default_slots %{@equipped => 31, @inventory => 16, @bank => 32}

  @bag_slots 17..20
  @bank_bag_slots 21..30

  # SecondaryItemFlags.Bag on Item2Family
  @family_flag_bag 0x100

  @containers %{@equipped => :equipped, @inventory => :bag, @bank => :bank}

  # Item state an item keeps when it leaves and re-enters the inventory (mail, vendor buyback):
  # saved with a new item when its `stored` map has them.
  @carried_attrs [
    :max_durability,
    :charges,
    :random_seed,
    :enchant_id,
    :gem_ids,
    :circuit,
    :runes,
    :imbuement_progress,
    :item_level,
    :item_quality,
    :prime_tier
  ]
  @locations %{equipped: @equipped, bag: @inventory, bank: @bank}

  # `cache_version`: the version of the session cache entry the model was loaded from (nil when
  # it was not): `commit/2` puts the new state in the cache only if it is still that version.
  defstruct character_id: nil,
            bags: %{},
            original: %{},
            new_items: [],
            checked_stacks: MapSet.new(),
            packets: [],
            next_ref: 1,
            cache_version: nil

  @type t :: %__MODULE__{}

  # -- item info (NexusForever ItemInfo) --------------------------------------------

  @doc """
  What the inventory needs to know about an Item2 id: `max_stack`
  (MaxStackCount), `slot_flags` (its ItemSlot's equippedSlotFlags), `bag?`
  (IsEquippableBag), `stackable?` (IsStackable).
  """
  @spec item_info(non_neg_integer()) :: map()
  def item_info(item_id) do
    item =
      case Store.get(:items, item_id) do
        {:ok, item} -> item
        :error -> %{}
      end

    family_flags =
      case Store.get(:item_families, Map.get(item, :family_id, 0)) do
        {:ok, family} -> Map.get(family, :flags) || 0
        :error -> 0
      end

    slot_flags =
      with {:ok, type} <- Store.get(:item_types, Map.get(item, :type_id, 0)),
           {:ok, slot} <- Store.get(:item_slots, Map.get(type, :itemSlotId, 0)) do
        Map.get(slot, :equippedSlotFlags) || 0
      else
        _ -> 0
      end

    max_stack = Map.get(item, :max_stack_count) || 1
    bag? = Bitwise.band(family_flags, @family_flag_bag) != 0

    %{
      max_stack: max_stack,
      max_charges: Map.get(item, :max_charges) || 0,
      slot_flags: slot_flags,
      bag?: bag?,
      stackable?: not bag? and max_stack > 1
    }
  end

  defp equippable?(item), do: item.info.slot_flags != 0

  defp equippable_into?(item, index),
    do: Bitwise.band(item.info.slot_flags, Bitwise.bsl(1, index)) != 0

  defp bag_slot?(@equipped, index), do: index in @bag_slots
  defp bag_slot?(_location, _index), do: false

  defp bank_bag_slot?(@equipped, index), do: index in @bank_bag_slots
  defp bank_bag_slot?(_location, _index), do: false

  @doc "Is an Equipped bag index one whose item shows on the character model?"
  def visual_slot?(index), do: BezgelorProtocol.EquippedSlot.visual?(index)

  # -- model ----------------------------------------------------------------------

  @doc """
  The inventory model for a list of stored items (`BezgelorDb.Schema.InventoryItem`
  or maps with `:id, :item_id, :container_type, :slot, :quantity`). Equipped bags
  add their size to the Inventory/PlayerBank capacity.
  """
  @spec new(integer() | nil, [map()]) :: %__MODULE__{}
  def new(character_id, stored_items) do
    items =
      for stored <- stored_items,
          location = Map.get(@locations, stored.container_type),
          location != nil do
        %{
          id: stored.id,
          item_id: stored.item_id,
          quantity: stored.quantity,
          location: location,
          index: stored.slot,
          stored: stored,
          info: item_info(stored.item_id)
        }
      end

    bags =
      Map.new(@default_slots, fn {location, slots} ->
        {location, %{slots: slots, items: %{}}}
      end)

    bags =
      Enum.reduce(items, bags, fn item, bags ->
        put_in(bags, [item.location, :items, item.index], item)
      end)

    extra = fn range ->
      for {index, item} <- bags[@equipped].items, index in range, item.info.bag?, reduce: 0 do
        acc -> acc + item.info.max_stack
      end
    end

    bags =
      bags
      |> update_in([@inventory, :slots], &(&1 + extra.(@bag_slots)))
      |> update_in([@bank, :slots], &(&1 + extra.(@bank_bag_slots)))

    %__MODULE__{
      character_id: character_id,
      bags: bags,
      original: Map.new(items, &{&1.id, &1})
    }
  end

  @doc """
  Load a character's inventory model: from the database, or, while a
  write-behind commit (`commit/2` with `write_behind: true`) is still queued,
  as that commit left it (the state the client was told).
  """
  @spec load(integer()) :: %__MODULE__{}
  def load(character_id) do
    with true <- is_integer(character_id),
         {:session, stored, version} <- Db.load_items(character_id) do
      %{new(character_id, stored) | cache_version: version}
    else
      _ ->
        case is_integer(character_id) && WriteBehind.overlay(character_id, :inventory) do
          {:ok, stored} -> new(character_id, stored)
          _ -> new(character_id, Db.get_items(character_id))
        end
    end
  end

  @doc "Serialize vendor exchanges and `exchange/2` with loot planning for one character on this world node."
  @spec with_write_lock(integer(), (-> result)) :: result when result: var
  def with_write_lock(character_id, fun) do
    # Loot runs on the zone process. A short sale must not put the whole zone
    # through :global's randomized backoff. Tag the result so a callback that
    # returns :aborted is never run twice.
    lock = {{__MODULE__, character_id}, self()}

    case :global.trans(lock, fn -> {:locked, fun.()} end, [node()], 0) do
      {:locked, result} ->
        result

      :aborted ->
        Process.sleep(1)
        with_write_lock(character_id, fun)
    end
  end

  @doc """
  Run `fun`, a change that locks the character's row and writes the bags, in a database transaction
  that takes turns with loot: `{:ok, result}` or `{:error, reason}`.

  The queued writes come first, as they need that row, and new loot waits until `fun` has ended.
  `fun` writes the bags with `commit(model, emit: false, flush_pending: false)`.
  """
  @spec exchange(integer(), (-> term())) :: {:ok, term()} | {:error, term()}
  def exchange(character_id, fun) do
    # Once before the turn: the zone, when it has loot to give, waits as long as the turn takes.
    with :ok <- WriteBehind.flush(character_id) do
      with_write_lock(character_id, fn -> WriteBehind.transaction(character_id, fun) end)
    end
  end

  @doc """
  Plan a loot award from current inventory and queue its write before a vendor can replan. `reason` is the source on
  the event stream. `state` is what the item had when it dropped: the `random_seed` its random stats follow from
  (`BezgelorDb.ItemNumber`), and the stored fields of a copy with a level of its own (`BezgelorData.ScaledItems`).
  `item_reason:` in `opts` is the reason the client is told (default `:loot`), `on_dropped:` is called when the write is
  given up (`commit/2`).
  """
  @spec add_loot(integer(), pos_integer(), pos_integer(), atom(), map(), keyword()) ::
          {:ok, [struct()]} | {:error, term()}
  def add_loot(character_id, item_id, count, reason, state \\ %{}, opts \\ []) do
    {item_reason, opts} = Keyword.pop(opts, :item_reason, :loot)

    with_write_lock(character_id, fn ->
      with {:ok, model} <- create(load(character_id), item_id, count, item_reason, attrs: state) do
        commit(model, [reason: reason, write_behind: true] ++ opts)
      end
    end)
  end

  @doc "The item at a location, or nil."
  def get_item(%__MODULE__{bags: bags}, location, index) do
    case bags[location] do
      nil -> nil
      bag -> bag.items[index]
    end
  end

  @doc "An item of the given Item2 id in the player's bags, or nil."
  def find_bag_item(%__MODULE__{bags: bags}, item_id) do
    Enum.find_value(bags[@inventory].items, fn
      {_index, %{item_id: ^item_id} = item} -> item
      _ -> nil
    end)
  end

  @doc "The item with a guid (database id), or nil."
  def get_item_by_guid(%__MODULE__{bags: bags}, guid) do
    Enum.find_value(bags, fn {_location, bag} ->
      Enum.find_value(bag.items, fn {_index, item} -> if item.id == guid, do: item end)
    end)
  end

  defp slots_remaining(model, location) do
    bag = model.bags[location]
    bag.slots - map_size(bag.items)
  end

  @doc "The first free slot index of a location, or nil when it is full."
  @spec first_free(t(), non_neg_integer()) :: non_neg_integer() | nil
  def first_free(model, location), do: first_available(model, location)

  defp first_available(model, location) do
    bag = model.bags[location]
    Enum.find(0..(bag.slots - 1)//1, &(not Map.has_key?(bag.items, &1)))
  end

  # -- NexusForever Inventory.CanMoveItem ---------------------------------------

  @doc """
  nil if `item` may move to `location`/`index`, otherwise a GenericError atom
  for ServerItemError.

  Deviations from NexusForever (see docs/research/2026-10-10-inventory.md):
    * no `IsInventoryFull(location)` check: an empty destination always has a
      free slot, and NF's check only ever rejected swaps and stack merges in a
      full bag;
    * when the destination is occupied by an item that would move back to
      `item`'s Equipped slot, that item must fit the slot too (NF doesn't check,
      so a swap could put a potion in a weapon slot);
    * a bag taken off to a free slot of the container it enlarged needs that slot too, besides room
      for the items in its slots;
    * a bag that goes to the bank needs that room as well (NF checks only a move to the inventory).
  """
  @spec can_move_item(%__MODULE__{}, map(), non_neg_integer(), non_neg_integer()) :: atom() | nil
  def can_move_item(model, item, location, index) do
    dst = get_item(model, location, index)

    if dst == nil or dst.id == item.id or stack_merge?(item, dst) do
      can_move_one(model, item, location, index)
    else
      # The displaced item takes the dragged item's place, and a bag's own slots come with it: the
      # room a bag needs to leave its slot is its slots less the ones the other bag adds.
      with nil <- can_move_one(model, item, location, index, {dst, item.index}),
           do: can_move_one(model, dst, item.location, item.index, {item, index})
    end
  end

  defp can_move_one(model, item, location, index, incoming \\ nil) do
    bag = model.bags[location]

    cond do
      bag == nil ->
        :item_not_valid_for_slot

      bag.slots < index + 1 ->
        :item_not_valid_for_slot

      # Taking a bag out of its slot shrinks the inventory (or the bank): the items in it must
      # still fit, and the bag too when it goes there itself.
      item.info.bag? and holder(item) not in [nil, holder(%{location: location, index: index})] and
          slots_remaining(model, holder(item)) < slots_needed(item, location, incoming) ->
        :item_bag_must_be_empty

      location == @inventory ->
        nil

      location == @equipped ->
        cond do
          not equippable?(item) -> :item_not_valid_for_slot
          not equippable_into?(item, index) -> :item_not_valid_for_slot
          true -> nil
        end

      true ->
        nil
    end
  end

  # The free slots a bag's holder must have for the bag to leave its bag slot for `location`: the slots
  # that go, and one for the bag when it goes to an empty slot of the holder. In a swap the bag takes the
  # place of the dragged item, and a dragged bag brings its own slots (NexusForever's ItemMove resizes by
  # the difference: 16572, a 5-slot bag, over a 16-slot bag needs 11 free slots, not 16).
  defp slots_needed(item, location, nil),
    do: item.info.max_stack + if(location == holder(item), do: 1, else: 0)

  defp slots_needed(item, _location, {%{info: %{bag?: true, max_stack: slots}}, _index}),
    do: item.info.max_stack - slots

  defp slots_needed(item, _location, _incoming), do: item.info.max_stack

  @doc """
  May `item` be put on the stack `dst`? A bound stack and a free one stay apart: put together, all of
  it would be one or the other.
  """
  @spec stack_merge?(map(), map()) :: boolean()
  def stack_merge?(item, dst),
    do: dst.info.stackable? and item.item_id == dst.item_id and bound?(item) == bound?(dst)

  defp bound?(item), do: match?(%{stored: %{bound: true}}, item)

  # -- NexusForever Inventory.ItemMove ------------------------------------------

  @doc "Move `item` to `location`/`index` (validate with `can_move_item/4` first)."
  @spec move(%__MODULE__{}, map(), {non_neg_integer(), non_neg_integer()}) :: %__MODULE__{}
  def move(model, item, {location, index}) do
    case get_item(model, location, index) do
      nil ->
        {model, item} =
          cond do
            item.info.bag? and holder(item) != holder(%{location: location, index: index}) ->
              reseat_bag(model, item, location, index)

            item.location == location ->
              bag_move(model, item, index)

            true ->
              model |> drop(item) |> add_item(item, location, index)
          end

        model
        |> push(%ServerItemMove{guid: item.id, location: item.location, bag_index: item.index})
        |> bind_if_equipped(item)

      dst when dst.id == item.id ->
        model

      dst ->
        cond do
          stack_merge?(item, dst) ->
            new_count = min(dst.quantity + item.quantity, dst.info.max_stack)
            old_count = item.quantity - (new_count - dst.quantity)

            model =
              model
              |> expect_stack_counts([item.id, dst.id])
              |> stack_count_update(dst, new_count)

            if old_count == 0,
              do: delete_item(model, item, :loot),
              else: stack_count_update(model, item, old_count)

          true ->
            {model, item, dst} = swap(model, item, dst)

            model
            |> push(%ServerItemSwap{
              to: %{guid: item.id, location: item.location, bag_index: item.index},
              from: %{guid: dst.id, location: dst.location, bag_index: dst.index}
            })
            |> bind_if_equipped(item)
            |> bind_if_equipped(dst)
        end
    end
  end

  # Bind on equip: an item of Item2 bind_flags 0x10 that is put on becomes soulbound for good.
  # Its row is `bound` (saved with the move) and the client is told (ServerItemFlags Soulbound),
  # so it asks to bind it once: it asked at every equip, as nothing set `bound` (player report,
  # 2026-12-02). Bound items also load flagged: `NetworkItem.from_db/1` puts Soulbound in the
  # flags byte of the item record, the byte this message sets.
  defp bind_if_equipped(model, %{location: @equipped, stored: stored} = item) do
    # Worn, it may no longer go round the group that looted it.
    BezgelorWorld.Trade.GroupWindow.close(item.id)

    if Map.get(stored, :bound) != true and bind_on_equip?(item.item_id) do
      item = %{item | stored: Map.put(stored, :bound, true)}

      model
      |> put(item)
      |> push(%ServerItemFlags{guid: item.id, flags: ServerItemFlags.soulbound()})
    else
      model
    end
  end

  defp bind_if_equipped(model, _item), do: model

  defp bind_on_equip?(item_id) do
    case Store.get(:items, item_id) do
      {:ok, %{bind_flags: flags}} when is_integer(flags) ->
        Bitwise.band(flags, @bind_on_equip) != 0

      _ ->
        false
    end
  end

  defp swap(model, item, dst) do
    cond do
      # Two bags, of which one is in a bag slot (or each in one of another holder): the capacity of
      # each holder changes by the difference between them.
      item.info.bag? and dst.info.bag? and holder(item) != holder(dst) ->
        model = model |> drop(item) |> drop(dst)

        {item, dst} =
          {%{item | location: dst.location, index: dst.index},
           %{dst | location: item.location, index: item.index}}

        item = %{item | index: kept_index(model, item, dst)}
        dst = %{dst | index: kept_index(model, dst, item)}
        model = model |> put(item) |> put(dst)

        model =
          for {bag, other} <- [{item, dst}, {dst, item}],
              location = holder(bag),
              change = bag.info.max_stack - other.info.max_stack,
              change != 0,
              reduce: model,
              do: (model -> resize(model, location, change))

        {model, get_item_by_guid(model, item.id), get_item_by_guid(model, dst.id)}

      # same bag: a simple swap
      item.location == dst.location ->
        {item, dst} = {%{item | index: dst.index}, %{dst | index: item.index}}
        model = model |> put(item) |> put(dst)
        {model, item, dst}

      true ->
        {item_loc, item_index} = {item.location, item.index}
        {dst_loc, dst_index} = {dst.location, dst.index}
        model = model |> remove_item(item) |> remove_item(dst)
        {model, item} = add_item(model, %{item | location: nil}, dst_loc, dst_index)
        {model, dst} = add_item(model, %{dst | location: nil}, item_loc, item_index)
        {model, item, dst}
    end
  end

  # A bag enters or leaves a bag slot. It takes its new place before its old slots go: the items that
  # were in them move to the free slots that are left, so none of them lands where the bag goes (GitHub
  # #3000: the item and the bag got the same slot, and the item was lost).
  defp reseat_bag(model, item, location, index) do
    model = drop(model, item)
    moved = %{item | location: location, index: index}
    slots = item.info.max_stack

    moved =
      if holder(item) == location,
        do: %{moved | index: kept_index(model, moved, slots)},
        else: moved

    model = put(model, moved)

    model = if from = holder(item), do: resize(model, from, -slots), else: model
    model = if to = holder(moved), do: resize(model, to, slots), else: model
    {model, get_item_by_guid(model, item.id)}
  end

  # Where a bag that comes to `bag.index` stays when its container loses slots: there, or the first free
  # slot if that one goes. The client is told each item's place once: told twice, it drops the bag from
  # its own list, because the second move is to the slot the bag is in (WildStar64.exe 0x1403b7300, clears
  # the old slot after it sets the new one).
  defp kept_index(model, bag, %{info: info} = other) do
    if holder(other) == bag.location,
      do: kept_index(model, bag, bag.info.max_stack - info.max_stack),
      else: bag.index
  end

  defp kept_index(model, bag, gone) do
    if bag.index >= model.bags[bag.location].slots - max(gone, 0),
      do: first_available(model, bag.location),
      else: bag.index
  end

  # The location whose slots a bag in this place adds to, or nil.
  defp holder(%{location: location, index: index}) do
    cond do
      bag_slot?(location, index) -> @inventory
      bank_bag_slot?(location, index) -> @bank
      true -> nil
    end
  end

  defp bag_move(model, item, index) do
    model = drop(model, item)
    item = %{item | index: index}
    {put(model, item), item}
  end

  # NexusForever Inventory.AddItem(item, location, bagIndex): equipping a bag
  # grows the inventory.
  defp add_item(model, item, location, index) do
    item = %{item | location: location, index: index}
    model = put(model, item)

    model =
      cond do
        bag_slot?(location, index) and item.info.bag? ->
          resize(model, @inventory, item.info.max_stack)

        bank_bag_slot?(location, index) and item.info.bag? ->
          resize(model, @bank, item.info.max_stack)

        true ->
          model
      end

    {model, item}
  end

  # NexusForever Inventory.RemoveItem: removing a bag shrinks the inventory.
  defp remove_item(model, item) do
    cond do
      bag_slot?(item.location, item.index) and item.info.bag? ->
        model |> resize(@inventory, -item.info.max_stack) |> drop(item)

      bank_bag_slot?(item.location, item.index) and item.info.bag? ->
        model |> resize(@bank, -item.info.max_stack) |> drop(item)

      true ->
        drop(model, item)
    end
  end

  # NexusForever Inventory.InventoryResize: items in removed slots move to the
  # first free slots (ServerItemMove each).
  defp resize(model, location, change) when change < 0 do
    slots = model.bags[location].slots
    keep = slots + change

    model =
      Enum.reduce((slots - 1)..keep//-1, model, fn index, model ->
        case get_item(model, location, index) do
          nil ->
            model

          item ->
            case first_available(model, location) do
              free when is_integer(free) and free < keep ->
                {model, moved} = bag_move(model, item, free)
                push(model, %ServerItemMove{guid: moved.id, location: location, bag_index: free})

              _ ->
                raise "no room to shrink location #{location}"
            end
        end
      end)

    update_in(model.bags[location].slots, &(&1 + change))
  end

  defp resize(model, location, change), do: update_in(model.bags[location].slots, &(&1 + change))

  defp stack_count_update(model, item, count, reason \\ :no_reason) do
    model
    |> put(%{item | quantity: count})
    |> push(%ServerItemStackCountUpdate{guid: item.id, stack_count: count, reason: reason})
  end

  defp expect_stack_counts(model, ids),
    do: %{model | checked_stacks: Enum.into(ids, model.checked_stacks)}

  defp delete_item(model, item, reason) do
    model
    |> drop(item)
    |> push(%ServerItemDelete{guid: item.id, reason: reason})
  end

  # -- NexusForever Inventory.ItemSplit -----------------------------------------

  @doc """
  Split `count` off the item with `guid` into the empty `location`/`index`.
  `{:ok, model}` or `{:error, reason}` (NexusForever throws
  InvalidPacketValueException: the packet is ignored). The new stack goes where a
  move could put it: a slot the item does not fit is `:item_not_valid_for_slot`, as
  for a move (`can_move_item/4`).
  """
  @spec split(
          %__MODULE__{},
          non_neg_integer(),
          {non_neg_integer(), non_neg_integer()},
          non_neg_integer()
        ) ::
          {:ok, %__MODULE__{}} | {:error, atom()}
  def split(model, guid, {location, index}, count) do
    item = get_item_by_guid(model, guid)
    bag = model.bags[location]

    cond do
      item == nil ->
        {:error, :no_item}

      item.info.bag? ->
        {:error, :bag}

      item.info.max_stack <= 1 ->
        {:error, :not_stackable}

      count >= item.quantity ->
        {:error, :count}

      # NF doesn't check these, the bag lookup throws
      count == 0 ->
        {:error, :count}

      bag == nil or index >= bag.slots ->
        {:error, :bad_location}

      get_item(model, location, index) != nil ->
        {:error, :occupied}

      error = can_move_one(model, item, location, index) ->
        {:error, error}

      true ->
        ref = model.next_ref

        new_item = %{
          id: {:new, ref},
          item_id: item.item_id,
          quantity: min(count, item.info.max_stack),
          location: location,
          index: index,
          stored: item.stored,
          info: item.info
        }

        model =
          %{model | next_ref: ref + 1, new_items: model.new_items ++ [new_item.id]}
          |> expect_stack_counts([guid])
          |> put(new_item)
          |> push({:item_add, new_item.id, :no_reason})
          |> stack_count_update(item, item.quantity - count)

        {:ok, model}
    end
  end

  # -- NexusForever Inventory.ItemCreate / AddItem / ItemDelete(itemId, count) ----

  @doc """
  NexusForever `ItemCreate(Inventory, itemId, count, reason)`: top up existing
  stacks (ServerItemStackCountUpdate), then create new stacks in the first free
  slots (ServerItemAdd). Unlike NexusForever, which creates what fits and then
  sends ItemInventoryFull, nothing changes unless everything fits:
  `{:error, :item_inventory_full}`.

  `location:` (an InventoryLocation, the Inventory by default) puts the item
  elsewhere, e.g. the PlayerBank for a grant by an admin. `attrs:` (a map of
  stored item state: `circuit`, `runes`, ...) goes with each new stack, for
  crafted gear. With `bound: true` as its only state the item tops up the stacks that
  are bound, and without any state those that are not.
  """
  @spec create(t(), non_neg_integer(), pos_integer(), atom(), keyword()) ::
          {:ok, t()} | {:error, atom()}
  def create(model, item_id, count, reason \\ :no_reason, opts \\ []) do
    location = Keyword.get(opts, :location, @inventory)
    attrs = Keyword.get(opts, :attrs, %{})
    info = item_info(item_id)
    max = if info.stackable?, do: info.max_stack, else: 1

    bound? = Map.get(attrs, :bound, false)

    partial =
      if info.stackable? and Map.delete(attrs, :bound) == %{} do
        model.bags[location].items
        |> Enum.sort_by(fn {index, _} -> index end)
        |> Enum.map(fn {_, item} -> item end)
        |> Enum.filter(&(&1.item_id == item_id and &1.quantity < max and bound?(&1) == bound?))
      else
        []
      end

    room = Enum.reduce(partial, 0, &(&2 + max - &1.quantity))
    new_stacks = div(max(count - room, 0) + max - 1, max)

    if new_stacks > slots_remaining(model, location) do
      {:error, :item_inventory_full}
    else
      {model, count} =
        Enum.reduce(partial, {model, count}, fn item, {model, count} ->
          if count == 0 do
            {model, 0}
          else
            new_count = min(item.quantity + count, max)

            {stack_count_update(model, item, new_count, reason),
             count - (new_count - item.quantity)}
          end
        end)

      {:ok, add_stacks(model, item_id, info, count, max, reason, location, attrs)}
    end
  end

  defp add_stacks(model, _item_id, _info, 0, _max, _reason, _location, _attrs), do: model

  defp add_stacks(model, item_id, info, count, max, reason, location, attrs) do
    quantity = min(count, max)

    model =
      add_new(
        model,
        item_id,
        info,
        quantity,
        first_available(model, location),
        reason,
        attrs,
        location
      )

    add_stacks(model, item_id, info, count - quantity, max, reason, location, attrs)
  end

  @doc """
  NexusForever `AddItem(item, Inventory, reason)`: a whole item (e.g. bought
  back) in the first free Inventory slot, without merging stacks.
  `{:error, :item_inventory_full}` when there is no free slot.
  """
  @spec add(t(), non_neg_integer(), pos_integer(), atom(), map()) :: {:ok, t()} | {:error, atom()}
  def add(model, item_id, quantity, reason \\ :no_reason, attrs \\ %{}) do
    case first_available(model, @inventory) do
      nil ->
        {:error, :item_inventory_full}

      index ->
        {:ok,
         add_new(model, item_id, item_info(item_id), quantity, index, reason, attrs, @inventory)}
    end
  end

  # (a new item with random stats draws its number here; one that comes back brings its own in `attrs`)
  defp add_new(model, item_id, info, quantity, index, reason, attrs, location) do
    ref = model.next_ref
    attrs = RandomStats.new_item(item_id, attrs)

    item = %{
      id: {:new, ref},
      item_id: item_id,
      quantity: quantity,
      location: location,
      index: index,
      stored: Map.merge(%{durability: 100, bound: false}, attrs),
      info: info
    }

    %{model | next_ref: ref + 1, new_items: model.new_items ++ [item.id]}
    |> put(item)
    |> push({:item_add, item.id, reason})
  end

  @doc "NexusForever `HasItemCount`: at least `count` of an item in the Inventory."
  def has_item_count?(model, item_id, count), do: item_count(model, item_id) >= count

  @doc "How many of an item are in the Inventory (the bags)."
  @spec item_count(t(), non_neg_integer()) :: non_neg_integer()
  def item_count(model, item_id), do: location_count(model, @inventory, item_id)

  @doc "How many of an item are in the bank (PlayerBank)."
  @spec bank_count(t(), non_neg_integer()) :: non_neg_integer()
  def bank_count(model, item_id), do: location_count(model, @bank, item_id)

  defp location_count(model, location, item_id) do
    for {_, item} <- model.bags[location].items, item.item_id == item_id, reduce: 0 do
      acc -> acc + item.quantity
    end
  end

  @doc "NexusForever `ItemDelete(itemId, count, reason)` from the Inventory."
  @spec remove_count(t(), non_neg_integer(), non_neg_integer(), atom()) :: t()
  def remove_count(model, item_id, count, reason \\ :loot),
    do: remove_location_count(model, @inventory, item_id, count, reason)

  @doc "Take `count` of an item from the bank (PlayerBank), as `remove_count/4` does from the bags."
  @spec remove_from_bank(t(), non_neg_integer(), non_neg_integer(), atom()) :: t()
  def remove_from_bank(model, item_id, count, reason \\ :loot),
    do: remove_location_count(model, @bank, item_id, count, reason)

  defp remove_location_count(model, location, item_id, count, reason) do
    model.bags[location].items
    |> Enum.sort_by(fn {index, _} -> index end)
    |> Enum.filter(fn {_, item} -> item.item_id == item_id end)
    |> Enum.reduce_while({model, count}, fn {_, item}, {model, count} ->
      cond do
        count == 0 ->
          {:halt, {model, 0}}

        item.quantity > count ->
          {:halt, {stack_count_update(model, item, item.quantity - count), 0}}

        true ->
          {:cont, {delete_item(model, item, reason), count - item.quantity}}
      end
    end)
    |> elem(0)
  end

  @doc """
  Take a whole item (its full stack) out of the Inventory bags by guid, for
  mail: `{:ok, model, item}` (ServerItemDelete with `reason`), or
  `{:error, :no_item | :not_in_bags}` (equipped and bank items can't be mailed).
  """
  @spec take_whole(t(), term(), atom()) :: {:ok, t(), map()} | {:error, :no_item | :not_in_bags}
  def take_whole(model, guid, reason \\ :mail) do
    case get_item_by_guid(model, guid) do
      nil ->
        {:error, :no_item}

      %{location: @inventory} = item ->
        {:ok, model |> remove_item(item) |> delete_item(item, reason), item}

      _ ->
        {:error, :not_in_bags}
    end
  end

  @doc """
  Set an item's durability (percent of its maximum): the model changes and the
  client is told (ServerItemDurabilityUpdate).
  """
  @spec set_durability(t(), map(), non_neg_integer()) :: t()
  def set_durability(model, item, percent) do
    stored = Map.put(item.stored, :durability, percent)

    model
    |> put(%{item | stored: stored})
    |> push(%BezgelorProtocol.Packets.World.ServerItemDurabilityUpdate{
      item_guid: item.id,
      durability: BezgelorWorld.Durability.fraction(percent)
    })
  end

  @doc "Reduce an item's stack (e.g. part of a stack sold); ServerItemStackCountUpdate."
  def set_stack_count(model, item, count, reason \\ :no_reason),
    do: stack_count_update(model, item, count, reason)

  @doc """
  Change an item's stored state (`circuit`, `runes`): the model keeps it, the
  database is updated on commit and the client gets the item again (a
  ServerItemAdd for its guid replaces it, `ItemModified`).
  """
  @spec set_attrs(t(), map(), map(), keyword()) :: t()
  def set_attrs(model, item, attrs, opts \\ []) do
    item = %{item | stored: Map.merge(item.stored, attrs)}
    model = put(model, item)

    # `rebuild: true`: the client gets the item taken away and added again, so it builds a new
    # object. The client counts an item's rune slots from the glyph block its item object made
    # when it was built (bits 3-5 of RandomGlyphData), so a slot bought while the object lives
    # shows as still to buy until the next login (production-style retest F1, 2026-11-30).
    model =
      if Keyword.get(opts, :rebuild, false),
        do: push(model, %ServerItemDelete{guid: item.id, reason: :no_reason}),
        else: model

    push(model, {:item_resend, item.id})
  end

  # ServerItemAdd for an item as it is now in the model.
  defp resend(model, guid) do
    item = get_item_by_guid(model, guid)
    stored = item.stored

    ServerItemAdd.from_db(
      Map.merge(BezgelorData.ScaledItems.carry(stored), %{
        id: item.id,
        item_id: item.item_id,
        container_type:
          Enum.find_value(@containers, fn {loc, type} -> if loc == item.location, do: type end),
        slot: item.index,
        quantity: item.quantity,
        charges: Map.get(stored, :charges),
        durability: Map.get(stored, :durability) || 100,
        circuit: Map.get(stored, :circuit),
        random_seed: Map.get(stored, :random_seed),
        runes: Map.get(stored, :runes)
      }),
      :no_reason
    )
  end

  @doc "The number another row of an item of the bags stores (`BezgelorDb.ItemNumber.kept/1`)."
  @spec kept_number(map()) :: non_neg_integer() | nil
  def kept_number(%{id: id, info: info, stored: stored}) do
    ItemNumber.kept(%{
      id: id,
      max_stack: info.max_stack,
      random_seed: Map.get(stored, :random_seed)
    })
  end

  @doc "Slots free in a location."
  def free_slots(model, location), do: slots_remaining(model, location)

  # -- NexusForever Inventory.ItemDelete(ItemLocation) ---------------------------

  @doc """
  Delete the item at `location`/`index` (ClientItemDelete; reason Loot, as
  NexusForever's default). `{:ok, model}`, `{:error, :no_item}`, or
  `{:error, :item_bag_must_be_empty}` for a bag in a bag slot when the items of
  the slots that go with it have no other place (the client's own refusal, as
  when the bag is taken off).
  """
  @spec delete(%__MODULE__{}, {non_neg_integer(), non_neg_integer()}, atom()) ::
          {:ok, %__MODULE__{}} | {:error, :no_item | :item_bag_must_be_empty}
  def delete(model, {location, index}, reason \\ :loot) do
    item = get_item(model, location, index)

    cond do
      item == nil -> {:error, :no_item}
      holds_items?(model, item) -> {:error, :item_bag_must_be_empty}
      true -> {:ok, model |> remove_item(item) |> delete_item(item, reason)}
    end
  end

  # Would the items of a bag's own slots have nowhere to go without it?
  defp holds_items?(model, item) do
    item.info.bag? and holder(item) != nil and
      slots_remaining(model, holder(item)) < item.info.max_stack
  end

  # -- NexusForever Inventory.ItemUse -----------------------------------------------

  @doc """
  What using `item` costs, as NexusForever `Inventory.ItemUse`: an item with no
  charges and no stack (a quest clicky) costs nothing; otherwise a charge (a
  single item with charges) or one of the stack goes, and the item is deleted
  (ServerItemDelete, ConsumeCharge) when the last one does. `{:ok, model}` or
  `{:error, :nothing_left}` (NexusForever returns false).

  An item with no stored charge count has all its `MaxCharges` (items are
  created without one). MaxCharges 0xFFFFFFFF is read as no charges (a guess:
  the column is a uint32 that is -1 on items that are not charged, e.g. gear).

  A recipe is used up by its one use also where its row has no charge
  (`recipe?/1`): most recipes have one charge, twenty have none.
  """
  @spec use_item(t(), map()) :: {:ok, t()} | {:error, :nothing_left}
  def use_item(model, item) do
    max_stack = item.info.max_stack
    max_charges = if item.info.max_charges == 0xFFFFFFFF, do: 0, else: item.info.max_charges
    charges = Map.get(item.stored, :charges) || max_charges

    cond do
      max_charges == 0 and max_stack == 1 and recipe?(item.item_id) ->
        {:ok, model |> remove_item(item) |> delete_item(item, :consume_charge)}

      max_charges == 0 and max_stack == 1 ->
        {:ok, model}

      (charges <= 0 and max_charges > 1) or (item.quantity <= 0 and max_stack > 1) ->
        {:error, :nothing_left}

      true ->
        charges_left = if charges >= 1 and max_stack == 1, do: charges - 1, else: charges

        quantity_left =
          if max_stack > 1 and item.quantity > 0, do: item.quantity - 1, else: item.quantity

        cond do
          (quantity_left == 0 and max_stack > 1) or (charges_left == 0 and max_charges > 0) ->
            {:ok, model |> remove_item(item) |> delete_item(item, :consume_charge)}

          quantity_left != item.quantity ->
            {:ok, stack_count_update(model, item, quantity_left)}

          charges_left != charges ->
            {:ok, set_attrs(model, item, %{charges: charges_left})}

          true ->
            {:ok, model}
        end
    end
  end

  # Formula: 'Adventus' Prototype FT-3P: a recipe whose row has no charge, and by its own text and
  # TradeskillSchematic2 3297 also a material that a craft takes. It stays.
  @recipe_and_material 49_348
  @effect_give_schematic 0x26

  @doc "Is the item a recipe: does its use teach a schematic (a GiveSchematic effect of its spell), its one purpose?"
  @spec recipe?(non_neg_integer()) :: boolean()
  def recipe?(@recipe_and_material), do: false

  def recipe?(item_id) do
    case Store.get_item_special(item_id) do
      %{spell4IdOnActivate: spell} when is_integer(spell) and spell > 0 ->
        Enum.any?(Store.get_spell4_effects(spell), &(Map.get(&1, :effectType) == @effect_give_schematic))

      _ ->
        false
    end
  end

  # -- model helpers ----------------------------------------------------------------

  defp put(model, item), do: put_in(model.bags[item.location].items[item.index], item)

  defp drop(model, item) do
    {_, model} = pop_in(model.bags[item.location].items[item.index])
    model
  end

  defp push(model, packet), do: %{model | packets: model.packets ++ [packet]}

  @doc "Every item in the model."
  def items(%__MODULE__{bags: bags}),
    do: Enum.flat_map(bags, fn {_location, bag} -> Map.values(bag.items) end)

  # -- persistence ----------------------------------------------------------------

  @doc """
  The database changes (`BezgelorDb.Inventory.apply_changes/1`) that turn the
  loaded inventory into `model`. `ids` (new item ref => reserved database id)
  gives the new rows their ids.
  """
  @spec changes(%__MODULE__{}, map()) :: [tuple()]
  def changes(%__MODULE__{} = model, ids \\ %{}) do
    current = Map.new(items(model), &{&1.id, &1})

    stack_checks =
      for id <- model.checked_stacks,
          %{stored: stored} <- [Map.get(model.original, id)],
          do: {:check_stack, stored}

    updates =
      Enum.flat_map(model.original, fn {id, before} ->
        case Map.get(current, id) do
          nil ->
            [{:delete, before.stored}]

          now ->
            place =
              if {now.location, now.index} != {before.location, before.index},
                do: [{:place, before.stored, @containers[now.location], now.index}],
                else: []

            quantity =
              if now.quantity != before.quantity,
                do: [{:quantity, before.stored, now.quantity}],
                else: []

            bag_size =
              if now.location == @equipped and now.info.bag? and
                   before.stored.max_stack != now.info.max_stack,
                 do: [{:max_stack, before.stored, now.info.max_stack}],
                 else: []

            durability =
              if Map.get(now.stored, :durability) != Map.get(before.stored, :durability),
                do: [{:durability, before.stored, now.stored.durability}],
                else: []

            attrs =
              for key <- [:circuit, :runes, :charges, :bound | BezgelorData.ScaledItems.fields()],
                  Map.get(now.stored, key) != Map.get(before.stored, key),
                  into: %{} do
                {key, Map.get(now.stored, key)}
              end

            attrs = if attrs == %{}, do: [], else: [{:attrs, before.stored, attrs}]

            place ++ quantity ++ bag_size ++ durability ++ attrs
        end
      end)

    inserts =
      for ref <- model.new_items, item = current[ref], item != nil do
        {:insert,
         %{
           character_id: model.character_id,
           item_id: item.item_id,
           container_type: @containers[item.location],
           bag_index: 0,
           slot: item.index,
           quantity: item.quantity,
           max_stack: item.info.max_stack,
           durability: item.stored.durability,
           bound: item.stored.bound
         }
         |> Map.merge(Map.take(item.stored, @carried_attrs))
         |> put_id(Map.get(ids, ref))}
      end

    stack_checks ++ updates ++ inserts
  end

  defp put_id(attrs, nil), do: attrs
  defp put_id(attrs, id), do: Map.put(attrs, :id, id)

  @doc """
  Did the operation change what is equipped (properties, default attack,
  visuals)?
  """
  @spec equipment_changed?(%__MODULE__{}) :: boolean()
  def equipment_changed?(%__MODULE__{} = model) do
    # A worn item that broke or was repaired counts too: a broken item gives no stats
    # (`BezgelorWorld.Durability.broken?/1`), so repairing it must refresh them (GitHub #2923).
    before =
      for {_id, i} <- model.original,
          i.location == @equipped,
          into: MapSet.new(),
          do: {i.id, i.index, broken?(i)}

    now =
      for i <- items(model),
          i.location == @equipped,
          into: MapSet.new(),
          do: {i.id, i.index, broken?(i)}

    before != now
  end

  defp broken?(%{stored: %{} = stored}), do: BezgelorWorld.Durability.broken?(stored)
  defp broken?(_item), do: false

  @doc """
  Persist `model` and return `{:ok, packets}` (packet structs in order, new
  items with their database guid), or `{:error, reason}`.

  New items get their ids from the table's sequence first
  (`BezgelorDb.Inventory.reserve_item_ids/1`), so the packets never wait for
  the rows to be written.

  With `write_behind: true` (loot), outside a database transaction, the
  packets come back at once and the write is queued on the character's
  writer (`BezgelorDb.WriteBehind`, tag `:inventory`); until it is written,
  `load/1` returns the inventory as this commit left it. Without it (or
  inside a transaction: mail, trade, crafting, vendor, quest rewards) the
  write is done here, after the queued ones, and `{:error, reason}` means
  nothing changed. A caller that flushed before taking its own row lock
  can pass `flush_pending: false` to avoid waiting on a writer behind it.
  A stack count is written as this commit's change to it, so loot planned from
  the same count is neither lost nor doubled (`Db.write_changes/2`). A stack
  that ends at another count than planned gets a packet with the stored one,
  after the others here, or from the writer when the write was queued. What was
  planned for a stack that is gone or a place that is taken gets the first free
  place, and the client is told that too. With no place free, a queued write
  sends it by mail, as loot for full bags; a write made here is refused with
  `:item_inventory_full`.
  When the writer gives a queued write up after its last try, nothing of it is stored and `on_dropped:` (a function
  without arguments) is called, on the writer.
  Confirmed transactions can pass `check_stack_changes: true` to reject
  mismatches on existing stacks they resize or remove.

  The item counts that changed go on the event stream (`item.acquired` /
  `item.removed`, `BezgelorWorld.EconomyEvents`) with `opts[:reason]` as the
  source or sink; without one, the reason of the operation's item packets
  (`:loot`, `:quest`, `:mail`, ...) or `:unknown`. Moves between bags and the
  bank change no count and emit nothing.
  """
  @spec commit(%__MODULE__{}, keyword()) :: {:ok, [struct()]} | {:error, term()}
  def commit(%__MODULE__{} = model, opts \\ []) do
    with {:ok, ids} <- reserve_ids(model),
         changes = check_stack_changes(changes(model, ids), opts),
         {:ok, corrections} <- persist(model, changes, ids, opts) do
      rows = new_rows(changes)

      packets =
        Enum.flat_map(model.packets, fn
          # One message shows a new item as these changes leave it (none when it is gone again), so
          # what happened to it in between is not told: the client has no such item to change yet.
          {:item_add, ref, reason} ->
            for id <- List.wrap(ids[ref]), do: ServerItemAdd.from_db(Map.fetch!(rows, id), reason)

          {:item_resend, {:new, _ref}} ->
            []

          %{guid: {:new, _ref}} ->
            []

          {:item_resend, guid} ->
            [resend(model, guid)]

          packet ->
            [packet]
        end)

      # Inside a transaction that may still roll back, the caller emits after it
      # commits (`emit: false`, then `EconomyEvents.items/4` with `item_deltas/1`).
      if Keyword.get(opts, :emit, true) do
        BezgelorWorld.EconomyEvents.items(
          model.character_id,
          item_deltas(model),
          Keyword.get_lazy(opts, :reason, fn -> packet_reason(model) end)
        )
      end

      {:ok, packets ++ corrections}
    end
  end

  defp check_stack_changes(changes, opts) do
    if Keyword.get(opts, :check_stack_changes, false) do
      checks =
        Enum.flat_map(changes, fn
          {:quantity, before, _} -> [{:check_stack, before}]
          {:delete, before} -> [{:check_stack, before}]
          _ -> []
        end)

      checks ++ changes
    else
      changes
    end
  end

  # `{:ok, packets}` with the counts that ended differently than planned (none yet when queued).
  defp persist(_model, [], _ids, _opts), do: {:ok, []}

  defp persist(%{character_id: cid} = model, changes, ids, opts) do
    cond do
      not write_behind?(cid, opts) ->
        # Queued commits first: these changes may refer to their rows.
        flush? = is_integer(cid) and Keyword.get(opts, :flush_pending, true)

        # `write_changes/2` drops the session cache once the transaction has ended.
        with :ok <- if(flush?, do: WriteBehind.flush(cid, [:inventory]), else: :ok),
             {:ok, _rows, shifts} <- WriteBehind.refuse_locked(fn -> Db.write_changes(changes) end),
             do: {:ok, stored_counts(cid, shifts)}

      WriteBehind.session?(cid) ->
        # The cache holds what the client is told now; the job leaves it alone when it commits
        # (`session: :keep`), and a job that is dropped (the database never got it) forgets it.
        WriteBehind.session_put(cid, :inventory, model.cache_version, settled(model, ids))

        WriteBehind.enqueue(cid, :inventory, fn -> write_queued(cid, changes, session: :keep) end,
          what: "inventory (#{length(changes)} changes)",
          after: fn
            :ok ->
              :ok

            _failed ->
              WriteBehind.invalidate(cid, :inventory)
              dropped(opts)
          end
        )

        {:ok, []}

      true ->
        token = WriteBehind.put_overlay(cid, :inventory, settled(model, ids))

        WriteBehind.enqueue(cid, :inventory, fn -> write_queued(cid, changes, []) end,
          what: "inventory (#{length(changes)} changes)",
          after: fn result ->
            WriteBehind.clear_overlay(cid, :inventory, token)
            if match?({:error, _}, result), do: dropped(opts)
          end
        )

        {:ok, []}
    end
  end

  # The writer gave the write up: nothing of it is stored (`on_dropped:`).
  defp dropped(opts), do: Keyword.get(opts, :on_dropped, fn -> :ok end).()

  # On the character's writer: the packets are with the client already.
  defp write_queued(cid, changes, opts) do
    opts = Keyword.put(opts, :no_room, &mail_rest(cid, &1))

    with {:ok, _rows, [_ | _] = shifts} <- Db.write_changes(changes, opts) do
      BezgelorDb.Repo.after_transaction(fn ->
        Enum.each(stored_counts(cid, shifts), &BezgelorWorld.Social.send_to(cid, &1))
      end)
    end
  end

  # The bags filled up before the write. The mail is part of the write's transaction; without it
  # nothing is written, and the writer tries again.
  defp mail_rest(cid, %{item_id: item_id} = attrs) do
    count = Map.get(attrs, :quantity, 1)

    case BezgelorWorld.Mail.send_loot(cid, item_id, count, attrs) do
      {:ok, _mail} ->
        Logger.info("[Loot] no place left for item #{item_id} x#{count}: sent by mail", character_id: cid)

      {:error, reason} ->
        BezgelorDb.Repo.rollback({:mail, reason})
    end
  end

  # Another process changed these stacks as well, so they ended at another count than the
  # packets say (`planned`, 0 when they deleted it): packets with the stored one. `:moved` is a new
  # item in another place than the packets say.
  defp stored_counts(cid, shifts) do
    Enum.flat_map(shifts, fn {guid, planned} ->
      case Db.get_item(cid, guid) do
        item when planned == :moved ->
          [%ServerItemDelete{guid: guid, reason: :no_reason}] ++
            if(item, do: [ServerItemAdd.from_db(item, :no_reason)], else: [])

        %{quantity: ^planned} -> []
        nil when planned == 0 -> []
        nil -> [%ServerItemDelete{guid: guid, reason: :no_reason}]
        item when planned == 0 -> [ServerItemAdd.from_db(item, :no_reason)]
        item -> [%ServerItemStackCountUpdate{guid: guid, stack_count: item.quantity}]
      end
    end)
  end

  defp write_behind?(cid, opts) do
    Keyword.get(opts, :write_behind, false) and is_integer(cid) and WriteBehind.enabled?() and
      not BezgelorDb.Repo.in_transaction?()
  end

  # New rows as the database will hold them, by id (what ServerItemAdd is built from).
  defp new_rows(changes) do
    for {:insert, %{id: id} = attrs} <- changes, into: %{}, do: {id, new_row(attrs)}
  end

  defp new_row(attrs) do
    %InventoryItem{}
    |> InventoryItem.changeset(attrs)
    |> Ecto.Changeset.apply_changes()
    |> Map.put(:id, attrs.id)
  end

  # Every item as stored once `model` is written: the overlay `load/1` reads while
  # a write-behind commit is queued.
  defp settled(model, ids) do
    new = model |> changes(ids) |> new_rows()

    for item <- items(model) do
      case item.id do
        {:new, _} = ref ->
          Map.fetch!(new, Map.fetch!(ids, ref))

        _id ->
          stored =
            Map.merge(item.stored, %{
              container_type: @containers[item.location],
              bag_index: 0,
              slot: item.index,
              quantity: item.quantity
            })

          if item.location == @equipped and item.info.bag?,
            do: Map.put(stored, :max_stack, item.info.max_stack),
            else: stored
      end
    end
  end

  # Database ids for the model's new items (`{:new, ref} => id`), from a small
  # per-process stash of reserved ids.
  @id_batch 32

  defp reserve_ids(%{new_items: []}), do: {:ok, %{}}

  defp reserve_ids(model) do
    current = Map.new(items(model), &{&1.id, &1})
    refs = Enum.filter(model.new_items, &Map.has_key?(current, &1))
    n = length(refs)
    stash = Process.get(:bezgelor_item_id_stash, [])

    stash =
      if length(stash) >= n,
        do: stash,
        else: stash ++ Db.reserve_item_ids(max(n - length(stash), @id_batch))

    {taken, rest} = Enum.split(stash, n)
    Process.put(:bezgelor_item_id_stash, rest)
    {:ok, refs |> Enum.zip(taken) |> Map.new()}
  rescue
    error -> {:error, {:reserve_ids, Exception.message(error)}}
  end

  @doc "How many of each item id the model gained or lost since it was loaded: `[{item_id, delta}]` (pure)."
  @spec item_deltas(%__MODULE__{}) :: [{non_neg_integer(), integer()}]
  def item_deltas(%__MODULE__{} = model) do
    count = fn items ->
      Enum.reduce(items, %{}, fn i, acc ->
        Map.update(acc, i.item_id, i.quantity, &(&1 + i.quantity))
      end)
    end

    before = count.(Map.values(model.original))
    now = count.(items(model))

    (Map.keys(before) ++ Map.keys(now))
    |> Enum.uniq()
    |> Enum.map(&{&1, Map.get(now, &1, 0) - Map.get(before, &1, 0)})
    |> Enum.reject(fn {_id, delta} -> delta == 0 end)
    |> Enum.sort()
  end

  defp packet_reason(model) do
    Enum.find_value(model.packets, :unknown, fn
      {:item_add, _ref, reason} when reason not in [nil, :no_reason] -> reason
      %{reason: reason} when is_atom(reason) and reason not in [nil, :no_reason] -> reason
      _ -> nil
    end)
  end
end
