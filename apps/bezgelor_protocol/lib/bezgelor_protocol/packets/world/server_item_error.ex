defmodule BezgelorProtocol.Packets.World.ServerItemError do
  @moduledoc """
  ServerItemError (0x056A): an item operation failed.

  Layout: `ItemGuid u64, ErrorCode u32` (GenericError). NexusForever writes
  ErrorCode with the enum default of 64 bits; the client reads 32 (checked
  with the client oracle), the extra bytes are ignored. The client only has messages for GenericError
  27, 30, 31, 35, 39, 40, 42, 63, 72, 132 and 156; anything else shows
  "You can't use that".
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  # NexusForever GenericError (the codes inventory and vendors use). 0x02 is what the client's own
  # check of an item move ends in (0x3ad100) when the window the item belongs to is not open.
  @errors %{
    player_busy: 0x02,
    vendor_not_enough_cash: 0x14,
    item_inventory_full: 0x1B,
    item_unknown_item: 0x1C,
    item_unique: 0x1E,
    item_not_valid_for_slot: 0x1F,
    item_bag_must_be_empty: 0x23,
    item_wrong_race: 0x27,
    item_wrong_class: 0x28,
    item_level_to_low: 0x2A,
    item_cannot_be_deleted: 0x9C
  }

  defstruct item_guid: 0, error_code: :item_not_valid_for_slot

  @impl true
  def opcode, do: :server_item_error

  @doc "GenericError value for an error atom (or integer)."
  def error_code(code) when is_integer(code), do: code
  def error_code(code), do: Map.fetch!(@errors, code)

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint64(p.item_guid)
      |> PacketWriter.write_uint32(error_code(p.error_code))

    {:ok, writer}
  end
end
