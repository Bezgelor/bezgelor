defmodule BezgelorProtocol.Packets.World.ServerItemAdd do
  @moduledoc """
  ServerItemAdd (0x0111): an item was added to the inventory.

  NexusForever layout: `InventoryItem` (Item + 6-bit ItemUpdateReason), see
  `BezgelorProtocol.Packets.World.NetworkItem`. The guid must be the item's
  stable id (the database id for stored items): the client keys moves, splits
  and deletes on it.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.NetworkItem

  defstruct [
    :guid,
    :item_id,
    :location,
    :bag_index,
    :stack_count,
    :durability,
    charges: 0,
    maker_character_id: 0,
    random_circuit_data: 0,
    random_glyph_data: 0,
    threshold_data: 0,
    dye_data: 0,
    flags: 0,
    expiration_time_left: 0,
    effective_item_level: 0,
    core_item_id: 0,
    microchips: [],
    glyphs: [],
    reason: :no_reason
  ]

  @impl true
  def opcode, do: :server_item_add

  @impl true
  def write(%__MODULE__{} = packet, writer) do
    {:ok, NetworkItem.write_inventory_item(writer, Map.from_struct(packet), packet.reason)}
  end

  @doc "ServerItemAdd for a stored inventory item."
  @spec from_db(map(), atom() | non_neg_integer()) :: %__MODULE__{}
  def from_db(item, reason \\ :no_reason) do
    struct(__MODULE__, Map.put(NetworkItem.from_db(item), :reason, reason))
  end
end
