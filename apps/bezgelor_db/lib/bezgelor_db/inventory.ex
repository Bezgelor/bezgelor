defmodule BezgelorDb.Inventory do
  @moduledoc """
  Inventory management context.

  ## Overview

  Manages character inventory including:
  - Adding/removing items with auto-stacking
  - Moving items between slots
  - Bag management
  - Equipment handling

  ## Auto-Stacking

  When adding stackable items, the system automatically:
  1. Finds existing stacks of the same item
  2. Fills partial stacks up to max_stack
  3. Creates new stacks in empty slots for overflow
  """

  import Ecto.Query
  alias BezgelorDb.{Characters, Repo, WriteBehind}
  alias BezgelorDb.Schema.{Bag, InventoryItem}
  alias BezgelorDb.WornCache

  # NexusForever InventoryLocation capacities (Inventory 16, PlayerBank 32) and
  # the EquippedItem indexes that hold inventory bags (Bag0-3) and bank bags.
  @default_backpack_size 16
  @default_bank_size 32
  @bag_equipped_slots 17..20
  @bank_bag_equipped_slots 21..30
  @max_bag_slots 4

  # Bag Management

  @doc "Get all bags for a character."
  @spec get_bags(integer()) :: [Bag.t()]
  def get_bags(character_id) do
    Bag
    |> where([b], b.character_id == ^character_id)
    |> order_by([b], b.bag_index)
    |> Repo.all()
  end

  @doc "Get a specific bag."
  @spec get_bag(integer(), integer()) :: Bag.t() | nil
  def get_bag(character_id, bag_index) do
    Repo.get_by(Bag, character_id: character_id, bag_index: bag_index)
  end

  @doc "Initialize character bags (create backpack)."
  @spec init_bags(integer()) :: {:ok, Bag.t()} | {:error, term()}
  def init_bags(character_id) do
    %Bag{}
    |> Bag.changeset(%{
      character_id: character_id,
      bag_index: 0,
      size: @default_backpack_size
    })
    |> Repo.insert()
  end

  @doc "Equip a bag in a slot."
  @spec equip_bag(integer(), integer(), integer(), integer()) ::
          {:ok, Bag.t()} | {:error, term()}
  def equip_bag(character_id, bag_index, item_id, size) when bag_index in 1..@max_bag_slots do
    case get_bag(character_id, bag_index) do
      nil ->
        %Bag{}
        |> Bag.changeset(%{
          character_id: character_id,
          bag_index: bag_index,
          item_id: item_id,
          size: size
        })
        |> Repo.insert()

      existing ->
        existing
        |> Bag.changeset(%{item_id: item_id, size: size})
        |> Repo.update()
    end
  end

  @doc "Get total bag capacity for a character."
  @spec total_capacity(integer()) :: integer()
  def total_capacity(character_id) do
    Bag
    |> where([b], b.character_id == ^character_id)
    |> Repo.aggregate(:sum, :size) || @default_backpack_size
  end

  # Item Management

  @doc "Get all items in character inventory."
  @spec get_items(integer()) :: [InventoryItem.t()]
  def get_items(character_id), do: get_items(character_id, [])

  @doc """
  Get the character's items, optionally restricted to one container.
  Pass `flush_pending: false` if the caller drained its writer before locking.
  """
  @spec get_items(integer(), atom() | keyword()) :: [InventoryItem.t()]
  def get_items(character_id, opts) when is_list(opts) do
    if Keyword.get(opts, :flush_pending, true), do: WriteBehind.flush(character_id, [:inventory])

    InventoryItem
    |> where([i], i.character_id == ^character_id)
    |> order_by([i], [i.container_type, i.bag_index, i.slot])
    |> Repo.all()
  end

  def get_items(character_id, container_type) do
    WriteBehind.flush(character_id, [:inventory])

    InventoryItem
    |> where([i], i.character_id == ^character_id and i.container_type == ^container_type)
    |> order_by([i], [i.bag_index, i.slot])
    |> Repo.all()
  end

  @doc """
  The items of an online character from its session cache
  (`BezgelorDb.WriteBehind`, "The session cache"): `{:session, items, version}`,
  with no flush and no query when the cache holds them, and read from the
  database (flush, then query) and cached when it does not. `version` is what
  `BezgelorDb.WriteBehind.session_put/4` needs to know the cache is unchanged
  since; it is nil when the queued writes were not made in time, and `items` lack
  them then. The order of `items` is not specified.

  `:closed` when the character has no session, and inside a transaction (which
  must see its own writes and must not show its uncommitted ones to anyone
  else): the caller reads the database.
  """
  @spec load_items(integer()) :: {:session, [InventoryItem.t()], integer() | nil} | :closed
  def load_items(character_id) do
    if Repo.transacting?() do
      :closed
    else
      case WriteBehind.session_read(character_id, :inventory) do
        {:hit, items, version} ->
          {:session, items, version}

        {:miss, version} ->
          # The version was taken before the read: a write in between keeps this from landing.
          flushed = WriteBehind.flush(character_id, [:inventory])
          items = get_items(character_id, flush_pending: false)

          if flushed == :ok do
            WriteBehind.session_fill(character_id, :inventory, version, items)
            {:session, items, version}
          else
            # These rows lack what still waits: they aren't kept, nor is a state built on them.
            {:session, items, nil}
          end

        :closed ->
          :closed
      end
    end
  end

  @doc """
  The character enters the world: open its session cache and read its items
  (flushing what is queued first), which fills it. Returns the items.
  """
  @spec seed_session(integer()) :: [InventoryItem.t()]
  def seed_session(character_id) do
    WriteBehind.open_session(character_id)

    case load_items(character_id) do
      {:session, items, _version} -> items
      :closed -> get_items(character_id)
    end
  end

  @doc "Get item at a specific location."
  @spec get_item_at(integer(), atom(), integer(), integer()) :: InventoryItem.t() | nil
  def get_item_at(character_id, container_type, bag_index, slot) do
    WriteBehind.flush(character_id, [:inventory])

    Repo.get_by(InventoryItem,
      character_id: character_id,
      container_type: container_type,
      bag_index: bag_index,
      slot: slot
    )
  end

  @doc """
  Add item to inventory with auto-stacking.

  Returns {:ok, items} where items is list of affected items,
  or {:error, :inventory_full} if no space.
  """
  @spec add_item(integer(), integer(), integer(), map()) ::
          {:ok, [InventoryItem.t()]} | {:error, :inventory_full | term()}
  def add_item(character_id, item_id, quantity, opts \\ %{}) do
    max_stack = Map.get(opts, :max_stack, 1)
    container_type = Map.get(opts, :container_type, :bag)

    Repo.transaction(fn ->
      remaining = add_to_existing_stacks(character_id, item_id, quantity, max_stack, container_type)

      if remaining > 0 do
        case create_new_stacks(character_id, item_id, remaining, max_stack, container_type, opts) do
          {:ok, items} -> items
          {:error, reason} -> Repo.rollback(reason)
        end
      else
        # All added to existing stacks
        []
      end
    end)
    |> worn_changed(character_id, [container_type])
  end

  @doc "Remove quantity of an item from inventory."
  @spec remove_item(integer(), integer(), integer()) ::
          {:ok, integer()} | {:error, :insufficient_quantity}
  def remove_item(character_id, item_id, quantity) do
    items =
      InventoryItem
      |> where([i], i.character_id == ^character_id and i.item_id == ^item_id)
      |> order_by([i], asc: i.quantity)  # Remove from smallest stacks first
      |> Repo.all()

    total_available = Enum.sum(Enum.map(items, & &1.quantity))

    if total_available < quantity do
      {:error, :insufficient_quantity}
    else
      Repo.transaction(fn ->
        do_remove_quantity(items, quantity)
      end)
      |> worn_changed(character_id, Enum.map(items, & &1.container_type))
    end
  end

  @doc "Remove a specific item instance."
  @spec remove_item_at(integer(), atom(), integer(), integer()) ::
          {:ok, InventoryItem.t()} | {:error, :not_found}
  def remove_item_at(character_id, container_type, bag_index, slot) do
    case get_item_at(character_id, container_type, bag_index, slot) do
      nil -> {:error, :not_found}
      item -> item |> Repo.delete() |> worn_changed(character_id, [container_type])
    end
  end

  @doc "Move item to a new location."
  @spec move_item(InventoryItem.t(), atom(), integer(), integer()) ::
          {:ok, InventoryItem.t()} | {:error, :slot_occupied | term()}
  def move_item(item, container_type, bag_index, slot) do
    # Check if destination is occupied
    case get_item_at(item.character_id, container_type, bag_index, slot) do
      nil ->
        item
        |> InventoryItem.move_changeset(%{
          container_type: container_type,
          bag_index: bag_index,
          slot: slot
        })
        |> Repo.update()
        |> worn_changed(item.character_id, [item.container_type, container_type])

      _existing ->
        {:error, :slot_occupied}
    end
  end

  @doc "Swap two items."
  @spec swap_items(InventoryItem.t(), InventoryItem.t()) ::
          {:ok, {InventoryItem.t(), InventoryItem.t()}} | {:error, term()}
  def swap_items(item1, item2) do
    Repo.transaction(fn ->
      # Store original locations
      loc1 = {item1.container_type, item1.bag_index, item1.slot}
      loc2 = {item2.container_type, item2.bag_index, item2.slot}

      # Move item1 to temporary location
      {:ok, item1} =
        item1
        |> InventoryItem.move_changeset(%{container_type: :trade, bag_index: 99, slot: 0})
        |> Repo.update()

      # Move item2 to item1's original location
      {:ok, item2} =
        item2
        |> InventoryItem.move_changeset(%{
          container_type: elem(loc1, 0),
          bag_index: elem(loc1, 1),
          slot: elem(loc1, 2)
        })
        |> Repo.update()

      # Move item1 to item2's original location
      {:ok, item1} =
        item1
        |> InventoryItem.move_changeset(%{
          container_type: elem(loc2, 0),
          bag_index: elem(loc2, 1),
          slot: elem(loc2, 2)
        })
        |> Repo.update()

      {item1, item2}
    end)
    |> worn_changed(item1.character_id, [item1.container_type, item2.container_type])
  end

  @doc "Stack items if possible."
  @spec stack_items(InventoryItem.t(), InventoryItem.t()) ::
          {:ok, {InventoryItem.t() | nil, InventoryItem.t()}} | {:error, :cannot_stack}
  def stack_items(source, target) do
    cond do
      source.item_id != target.item_id ->
        {:error, :cannot_stack}

      target.quantity >= target.max_stack ->
        {:error, :cannot_stack}

      true ->
        space_in_target = target.max_stack - target.quantity
        to_transfer = min(source.quantity, space_in_target)

        Repo.transaction(fn ->
          # Add to target
          {:ok, target} =
            target
            |> InventoryItem.stack_changeset(%{quantity: target.quantity + to_transfer})
            |> Repo.update()

          # Remove from source
          if source.quantity <= to_transfer do
            {:ok, _} = Repo.delete(source)
            {nil, target}
          else
            {:ok, source} =
              source
              |> InventoryItem.stack_changeset(%{quantity: source.quantity - to_transfer})
              |> Repo.update()

            {source, target}
          end
        end)
        |> worn_changed(target.character_id, [])
    end
  end

  @doc """
  Split a stack into two parts.

  Takes a source item and creates a new stack at the destination location
  with the specified quantity. Updates the source stack's quantity accordingly.

  ## Parameters
    - source_item: The item to split from
    - character_id: The character ID (for ownership verification)
    - quantity: Amount to split off to the new stack
    - dest_container: Destination container type
    - dest_bag_index: Destination bag index
    - dest_slot: Destination slot

  ## Returns
    - `{:ok, {updated_source, new_stack}}` on success
    - `{:error, :invalid_quantity}` if quantity is invalid
    - `{:error, :slot_occupied}` if destination is occupied
  """
  @spec split_stack(InventoryItem.t(), integer(), atom(), integer(), integer()) ::
          {:ok, {InventoryItem.t(), InventoryItem.t()}} | {:error, atom()}
  def split_stack(source_item, quantity, dest_container, dest_bag_index, dest_slot) do
    cond do
      quantity <= 0 or quantity >= source_item.quantity ->
        {:error, :invalid_quantity}

      get_item_at(source_item.character_id, dest_container, dest_bag_index, dest_slot) != nil ->
        {:error, :slot_occupied}

      true ->
        Repo.transaction(fn ->
          # Reduce source stack
          new_src_quantity = source_item.quantity - quantity

          {:ok, updated_source} =
            source_item
            |> InventoryItem.stack_changeset(%{quantity: new_src_quantity})
            |> Repo.update()

          # Create new stack at destination
          attrs = %{
            character_id: source_item.character_id,
            item_id: source_item.item_id,
            container_type: dest_container,
            bag_index: dest_bag_index,
            slot: dest_slot,
            quantity: quantity,
            max_stack: source_item.max_stack,
            durability: source_item.durability,
            bound: source_item.bound
          }

          {:ok, new_item} =
            %InventoryItem{}
            |> InventoryItem.changeset(attrs)
            |> Repo.insert()

          {updated_source, new_item}
        end)
        |> worn_changed(source_item.character_id, [source_item.container_type, dest_container])
    end
  end

  @doc "Count total quantity of an item in inventory."
  @spec count_item(integer(), integer()) :: integer()
  def count_item(character_id, item_id) do
    WriteBehind.flush(character_id, [:inventory])

    InventoryItem
    |> where([i], i.character_id == ^character_id and i.item_id == ^item_id)
    |> Repo.aggregate(:sum, :quantity) || 0
  end

  @doc "Check if character has at least quantity of an item."
  @spec has_item?(integer(), integer(), integer()) :: boolean()
  def has_item?(character_id, item_id, quantity \\ 1) do
    count_item(character_id, item_id) >= quantity
  end

  @doc """
  Inventory capacity as NexusForever computes it: the location's default
  slots (Inventory 16, PlayerBank 32) plus the size (`max_stack`, the bag
  item's MaxStackCount) of each bag equipped in EquippedItem Bag0-Bag3
  (BankBag0-9 for the bank).
  """
  @spec capacity(integer(), :bag | :bank) :: non_neg_integer()
  def capacity(character_id, container_type \\ :bag) do
    {base, slots} =
      case container_type do
        :bag -> {@default_backpack_size, Enum.to_list(@bag_equipped_slots)}
        :bank -> {@default_bank_size, Enum.to_list(@bank_bag_equipped_slots)}
      end

    bags =
      InventoryItem
      |> where(
        [i],
        i.character_id == ^character_id and i.container_type == :equipped and
          i.slot in ^slots
      )
      |> Repo.aggregate(:sum, :max_stack)

    base + (bags || 0)
  end

  @doc """
  First free index of the flat Inventory (or PlayerBank) location, as
  `{0, index}`: `bag_index` is always 0, NexusForever (and the client) address
  one flat bag whose capacity grows with equipped bags.
  """
  @spec find_empty_slot(integer(), atom()) :: {integer(), integer()} | nil
  def find_empty_slot(character_id, container_type \\ :bag) do
    WriteBehind.flush(character_id, [:inventory])
    stored_empty_slot(character_id, container_type)
  end

  # Among the rows as they are stored, without waiting for queued ones.
  defp stored_empty_slot(character_id, container_type) do
    occupied =
      InventoryItem
      |> where([i], i.character_id == ^character_id and i.container_type == ^container_type)
      |> select([i], i.slot)
      |> Repo.all()
      |> MapSet.new()

    capacity = capacity(character_id, container_type)

    case Enum.find(0..(capacity - 1)//1, &(&1 not in occupied)) do
      nil -> nil
      slot -> {0, slot}
    end
  end

  @doc "An item instance by its id (the guid the client knows it by)."
  @spec get_item(integer(), integer()) :: InventoryItem.t() | nil
  def get_item(character_id, id) do
    WriteBehind.flush(character_id, [:inventory])
    Repo.get_by(InventoryItem, character_id: character_id, id: id)
  end

  @doc "Read and lock an owned item for the current transaction. Flush pending inventory first."
  @spec get_item_for_update(integer(), integer()) :: InventoryItem.t() | nil
  def get_item_for_update(character_id, id) do
    Repo.one(
      from(i in InventoryItem,
        where: i.character_id == ^character_id and i.id == ^id,
        lock: "FOR UPDATE"
      )
    )
  end

  @doc """
  Apply a set of inventory changes atomically.

  Changes, applied in order:
    * `{:check_stack, item}` - lock and verify an original stack count before any writes
    * `{:place, item, container_type, slot}` - the item ends at that location
    * `{:quantity, item, n}` - new stack count
    * `{:max_stack, item, n}` - for an equipped bag, its size (MaxStackCount)
    * `{:durability, item, n}` - new durability (percent of the item's maximum)
    * `{:attrs, item, attrs}` - new `circuit` / `runes` state
    * `{:delete, item}`
    * `{:insert, attrs}` - a new item (`InventoryItem.changeset/2` attrs)

  Each `item` is the row as the plan read it. A change is written only to a row that is still
  there and still belongs to `item.character_id`; otherwise the whole call is `{:error,
  :stale_item}` and nothing is written (a trade that committed since the plan was made has moved
  the row to another character under the same id).

  A stack count is written as the plan's change to the count it read, not as the plan's result:
  `{:quantity, item, n}` adds `n - item.quantity` and `{:delete, item}` takes `item.quantity`, so
  loot and a craft that both planned from the same stack both count. A stack that holds less than
  the plan takes makes the whole call `{:error, :stale_stack}`. `write_changes/2` also names the
  stacks that ended at another count than planned.

  What a plan adds always arrives. What is planned for a stack that is gone by then, or that has no
  room left for all of it, becomes a new stack in the first free place of its container, and a new
  item whose place was taken goes to the first free place too. With no place free the call is
  `{:error, :item_inventory_full}` and nothing is written, or `no_room: fun` is given the item's
  attrs (`:item_id`, `:quantity`, ...) in the transaction, to bring it to the player another way.

  Placements may form cycles (swaps), so every placed item is first parked at
  a unique negative slot and the location index never sees a transient
  duplicate. Returns `{:ok, inserted_items}` in insert order.

  The session cache of every character the changes touch is invalidated once
  the transaction (this one, or the caller's) has ended. `session: :keep` leaves
  it alone: for the write-behind job of a commit whose state the cache already
  holds (`BezgelorWorld.Inventory.commit/2`).
  """
  @spec apply_changes([tuple()], keyword()) :: {:ok, [InventoryItem.t()]} | {:error, term()}
  def apply_changes(changes, opts \\ []) do
    with {:ok, items, _shifts} <- write_changes(changes, opts), do: {:ok, items}
  end

  @doc """
  As `apply_changes/2`, but `{:ok, inserted_items, shifts}`: `shifts` is `[{item_id, planned}]`,
  the stacks another writer changed as well, so that they hold another count than the plan's
  (`planned`, 0 for a delete and for a stack that was not planned). A planned new item that is in
  another place than planned is `{item_id, :moved}`.
  """
  @spec write_changes([tuple()], keyword()) ::
          {:ok, [InventoryItem.t()], [{integer(), non_neg_integer() | :moved}]} | {:error, term()}
  def write_changes(changes, opts \\ []) do
    {checks, changes} = Enum.split_with(changes, &match?({:check_stack, _}, &1))
    no_room = Keyword.get(opts, :no_room, fn _attrs -> Repo.rollback(:item_inventory_full) end)

    result =
      Repo.transaction(fn ->
        lock_rows(checks ++ changes)
        check_stacks!(checks)

        for {:place, item, _, _} <- changes do
          set_location!(item, item.container_type, -item.id)
        end

        # `rest`: what has no place yet. It gets one after the others have theirs.
        {items, shifts, rest} =
          Enum.reduce(changes, {[], [], []}, fn
            {:place, item, container_type, slot}, acc ->
              set_location!(item, container_type, slot)
              acc

            {:quantity, %{quantity: before} = item, n}, acc when n > before ->
              fill_stack(item, n, acc)

            {:quantity, item, n}, acc ->
              item |> change_stack!(n - item.quantity) |> note_shift(item, n, acc)

            {:max_stack, item, n}, acc ->
              item |> planned_row() |> Repo.update_all(set: [max_stack: n]) |> one_row!()
              acc

            {:durability, item, n}, acc ->
              item |> planned_row() |> Repo.update_all(set: [durability: n]) |> one_row!()
              acc

            {:attrs, item, attrs}, acc ->
              item |> planned_row() |> Repo.update_all(set: Map.to_list(attrs)) |> one_row!()
              acc

            {:delete, item}, acc ->
              item |> take_stack!() |> note_shift(item, 0, acc)

            # `id` when the caller reserved it (`reserve_item_ids/1`): the client already has it.
            {:insert, attrs}, {items, shifts, rest} ->
              case insert_item(attrs) do
                {:ok, item} -> {[item | items], shifts, rest}
                :occupied -> {items, shifts, [attrs | rest]}
              end
          end)

        rest |> Enum.reverse() |> Enum.reduce({items, shifts}, &place_rest(&1, &2, no_room))
      end)

    for character_id <- changes |> Enum.map(&wearer/1) |> Enum.uniq(),
        do: WornCache.invalidate(character_id, :equipped)

    if Keyword.get(opts, :session) != :keep,
      do: session_changed(changes |> Enum.map(&owner/1) |> Enum.uniq())

    with {:ok, {items, shifts}} <- result, do: {:ok, Enum.reverse(items), Enum.reverse(shifts)}
  end

  # The character whose items a change of `apply_changes/1` touches, or nil.
  defp owner({:insert, attrs}), do: Map.get(attrs, :character_id)

  defp owner(change) when is_tuple(change) and tuple_size(change) > 1,
    do: Map.get(elem(change, 1), :character_id)

  defp owner(_change), do: nil

  # The character whose worn items a change of `apply_changes/1` alters, or nil. A stack count,
  # durability or runes leave the same items worn.
  defp wearer({:place, %{container_type: from} = item, to, _})
       when from == :equipped or to == :equipped,
       do: item.character_id

  defp wearer({:delete, %{container_type: :equipped} = item}), do: item.character_id
  defp wearer({:insert, %{container_type: :equipped} = attrs}), do: attrs.character_id
  defp wearer(_change), do: nil

  # Passes `result` on, forgetting the cached equipment when one of `containers` is the equipment.
  defp worn_changed(result, character_id, containers) do
    if :equipped in containers, do: WornCache.invalidate(character_id, :equipped)
    session_changed([character_id])
    result
  end

  # The items of these characters changed behind the session cache's back: drop what it holds
  # once the transaction has ended (the caller's, if the write is inside one). Passing a
  # character without a session costs one ETS lookup.
  defp session_changed(character_ids) do
    ids = for id <- character_ids, is_integer(id), do: id

    if ids != [],
      do:
        Repo.after_transaction(fn -> Enum.each(ids, &WriteBehind.invalidate(&1, :inventory)) end)

    :ok
  end

  @doc """
  The items of these characters were changed by a write outside this context
  (`BezgelorDb.Trades`): drop their session caches once the transaction has ended.
  """
  @spec items_changed([integer()]) :: :ok
  def items_changed(character_ids), do: session_changed(character_ids)

  # Two changes of the same items take their rows in one order.
  defp lock_rows(changes) do
    ids = for change <- changes, elem(change, 0) != :insert, uniq: true, do: elem(change, 1).id

    if length(ids) > 1 do
      Repo.all(
        from(i in InventoryItem,
          where: i.id in ^ids,
          order_by: i.id,
          select: i.id,
          lock: "FOR NO KEY UPDATE"
        )
      )
    end

    :ok
  end

  defp check_stacks!([]), do: :ok

  defp check_stacks!(checks) do
    # Lock in a consistent order for opposite moves, in one round trip even for Sell Junk.
    ids = for {:check_stack, item} <- checks, do: item.id
    expected = MapSet.new(checks, fn {:check_stack, i} -> {i.id, i.character_id, i.quantity} end)

    locked =
      Repo.all(
        from(i in InventoryItem,
          where: i.id in ^ids,
          order_by: i.id,
          select: {i.id, i.character_id, i.quantity},
          lock: "FOR NO KEY UPDATE"
        )
      )

    if MapSet.new(locked) != expected, do: Repo.rollback(:stale_stack)
  end

  @doc """
  Reserve `n` ids from `inventory_items`' sequence, for items whose guid the
  client is told before the row is written (`BezgelorWorld.Inventory.commit/2`).
  `nextval` is not transactional and needs no commit to disk, so this is fast
  even when writes are slow; an id never used leaves a gap, nothing else.
  """
  @spec reserve_item_ids(non_neg_integer()) :: [pos_integer()]
  def reserve_item_ids(0), do: []

  def reserve_item_ids(n) when is_integer(n) and n > 0 do
    %{rows: rows} =
      Repo.query!("SELECT nextval(pg_get_serial_sequence('inventory_items', 'id')) FROM generate_series(1, $1)", [n])

    List.flatten(rows)
  end

  @doc """
  Set the durability (percent of maximum, clamped to 0-100) of items by
  database id: `[{id, percent}]`. Returns the `{id, percent}` pairs written.
  One transaction, idempotent.
  """
  @spec set_durabilities([{integer(), integer()}]) :: {:ok, [{integer(), integer()}]} | {:error, term()}
  def set_durabilities(pairs) do
    pairs = Enum.map(pairs, fn {id, n} -> {id, n |> max(0) |> min(100)} end)

    result =
      Repo.transaction(fn ->
        for {id, n} <- pairs do
          InventoryItem |> where([i], i.id == ^id) |> Repo.update_all(set: [durability: n])
        end

        owners =
          InventoryItem
          |> where([i], i.id in ^Enum.map(pairs, &elem(&1, 0)))
          |> select([i], i.character_id)
          |> distinct(true)
          |> Repo.all()

        {pairs, owners}
      end)

    case result do
      {:ok, {pairs, owners}} ->
        session_changed(owners)
        {:ok, pairs}

      {:error, _} = error ->
        error
    end
  end

  defp set_location!(item, container_type, slot) do
    item
    |> planned_row()
    |> Repo.update_all(set: [container_type: container_type, bag_index: 0, slot: slot])
    |> one_row!()
  end

  # The row a change of `apply_changes/2` was planned for: by its id and by the character it belonged
  # to when the plan was made. A trade moves a row to another character without changing its id, so the
  # id alone would let a plan made before the trade change the new owner's item.
  defp planned_row(%{id: id, character_id: character_id}) when is_integer(character_id),
    do: where(InventoryItem, [i], i.id == ^id and i.character_id == ^character_id)

  # Add `delta` to the stack as it is now, in one statement; returns the new count.
  defp change_stack!(item, delta) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    item
    |> planned_row()
    |> where([i], i.quantity + ^delta > 0)
    |> select([i], i.quantity)
    |> Repo.update_all(inc: [quantity: delta], set: [updated_at: now])
    |> case do
      {1, [count]} -> count
      {0, _} -> empty_stack!(item, delta)
    end
  end

  # A delete takes the count the plan read; what came to the stack since then stays.
  defp take_stack!(item) do
    case item |> planned_row() |> where([i], i.quantity == ^item.quantity) |> Repo.delete_all() do
      {1, _} -> 0
      {0, _} -> change_stack!(item, -item.quantity)
    end
  end

  # `delta` leaves nothing of the stack: it is gone, or it holds less than the plan takes.
  defp empty_stack!(item, delta) do
    case item |> planned_row() |> where([i], i.quantity == ^(-delta)) |> Repo.delete_all() do
      {1, _} ->
        0

      {0, _} ->
        Repo.rollback(if Repo.exists?(planned_row(item)), do: :stale_stack, else: :stale_item)
    end
  end

  defp note_shift(planned, _item, planned, acc), do: acc

  defp note_shift(_count, item, planned, {items, shifts, rest}),
    do: {items, [{item.id, planned} | shifts], rest}

  # Add to a stack, up to its limit (never below the count the plan itself made of it). What it has
  # no room for, or all of it when the stack is gone, is left for a new stack (`place_rest/3`).
  defp fill_stack(item, n, acc) do
    gain = n - item.quantity
    limit = max(item.max_stack, n)

    case add_units(item, gain, limit) do
      {1, [count]} ->
        note_shift(count, item, n, acc)

      {0, _} ->
        held =
          item |> planned_row() |> select([i], i.quantity) |> lock("FOR NO KEY UPDATE") |> Repo.one()

        added = if held, do: (limit - held) |> max(0) |> min(gain), else: 0
        if added > 0, do: {1, _} = add_units(item, added, limit)

        {items, shifts, rest} = note_shift((held || 0) + added, item, n, acc)
        left = gain - added
        {items, shifts, if(left > 0, do: [new_stack(item, left) | rest], else: rest)}
    end
  end

  defp add_units(item, n, limit) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    item
    |> planned_row()
    |> where([i], i.quantity <= ^(limit - n))
    |> select([i], i.quantity)
    |> Repo.update_all(inc: [quantity: n], set: [updated_at: now])
  end

  defp new_stack(item, quantity) do
    item
    |> Map.take([:character_id, :item_id, :container_type, :max_stack, :durability, :bound])
    |> Map.put(:quantity, quantity)
  end

  # The first free place, for an item whose planned place was taken (its `id` is told already) or for
  # what a stack has no room for (it gets its id here).
  defp place_rest(attrs, {items, shifts}, no_room) do
    told = Map.get(attrs, :id)

    with {bag_index, slot} <- stored_empty_slot(attrs.character_id, container(attrs)),
         {:ok, item} <- attrs |> Map.merge(%{bag_index: bag_index, slot: slot}) |> insert_item() do
      {[item | items], [{item.id, if(told, do: :moved, else: 0)} | shifts]}
    else
      # Taken since it was looked up: that row is stored now, and the next look sees it.
      :occupied ->
        place_rest(attrs, {items, shifts}, no_room)

      nil ->
        no_room.(attrs)
        {items, if(told, do: [{told, Map.get(attrs, :quantity, 1)} | shifts], else: shifts)}
    end
  end

  # `:occupied`: another item is in that place of the bags or the bank. The savepoint keeps the
  # transaction usable after that answer.
  defp insert_item(attrs) do
    %InventoryItem{id: Map.get(attrs, :id)}
    |> InventoryItem.changeset(attrs)
    |> Repo.insert(mode: :savepoint)
    |> case do
      {:ok, item} ->
        {:ok, item}

      {:error, changeset} ->
        if container(attrs) in [:bag, :bank] and place_taken?(changeset),
          do: :occupied,
          else: Repo.rollback(changeset)
    end
  end

  defp container(attrs), do: Map.get(attrs, :container_type, :bag)

  defp place_taken?(changeset) do
    Enum.any?(changeset.errors, fn {_field, {_message, opts}} ->
      opts[:constraint_name] == "inventory_items_location_index"
    end)
  end

  # The row is gone or is another character's now: the plan is stale and nothing of it is written.
  defp one_row!({1, _}), do: :ok
  defp one_row!({0, _}), do: Repo.rollback(:stale_item)

  # Private Functions

  defp add_to_existing_stacks(character_id, item_id, quantity, max_stack, container_type) do
    if max_stack <= 1 do
      quantity
    else
      # Find existing partial stacks
      partial_stacks =
        InventoryItem
        |> where([i],
          i.character_id == ^character_id and
          i.item_id == ^item_id and
          i.container_type == ^container_type and
          i.quantity < i.max_stack
        )
        |> order_by([i], desc: i.quantity)  # Fill fullest stacks first
        |> Repo.all()

      Enum.reduce_while(partial_stacks, quantity, fn stack, remaining ->
        if remaining <= 0 do
          {:halt, 0}
        else
          space = stack.max_stack - stack.quantity
          to_add = min(remaining, space)

          {:ok, _} =
            stack
            |> InventoryItem.stack_changeset(%{quantity: stack.quantity + to_add})
            |> Repo.update()

          {:cont, remaining - to_add}
        end
      end)
    end
  end

  defp create_new_stacks(character_id, item_id, quantity, max_stack, container_type, opts) do
    stacks_needed = ceil(quantity / max_stack)

    items =
      Enum.reduce_while(1..stacks_needed, {quantity, []}, fn _i, {remaining, acc} ->
        case find_empty_slot(character_id, container_type) do
          nil ->
            {:halt, {:error, :inventory_full}}

          {bag_index, slot} ->
            stack_size = min(remaining, max_stack)

            attrs =
              Map.merge(opts, %{
                character_id: character_id,
                item_id: item_id,
                container_type: container_type,
                bag_index: bag_index,
                slot: slot,
                quantity: stack_size,
                max_stack: max_stack
              })

            case %InventoryItem{} |> InventoryItem.changeset(attrs) |> Repo.insert() do
              {:ok, item} ->
                {:cont, {remaining - stack_size, [item | acc]}}

              {:error, _} = err ->
                {:halt, err}
            end
        end
      end)

    case items do
      {:error, _} = err -> err
      {_remaining, item_list} -> {:ok, Enum.reverse(item_list)}
    end
  end

  defp do_remove_quantity(items, quantity) do
    {removed, _} =
      Enum.reduce_while(items, {0, quantity}, fn item, {total_removed, remaining} ->
        if remaining <= 0 do
          {:halt, {total_removed, 0}}
        else
          to_remove = min(item.quantity, remaining)

          if to_remove >= item.quantity do
            {:ok, _} = Repo.delete(item)
          else
            {:ok, _} =
              item
              |> InventoryItem.stack_changeset(%{quantity: item.quantity - to_remove})
              |> Repo.update()
          end

          {:cont, {total_removed + to_remove, remaining - to_remove}}
        end
      end)

    removed
  end

  # ============================================================================
  # Currency Management
  # ============================================================================

  alias BezgelorDb.Schema.CharacterCurrency

  # NexusForever CurrencyType ids (CurrencyType.tbl) for our currency columns.
  # War coins (NF enum 15) and Protostar notes have no CurrencyType.tbl row, so
  # the client's Money[] has no slot for them.
  @currency_type_fields %{
    1 => :gold,
    2 => :renown,
    3 => :elder_gems,
    4 => :crafting_vouchers,
    5 => :prestige,
    6 => :shade_silver,
    7 => :glory,
    9 => :cold_cash
  }

  @doc "Currency column for a NexusForever CurrencyType id (nil if not stored)."
  @spec currency_field(non_neg_integer()) :: atom() | nil
  def currency_field(currency_type_id), do: Map.get(@currency_type_fields, currency_type_id)

  @doc """
  A character's money by NexusForever CurrencyType id (`%{1 => credits, ...}`),
  only for currencies the client knows. Empty when the character has no
  currency row. Pass `flush_pending: false` after draining the writer before taking locks.
  """
  @spec money(integer(), keyword()) :: %{pos_integer() => non_neg_integer()}
  def money(character_id, opts \\ []) do
    if Keyword.get(opts, :flush_pending, true), do: WriteBehind.flush(character_id, [:currency])

    case Repo.get_by(CharacterCurrency, character_id: character_id) do
      nil -> %{}
      currency -> Map.new(@currency_type_fields, fn {id, field} -> {id, Map.get(currency, field) || 0} end)
    end
  end

  @doc """
  Get all currencies for a character.

  Returns a list of currency maps with type, name, amount, and icon.
  Creates currency record if it doesn't exist.
  """
  @spec get_currencies(integer()) :: [map()]
  def get_currencies(character_id) do
    WriteBehind.flush(character_id, [:currency])
    currency = get_or_create_currency(character_id)

    CharacterCurrency.currency_fields()
    |> Enum.map(fn field ->
      info = CharacterCurrency.currency_info(field)
      amount = Map.get(currency, field, 0)

      %{
        type: field,
        name: info.name,
        amount: amount,
        icon: info.icon,
        max: info[:max]
      }
    end)
  end

  @doc """
  Get or create a character's currency record. Raises when there is none and it
  cannot be made; a caller that must not raise uses `modify_currency/3` or
  `add_currency_behind/3`.
  """
  @spec get_or_create_currency(integer()) :: CharacterCurrency.t()
  def get_or_create_currency(character_id) do
    case fetch_or_create_currency(character_id) do
      {:ok, currency} -> currency
      {:error, reason} -> raise "no currency row for character #{character_id}: #{inspect(reason.errors)}"
    end
  end

  defp fetch_or_create_currency(character_id) do
    case Repo.get_by(CharacterCurrency, character_id: character_id) do
      nil ->
        changeset = CharacterCurrency.changeset(%CharacterCurrency{}, %{character_id: character_id})

        # Another process may make the row first: keep that one and read it.
        with {:ok, _} <- Repo.insert(changeset, on_conflict: :nothing, conflict_target: :character_id),
             do: {:ok, Repo.get_by!(CharacterCurrency, character_id: character_id)}

      currency ->
        {:ok, currency}
    end
  end

  @doc """
  Modify a character's currency amount.

  ## Parameters

  - `character_id` - The character ID
  - `currency_type` - Currency type atom (e.g., :gold, :elder_gems)
  - `amount` - Amount to add (positive) or remove (negative)

  ## Returns

  - `{:ok, currency}` on success
  - `{:error, :insufficient_funds}` if trying to remove more than available
  - `{:error, :invalid_currency}` if currency type is invalid
  - `{:error, changeset}` if the character's currency row cannot be made

  Pass `flush_pending: false` only when the caller drained the writer before
  taking its locks and does not wait on the writer again while holding them.
  """
  @spec modify_currency(integer(), atom() | integer(), integer(), keyword()) ::
          {:ok, CharacterCurrency.t()} | {:error, term()}
  def modify_currency(character_id, currency_type, amount, opts \\ [])

  def modify_currency(character_id, currency_type, amount, opts) when is_atom(currency_type) do
    if currency_type in CharacterCurrency.currency_fields() do
      # Drain queued gains before taking the wallet, even inside a transaction.
      if Keyword.get(opts, :flush_pending, true), do: WriteBehind.flush(character_id, [:currency])

      with {:ok, result} <-
             Repo.transaction(fn ->
               case Characters.lock_for_write(character_id) do
                 :ok ->
                   modify_wallet(character_id, currency_type, amount)

                 {:error, :character_not_found} ->
                   # Keep the currency API's changeset error without attempting a doomed insert.
                   changeset =
                     %CharacterCurrency{}
                     |> CharacterCurrency.changeset(%{character_id: character_id})
                     |> Ecto.Changeset.add_error(:character_id, "does not exist",
                       constraint: :foreign,
                       constraint_name: "character_currencies_character_id_fkey"
                     )

                   {:error, changeset}
               end
             end) do
        result
      end
    else
      {:error, :invalid_currency}
    end
  end

  # Support integer currency_id for backwards compatibility
  def modify_currency(character_id, currency_id, amount, opts) when is_integer(currency_id) do
    # Map legacy integer IDs to currency types
    currency_type =
      case currency_id do
        1 -> :gold
        2 -> :elder_gems
        3 -> :renown
        4 -> :prestige
        5 -> :glory
        6 -> :crafting_vouchers
        7 -> :war_coins
        8 -> :shade_silver
        9 -> :protostar_promissory_notes
        _ -> nil
      end

    if currency_type do
      modify_currency(character_id, currency_type, amount, opts)
    else
      {:error, :invalid_currency}
    end
  end

  @doc """
  Add `amount` of renown to a character, optionally cutting it at the open world daily limit for `day`.

  Returns `{:ok, paid, total}`: what was paid and the new renown total. With `day` nil the whole amount is
  paid and the day's columns stay as they are. With a `Date` the count of that day is kept, and
  `BezgelorCore.GroupRenown.within_day/2` says what is paid and the new count; both columns are written with
  the renown in the same update. A payment of 0 writes nothing. It does not flush the writer: it is called
  from the character's writer (`BezgelorDb.WriteBehind`). In the writer it takes only the wallet lock, as
  `queue_gain/4` does (`WriteBehind.Writer.lock_group/1`): a foreground write can hold the character row
  before taking the wallet, and the writer must not carry that lock into a job that waits on it. A missing
  character is then `{:error, :character_not_found}` from the wallet's own insert, never a raise.
  """
  @spec add_renown(integer(), non_neg_integer(), Date.t() | nil) ::
          {:ok, non_neg_integer(), non_neg_integer()} | {:error, term()}
  def add_renown(character_id, amount, day \\ nil)

  def add_renown(character_id, amount, day)
      when is_integer(character_id) and is_integer(amount) and amount >= 0 do
    result =
      Repo.transaction(fn ->
        # In the writer, take the wallet lock only, as queue_gain/4 does
        # (`WriteBehind.Writer.lock_group/1`): a foreground write can hold the character
        # row before taking the wallet.
        lock = if WriteBehind.writer?(), do: :ok, else: Characters.lock_for_write(character_id)

        with :ok <- lock,
             {:ok, currency} <- lock_currency(character_id) do
          add_renown_to(currency, amount, day)
        end
      end)

    case result do
      {:ok, {:ok, paid, total}} -> {:ok, paid, total}
      {:ok, {:error, reason}} -> {:error, reason}
      {:error, reason} -> {:error, reason}
    end
  end

  defp add_renown_to(currency, amount, nil) do
    total = (currency.renown || 0) + amount

    if amount == 0 do
      {:ok, 0, currency.renown || 0}
    else
      with {:ok, updated} <- Repo.update(Ecto.Changeset.change(currency, renown: total)),
           do: {:ok, amount, updated.renown}
    end
  end

  defp add_renown_to(currency, amount, %Date{} = day) do
    today = if currency.renown_day == day, do: currency.renown_day_count || 0, else: 0
    {paid, count} = BezgelorCore.GroupRenown.within_day(today, amount)

    if paid == 0 do
      {:ok, 0, currency.renown || 0}
    else
      total = (currency.renown || 0) + paid

      changeset =
        Ecto.Changeset.change(currency, renown: total, renown_day: day, renown_day_count: count)

      with {:ok, updated} <- Repo.update(changeset),
           do: {:ok, paid, updated.renown}
    end
  end

  @doc """
  Add Elder Points to a character and pay the Elder Gems they complete.

  `week_start` is when the current week began: the stored weekly count only holds for that week. `rules`
  are the price of a gem and the weekly limit. Returns what `BezgelorCore.ElderPoints.earn/3` returns, plus
  `elder_gems`, the new gem total. Points, gems and the weekly count are written in the same update, so a
  gem is never paid without its points or the other way round.

  Queued currency gains are written first, as in `modify_currency/4`, so the gem total counts them. Inside
  the writer there is nothing to wait for, and it takes only the wallet lock, as `add_renown/3` does.
  """
  @spec add_elder_points(
          integer(),
          non_neg_integer(),
          DateTime.t(),
          BezgelorCore.ElderPoints.rules()
        ) :: {:ok, map()} | {:error, term()}
  def add_elder_points(character_id, amount, %DateTime{} = week_start, rules)
      when is_integer(character_id) and is_integer(amount) and amount >= 0 do
    WriteBehind.flush(character_id, [:currency])

    result =
      Repo.transaction(fn ->
        lock = if WriteBehind.writer?(), do: :ok, else: Characters.lock_for_write(character_id)

        with :ok <- lock,
             {:ok, currency} <- lock_currency(character_id) do
          add_elder_points_to(currency, amount, DateTime.truncate(week_start, :second), rules)
        end
      end)

    with {:ok, inner} <- result, do: inner
  end

  defp add_elder_points_to(currency, amount, week_start, rules) do
    earned = BezgelorCore.ElderPoints.earn(elder_balance(currency, week_start), amount, rules)
    total = (currency.elder_gems || 0) + earned.gems

    changeset =
      Ecto.Changeset.change(currency,
        elder_gems: total,
        elder_points: earned.points,
        elder_points_week: week_start,
        elder_points_week_count: earned.weekly
      )

    with {:ok, _} <- Repo.update(changeset), do: {:ok, Map.put(earned, :elder_gems, total)}
  end

  @doc """
  A character's Elder Points: `points` towards the next gem and `weekly`, earned since `week_start`. Both 0
  for a character without a currency row.
  """
  @spec elder_points(integer(), DateTime.t()) :: BezgelorCore.ElderPoints.balance()
  def elder_points(character_id, %DateTime{} = week_start) do
    WriteBehind.flush(character_id, [:currency])

    case Repo.get_by(CharacterCurrency, character_id: character_id) do
      nil -> %{points: 0, weekly: 0}
      currency -> elder_balance(currency, DateTime.truncate(week_start, :second))
    end
  end

  # The weekly count is that of the stored week: in any other week nothing is earned yet.
  defp elder_balance(currency, week_start) do
    weekly =
      if currency.elder_points_week == week_start, do: currency.elder_points_week_count, else: 0

    %{points: currency.elder_points, weekly: weekly}
  end

  defp modify_wallet(character_id, currency_type, amount) do
    with {:ok, currency} <- lock_currency(character_id),
         {:ok, changeset} <- CharacterCurrency.modify_changeset(currency, currency_type, amount) do
      Repo.update(changeset)
    end
  end

  # Read the current total after waiting for any concurrent debit or credit.
  defp lock_currency(character_id) do
    query =
      from(c in CharacterCurrency,
        where: c.character_id == ^character_id,
        lock: "FOR NO KEY UPDATE"
      )

    case Repo.one(query) do
      nil ->
        with {:ok, _} <-
               %CharacterCurrency{}
               |> CharacterCurrency.changeset(%{character_id: character_id})
               |> Repo.insert(on_conflict: :nothing, conflict_target: [:character_id]) do
          {:ok, Repo.one!(query)}
        end

      currency ->
        {:ok, currency}
    end
  end

  @doc """
  Get a specific currency amount for a character.
  """
  @spec get_currency(integer(), atom()) :: integer()
  def get_currency(character_id, currency_type) when is_atom(currency_type) do
    WriteBehind.flush(character_id, [:currency])
    currency = get_or_create_currency(character_id)
    Map.get(currency, currency_type, 0)
  end

  @doc """
  Add a gain (`amount` > 0) to a character's currency without waiting for the
  database: the new total is returned at once and the write is queued on the
  character's writer (`BezgelorDb.WriteBehind`, tag `:currency`). Used where
  the client is told right away (loot). Inside a transaction, or with
  write-behind off, it is `modify_currency/3`.

  The total is the last one told (the overlay, while a gain is queued) or the
  stored one, plus `amount`, capped as `modify_currency/3` caps it.

  When the stored total cannot be read (the row cannot be made, the database
  fails) the gain is queued all the same and `{:queued, reason}` is returned:
  there is no total to tell. The writer retries it and logs an error if it has
  to drop it. The queued path raises nothing: the caller may be a zone process.
  """
  @spec add_currency_behind(integer(), atom(), pos_integer()) ::
          {:ok, non_neg_integer()} | {:queued, term()} | {:error, term()}
  def add_currency_behind(character_id, currency_type, amount)
      when is_atom(currency_type) and is_integer(amount) and amount > 0 do
    cond do
      currency_type not in CharacterCurrency.currency_fields() ->
        {:error, :invalid_currency}

      not WriteBehind.enabled?() or Repo.in_transaction?() ->
        with {:ok, currency} <- modify_currency(character_id, currency_type, amount),
             do: {:ok, Map.get(currency, currency_type, 0)}

      true ->
        case told_total(character_id, currency_type) do
          {:ok, base} ->
            key = {:currency, currency_type}
            max = CharacterCurrency.currency_info(currency_type)[:max]
            total = if max, do: min(base + amount, max), else: base + amount
            token = WriteBehind.put_overlay(character_id, key, total)

            queue_gain(character_id, currency_type, amount,
              after: fn _ -> WriteBehind.clear_overlay(character_id, key, token) end
            )

            {:ok, total}

          {:error, reason} ->
            queue_gain(character_id, currency_type, amount, [])
            {:queued, reason}
        end
    end
  end

  # The total a gain is added to: the one told last, or the stored one.
  defp told_total(character_id, currency_type) do
    case WriteBehind.overlay(character_id, {:currency, currency_type}) do
      {:ok, total} ->
        {:ok, total}

      :error ->
        with {:ok, currency} <- fetch_or_create_currency(character_id),
             do: {:ok, Map.get(currency, currency_type, 0)}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp queue_gain(character_id, currency_type, amount, opts) do
    WriteBehind.enqueue(
      character_id,
      :currency,
      fn ->
        if WriteBehind.writer?(),
          do: modify_wallet(character_id, currency_type, amount),
          else: modify_currency(character_id, currency_type, amount)
      end,
      [what: "#{currency_type} +#{amount}"] ++ opts
    )
  end

  @doc "Save how many of inventory item `item_id`'s imbuements are done."
  @spec set_imbuement_progress(integer(), non_neg_integer()) :: {:ok, map()} | {:error, term()}
  def set_imbuement_progress(item_id, progress) do
    case Repo.get(InventoryItem, item_id) do
      nil -> {:error, :not_found}
      item ->
        item
        |> Ecto.Changeset.change(imbuement_progress: progress)
        |> Repo.update()
        |> worn_changed(item.character_id, [item.container_type])
    end
  end
end
