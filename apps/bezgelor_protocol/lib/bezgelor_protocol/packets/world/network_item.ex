defmodule BezgelorProtocol.Packets.World.NetworkItem do
  @moduledoc """
  Shared item wire structures (NexusForever `Network.World.Message.Model.Shared`).

  ```
  Item:          Guid u64, Unknown0 u64, ItemId 18, ItemLocation, StackCount u32,
                 Charges u32, RandomCircuitData u64, RandomGlyphData u32,
                 ThresholdData u64, Durability f32, DyeData u32, Flags 8,
                 Unknown4C u32, ExpirationTimeLeft u32, Unknown54 u32,
                 Unknown58[2] {3, u32, u32}, Unknown70 18, Microchips 3+u32[],
                 Glyphs 4+u32[], Unknown88 6+{14, u64}[], EffectiveItemLevel u32
  InventoryItem: Item, Reason 6 (ItemUpdateReason)
  ItemLocation:  Location 9 (InventoryLocation), BagIndex u32
  ItemDragDrop:  Guid u64, DragDrop u64 (location << 8 | bag index)
  ```

  The five fields after Durability follow the client, not NexusForever, whose names
  (Unknown44, Unknown48, DyeData, DynamicFlags, ExpirationTimeLeft) are out of place from the
  third on; the widths are the same, so the client accepted either order. The client's unpack of
  0x0111 stores them at struct offsets 0x44, 0x48, 0x4c, 0x50 and 0x54 (client oracle, a marker
  value per field). Its item construction (WildStar64.exe 0x140569d30) then copies 0x44 to item
  +0x88 and the byte at 0x48 to item +0x80; when 0x50 is not 0 it sets item +0x120 to the
  client's clock plus that many ms, the item's remaining time (`GetDurationRemaining`,
  0x14041ceb0, reads it against the same clock); when 0x4c is not 0 it starts a
  second timer (item +0xec) and reads the two Unknown58 entries; 0x54 is not read there. Item
  +0x80 holds the ItemFlags: ServerItemFlags (0x0567) writes that byte, and the client's
  `IsSoulbound` (0x140418cb0) returns its bit 0x01 for an item that can bind. That 0x44 holds
  the dye is NexusForever's name moved to the first field, not checked in the client; nothing
  sends an item dye in this record (costume dyes have their own messages).

  Locations (InventoryLocation): Equipped 0 (bag index = EquippedItem),
  Inventory 1 (one flat bag), PlayerBank 2, Ability 4.
  """

  import Bitwise

  alias BezgelorData.RandomStats
  alias BezgelorDb.ItemNumber
  alias BezgelorProtocol.PacketWriter

  require Logger

  @locations %{equipped: 0, inventory: 1, bag: 1, bank: 2, player_bank: 2, ability: 4}

  # NexusForever ItemUpdateReason
  @reasons %{
    stack_split: 0x00,
    consume_charge: 0x01,
    # Salvage: the item broken down and the materials it gave
    salvage: 0x05,
    vendor: 0x07,
    quest: 0x08,
    # SpellEffect: an item a spell gives (Spell4Effects GiveItemToPlayer)
    spell: 0x09,
    path_reward: 0x0B,
    # ResourceConversion: out of the supply satchel; MaterialBagConversion: into it
    satchel: 0x0E,
    satchel_out: 0x0C,
    # ... and what a creature's Convert window takes and gives
    conversion: 0x0C,
    # Auction: items listed on the auction house or sold to the commodity exchange
    auction: 0x0D,
    loot: 0x0F,
    # Crafting: a craft's materials taken and its output made
    craft: 0x11,
    buyback: 0x10,
    mail: 0x14,
    trade: 0x17,
    # HousingCrate: decor from the bags put in the residence's crate (`Housing.add_item_to_crate/2`)
    housing: 0x18,
    # HousingContribution and HousingUpkeep: items a plug's price (its placement) or its
    # repair takes from the bags, such as a FABkit (`Housing.PlugPayment`)
    housing_contribution: 0x1F,
    housing_upkeep: 0x20,
    player_requested: 0x15,
    # An account inventory item taken into the bags (the player asked for it); a reward
    # track claim (RewardTrack) and a reward rotation payout.
    account_item: 0x15,
    reward: 0x27,
    # GenericUnlock: a dye item used up for the dye it unlocks (ClientItemGenericUnlock)
    generic_unlock: 0x2F,
    reward_rotation: 0x30,
    no_reason: 0x31
  }

  @no_reason 0x31

  @doc "InventoryLocation value for a location atom (or integer)."
  @spec location(atom() | non_neg_integer()) :: non_neg_integer()
  def location(loc) when is_integer(loc), do: loc
  def location(loc) when is_map_key(@locations, loc), do: Map.fetch!(@locations, loc)

  @doc "Our container type for an InventoryLocation value (nil when not stored)."
  @spec container_type(non_neg_integer()) :: :equipped | :bag | :bank | nil
  def container_type(0), do: :equipped
  def container_type(1), do: :bag
  def container_type(2), do: :bank
  def container_type(_), do: nil

  @doc """
  ItemUpdateReason value for a reason atom (or integer). A reason the table does
  not have is logged and sent as NoReason: the reason only labels the change for
  the client, and raising here, while a reply is written in the connection
  process, closed the player's connection (`:consumed` and `:housing` did).
  """
  @spec reason(atom() | non_neg_integer()) :: non_neg_integer()
  def reason(r) when is_integer(r), do: r
  def reason(r) when is_map_key(@reasons, r), do: Map.fetch!(@reasons, r)

  def reason(r) do
    Logger.warning("[NetworkItem] no ItemUpdateReason for #{inspect(r)}; sent as NoReason")
    @no_reason
  end

  @doc "NexusForever `ItemLocationToDragDropData`: location << 8 | bag index."
  @spec drag_drop(atom() | non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def drag_drop(loc, bag_index), do: location(loc) <<< 8 ||| (bag_index &&& 0xFFFF)

  @doc """
  Write an `Item`. Keys: `:guid`, `:item_id`, `:location`, `:bag_index`,
  `:stack_count`, `:charges`, `:durability` (0.0-1.0, or 0-100), and optional
  `:random_circuit_data`, `:random_glyph_data`, `:threshold_data`, `:dye_data`,
  `:flags` (ItemFlags, as in ServerItemFlags), `:expiration_time_left` (ms),
  `:core_item_id`, `:microchips`, `:glyphs`, `:effective_item_level`.
  """
  @spec write_item(PacketWriter.t(), map()) :: PacketWriter.t()
  def write_item(writer, item) do
    microchips = item[:microchips] || []
    glyphs = item[:glyphs] || []

    writer
    |> PacketWriter.write_uint64(item[:guid] || 0)
    |> PacketWriter.write_uint64(0)
    |> PacketWriter.write_bits(item[:item_id] || 0, 18)
    |> write_location(item[:location] || :inventory, item[:bag_index] || 0)
    |> PacketWriter.write_uint32(item[:stack_count] || 1)
    |> PacketWriter.write_uint32(item[:charges] || 0)
    |> PacketWriter.write_uint64(item[:random_circuit_data] || 0)
    |> PacketWriter.write_uint32(item[:random_glyph_data] || 0)
    |> PacketWriter.write_uint64(item[:threshold_data] || 0)
    |> PacketWriter.write_float32(durability(item[:durability]))
    # The client's places for these five are in the moduledoc.
    |> PacketWriter.write_uint32(item[:dye_data] || 0)
    |> PacketWriter.write_bits(item[:flags] || 0, 8)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(item[:expiration_time_left] || 0)
    |> PacketWriter.write_uint32(0)
    |> write_unknown58()
    |> write_unknown58()
    |> PacketWriter.write_bits(item[:core_item_id] || 0, 18)
    |> PacketWriter.write_bits(length(microchips), 3)
    |> then(fn w -> Enum.reduce(microchips, w, &PacketWriter.write_uint32(&2, &1)) end)
    |> PacketWriter.write_bits(length(glyphs), 4)
    |> then(fn w -> Enum.reduce(glyphs, w, &PacketWriter.write_uint32(&2, &1)) end)
    |> PacketWriter.write_bits(0, 6)
    |> PacketWriter.write_uint32(item[:effective_item_level] || 0)
  end

  @doc "Write an `InventoryItem` (Item + 6-bit ItemUpdateReason)."
  @spec write_inventory_item(PacketWriter.t(), map(), atom() | non_neg_integer()) ::
          PacketWriter.t()
  def write_inventory_item(writer, item, reason \\ :no_reason) do
    writer
    |> write_item(item)
    |> PacketWriter.write_bits(reason(reason), 6)
  end

  @doc "Write an `ItemLocation`."
  @spec write_location(PacketWriter.t(), atom() | non_neg_integer(), non_neg_integer()) ::
          PacketWriter.t()
  def write_location(writer, loc, bag_index) do
    writer
    |> PacketWriter.write_bits(location(loc), 9)
    |> PacketWriter.write_uint32(bag_index)
  end

  @doc "Write an `ItemDragDrop` for an item now at `location`/`bag_index`."
  @spec write_drag_drop(
          PacketWriter.t(),
          non_neg_integer(),
          atom() | non_neg_integer(),
          non_neg_integer()
        ) ::
          PacketWriter.t()
  def write_drag_drop(writer, guid, loc, bag_index) do
    writer
    |> PacketWriter.write_uint64(guid)
    |> PacketWriter.write_uint64(drag_drop(loc, bag_index))
  end

  @doc """
  The charges of an item that has no stored count: all its Item2 `maxCharges` (items are
  created without one; the server counts them down from there). 0xFFFFFFFF (a uint32 -1,
  e.g. gear) means no charges.
  """
  @spec default_charges(term()) :: non_neg_integer()
  def default_charges(item_id) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, %{max_charges: n}} when is_integer(n) and n != 0xFFFFFFFF -> n
      _ -> 0
    end
  end

  @doc """
  A stored item's EffectiveItemLevel: its own saved level, quality and tier packed for the client
  (`BezgelorData.ScaledItems.pack/1`), else the level of its Item2 row (`item_level/1`).

  An item crafted with a power core has the core's level, not its row's: the client shows that level itself
  (WildStar64 `0x14040d5d0`, from the core sent as `core_item_id`), but works out the ratings and stats with
  the level sent here whenever it is not 0 (`0x14040f8f5`). With the row's level a weapon of a level 8 core
  read "Item Level 8" beside the ratings of level 42.
  """
  @spec effective_item_level(map()) :: non_neg_integer()
  def effective_item_level(%{circuit: %{"core" => core} = circuit})
      when is_integer(core) and core > 0,
      do: core_level(circuit)

  def effective_item_level(%{item_id: item_id} = item) do
    case BezgelorData.ScaledItems.saved(item) do
      nil -> item_level(item_id)
      saved -> BezgelorData.ScaledItems.pack(saved)
    end
  end

  defp core_level(%{"level" => level}) when is_integer(level) and level > 0, do: level
  defp core_level(%{"core" => core}), do: item_level(core)

  @doc """
  The item's level (Item2 PowerLevel), sent as EffectiveItemLevel. The client averages it over an inspected
  player's equipped items for `Unit:GetEffectiveItemLevel` (its ServerInspectPlayerResponse handler,
  WildStar64 `0x1403deff0`); with 0 every inspected player reads 0.
  """
  @spec item_level(term()) :: non_neg_integer()
  def item_level(item_id) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, %{power_level: n}} when is_integer(n) and n > 0 -> n
      _ -> 0
    end
  end

  @doc """
  Item map for `write_item/2` from a stored inventory item (`BezgelorDb.Schema.InventoryItem`):
  the guid is its database id, the bag index its slot (EquippedItem index for
  equipped items, flat index otherwise).
  """
  @spec from_db(map()) :: map()
  def from_db(item) do
    %{
      guid: item.id,
      item_id: item.item_id,
      location: item.container_type,
      bag_index: item.slot,
      stack_count: item.quantity,
      charges: item.charges || default_charges(item.item_id),
      effective_item_level: effective_item_level(item),
      durability: item.durability,
      # ItemFlags: Soulbound for a bound item, so the client doesn't ask again to bind an
      # item it already bound (bind on equip, BezgelorWorld.Inventory).
      flags: if(Map.get(item, :bound) == true, do: 0x01, else: 0)
    }
    |> Map.merge(stat_fields(item))
    |> Map.merge(rune_fields(item))
    |> mark_circuit_present()
  end

  @doc """
  The circuit and rune fields of an item stored outside an inventory (a mail attachment, a guild bank item, an auction),
  as `from_db/1` gives them for one in the bags. None for an item without a circuit whose rune slots are not stored:
  what they would be depends on the row it gets once it is taken. Its random stats follow from its number
  (`BezgelorDb.ItemNumber`), as they do in the bags.
  """
  @spec state_fields(map()) :: map()
  def state_fields(%{item_id: item_id, circuit: circuit, runes: runes} = item) do
    %{item_id: item_id}
    |> Map.merge(stat_fields(item))
    |> Map.merge(crafted_level(circuit))
    |> Map.merge(if(runes, do: rune_fields(item), else: %{}))
    |> mark_circuit_present()
  end

  # (The records of a mail, an auction and a trade have no place for it: there the client goes by the core.)
  defp crafted_level(%{"core" => core} = circuit) when is_integer(core) and core > 0,
    do: %{effective_item_level: core_level(circuit)}

  defp crafted_level(_), do: %{}

  # The stats the item has beside the ones its Item2 row fixes: those its maker chose, else its random ones
  # (`BezgelorData.RandomStats`), which the client reads from the same bytes.
  defp stat_fields(%{item_id: item_id} = item) do
    with nil <- Map.get(item, :circuit),
         data when data != 0 <- RandomStats.circuit_data(item_id, ItemNumber.of(item)) do
      %{random_circuit_data: data}
    else
      0 -> %{}
      circuit -> circuit_fields(circuit)
    end
  end

  # The client keeps an item's rune slots only if the item's circuit data counts as present: the top
  # byte (bits 56-63) of RandomCircuitData is at least 1. It starts at 0 for armour and weapons
  # (Item2 family 1 and 2) that carry no circuit, and then the client clears the item's slot types
  # when it merges the item, so the rune window lists no runes and "add slot" reads a null pointer
  # and crashes (bez-x8q7, bez-78a2; docs/research/2026-11-30-rune-crash-circuit-count.md). Any other
  # family counts as present from the start. The other seven bytes (the circuit's properties) are
  # left as they are, so a plain item still has none.
  #
  # A circuit that is not all zero needs the byte whatever the family: the client's stat builder
  # (0x40c660) passes a circuit with a count below 1 to 0x40bdf0, which clears every byte of it
  # (0x40be66), so crafted modules, which have no rune slots, lost their chosen
  # stats (#2158).
  @circuit_present Bitwise.bsl(1, 56)

  @doc false
  @spec mark_circuit_present(map()) :: map()
  def mark_circuit_present(%{random_circuit_data: data} = item)
      when is_integer(data) and data != 0,
      do: %{item | random_circuit_data: Bitwise.bor(data, @circuit_present)}

  def mark_circuit_present(%{random_glyph_data: glyphs, item_id: item_id} = item)
      when is_integer(glyphs) and glyphs != 0 do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, %{family_id: family}} when family in [1, 2] ->
        data = Map.get(item, :random_circuit_data, 0)
        Map.put(item, :random_circuit_data, Bitwise.bor(data, @circuit_present))

      _ ->
        item
    end
  end

  def mark_circuit_present(item), do: item

  @doc """
  The item message fields of an item's rune slots (`BezgelorData.Runes`):

    * `RandomGlyphData`: the slot types, three bits each from bit 7 (the
      client reads eight, `FUN_14056a430`), for every item, fixed sockets
      (ItemRuneInstance) included: the client decodes them from here whatever
      the item (a fixed-socket item sent 0 read as eight empty types). Bits
      3-5 count the slots bought beyond the item's base count
      (`BezgelorData.Runes.base_slots/1`): the client's slot count is the base
      plus these, so without them a bought slot is drawn as still to buy.
      Bits 0-2 (slots that do not count toward the limit) and 6 are sent as 0;
    * `Glyphs`: the rune item in each slot (0 for empty), one entry per slot.

  The slots are the stored ones (`item.runes`, once the item was engraved) or
  the item's default ones, drawn from its database id. How many goes by the copy's
  own quality when it has one (`BezgelorData.ScaledItems`). Items that cannot carry
  runes send nothing.
  """
  @spec rune_fields(map()) :: map()
  def rune_fields(%{item_id: item_id} = item) do
    with {:ok, row} <- BezgelorData.Store.get(:items, item_id),
         row =
           row
           |> BezgelorData.ScaledItems.row(BezgelorData.ScaledItems.saved(item))
           |> Map.put(:id, item_id),
         true <- BezgelorData.Runes.max_for(row) > 0 do
      {slots, installed} =
        case Map.get(item, :runes) do
          %{"slots" => slots, "installed" => installed} -> {slots, installed}
          _ -> slots = BezgelorData.Runes.default_slots(row, Map.get(item, :id, 0)); {slots, List.duplicate(0, length(slots))}
        end

      types =
        slots |> Enum.take(8) |> Enum.with_index() |> Enum.reduce(0, fn {t, i}, acc -> Bitwise.bor(acc, Bitwise.bsl(Bitwise.band(t, 7), 7 + 3 * i)) end)

      # The client works out an item's slot count itself (its base count plus bits 3-5 of this
      # field, `Runes.base_slots/1`), so the slots the player bought go in bits 3-5.
      added = slots |> length() |> Kernel.-(BezgelorData.Runes.base_slots(row)) |> max(0) |> min(7)
      glyph_data = Bitwise.bor(types, Bitwise.bsl(added, 3))

      %{random_glyph_data: glyph_data, glyphs: Enum.take(installed, 8)}
    else
      _ -> %{}
    end
  end

  def rune_fields(_), do: %{}

  @doc """
  The item message fields of a crafted item's circuit data
  (`inventory_items.circuit`, built by `BezgelorWorld.Crafting.Circuit`):

    * `RandomCircuitData`: the property chosen for each socket in bytes 0-4,
      each the UnitProperty2 id **plus one** (0 = none), and the
      Assault/Support position (0-255) in byte 6. It is the encoding of the
      craft's stats (`BezgelorWorld.Crafting.props_from_stats/1`): the client's
      `FUN_1405924b0` copies those bytes into an item unchanged, and its item
      stat calculation takes one off again (WildStar64 `0x14040e7a8`-`0x14040e7b6`:
      0 is property 197, none; any other byte is reduced by one). The stored
      `props` are the plain ids (#2158);
    * `Microchips`: five float32 multipliers, one per stat slot (1.0 for a slot
      that is not a socket): the client hands this array, as is, to the same
      stat calculation its circuit window uses (decompiled `FUN_14056aa20`,
      `FUN_14056a430`, `FUN_1405918a0`; missing entries default to 1.0);
    * the 18-bit field after the expiry data (`core_item_id`): the power core
      the item was made with, which sets its power.

  Basis: reference (decompiled item construction); the exact on-screen result
  is a client check.
  """
  @spec circuit_fields(map() | nil) :: map()
  def circuit_fields(nil), do: %{}

  def circuit_fields(%{"props" => props} = data) do
    props_bits =
      props
      |> Enum.with_index()
      |> Enum.reduce(0, fn {p, i}, acc ->
        Bitwise.bor(acc, Bitwise.bsl(property_byte(p), 8 * i))
      end)

    max = max(Map.get(data, "apsp_max", 1), 1)
    apsp_byte = round(Map.get(data, "apsp", 0) / max * 255)

    mults =
      (Map.get(data, "mults") || [])
      |> Enum.take(5)
      |> then(&(&1 ++ List.duplicate(1.0, 5 - length(&1))))
      |> Enum.map(fn m ->
        <<bits::unsigned-little-32>> = <<m * 1.0::float-little-32>>
        bits
      end)

    %{
      random_circuit_data: Bitwise.bor(props_bits, Bitwise.bsl(Bitwise.band(apsp_byte, 0xFF), 48)),
      microchips: mults,
      core_item_id: Map.get(data, "core", 0)
    }
  end

  def circuit_fields(_), do: %{}

  defp property_byte(property_id) when property_id in 1..254, do: property_id + 1
  defp property_byte(_none), do: 0

  defp write_unknown58(writer) do
    writer
    |> PacketWriter.write_bits(0, 3)
    |> PacketWriter.write_uint32(0)
    |> PacketWriter.write_uint32(0)
  end

  defp durability(nil), do: 1.0
  defp durability(d) when is_float(d) and d <= 1.0, do: d
  defp durability(d) when is_integer(d), do: d / 100.0
  defp durability(d) when is_float(d), do: d / 100.0
end
