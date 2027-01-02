defmodule BezgelorProtocol.Packets.World.ClientConvertResource do
  @moduledoc """
  ClientConvertResource (0x00D7): Convert, in a creature's Resource Conversion window.

  Layout, from the client's own writer (WildStar64.exe `0x1400890c0`) and its two senders:

      conversion_id : 14 bits  ResourceConversion id
      amount        : u32      source units, not conversions: ResourceConversion.lua sends conversions x
                               nSourceCount. The client rounds down only for its own check of what the player has; it
                               sends the amount as given
      item_guid     : u64      0 from the window; the item used on the creature for a conversion that asks for
                               a prerequisite instead of an item (`0x1403c2630`, type 2)

  `0x1404ab040` sends it for the creature whose window is open, which the message does not name;
  `0x1404ab3b0` (the Primal Matrix) sends the conversions that need no creature (`flags` bit 0).
  """
  @behaviour BezgelorProtocol.Packet.Readable

  alias BezgelorProtocol.PacketReader

  defstruct conversion_id: 0, amount: 0, item_guid: 0

  @type t :: %__MODULE__{
          conversion_id: non_neg_integer(),
          amount: non_neg_integer(),
          item_guid: non_neg_integer()
        }

  @impl true
  def opcode, do: :client_convert_resource

  @impl true
  def read(reader) do
    with {:ok, conversion_id, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, amount, reader} <- PacketReader.read_uint32(reader),
         {:ok, item_guid, reader} <- PacketReader.read_uint64(reader) do
      {:ok, %__MODULE__{conversion_id: conversion_id, amount: amount, item_guid: item_guid},
       reader}
    end
  end
end
