defmodule BezgelorProtocol.Packets.World.ServerGenericError do
  @moduledoc """
  ServerGenericError (0x0106): a GenericError code the client shows as an
  error message (NexusForever `Player.SendGenericError`). `error` 8 bits.

  Codes (NexusForever `GenericError`) used so far (the client has words for them in `FUN_1403cc530`):
  `params/0` (0x01), `vendor_not_enough_to_fill_quantity/0` (0x13), `faction_at_max/0` (0x79) for a conversion,
  `instance_transfer_pending/0` (0x7F), `instance_invalid_destination/0` (0x80),
  for purchases `vendor_failed_pre_req/0` (0x0F), for sales `vendor_i_wont_buy_that/0` (0x17),
  for taxis `vendor_too_far/0` (0x11), `vendor_not_enough_cash/0` (0x14),
  `embark_no_spline_for_taxi/0` (0x2E), `embark_cannot_do_while_on_taxi/0` (0x34), and for a quest
  turn-in the bags cannot hold, `item_inventory_full/0` (0x1B).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct error: 0

  @impl true
  def opcode, do: :server_generic_error

  @impl true
  def write(%__MODULE__{error: error}, writer),
    do: {:ok, PacketWriter.write_bits(writer, error, 8)}

  @doc "GenericError.InstanceTransferPending: a teleport is already under way."
  def instance_transfer_pending, do: 0x7F

  @doc "GenericError.InstanceInvalidDestination: the destination is off the map grid."
  def instance_invalid_destination, do: 0x80

  @doc "GenericError.VendorFailedPreReq: a purchase requirement is unmet."
  def vendor_failed_pre_req, do: 0x0F

  @doc "GenericError.Params: \"Invalid Parameters\"."
  def params, do: 0x01

  @doc "GenericError.VendorNotEnoughToFillQuantity: \"Not enough to fill quantity\"."
  def vendor_not_enough_to_fill_quantity, do: 0x13

  @doc "GenericError.FactionAtMax: \"You have already maxed out this reputation\"."
  def faction_at_max, do: 0x79

  @doc "GenericError.VendorTooFar."
  def vendor_too_far, do: 0x11

  @doc "GenericError.VendorNotEnoughCash."
  def vendor_not_enough_cash, do: 0x14

  @doc """
  GenericError.VendorIWontBuyThat: text 73755, "Item cannot be sold". The codes and their texts run in
  the same order (0x14 "Not enough cash" 73752, 0x16 "Item is locked" 73754, 0x18 "No Quantity" 73756).
  """
  def vendor_i_wont_buy_that, do: 0x17

  @doc "GenericError.EmbarkNoSplineForTaxi: a taxi route without a flight spline."
  def embark_no_spline_for_taxi, do: 0x2E

  @doc "GenericError.EmbarkCannotDoWhileOnTaxi."
  def embark_cannot_do_while_on_taxi, do: 0x34

  @doc """
  GenericError.ItemInventoryFull: the client fires its `GenericError` event with "Your inventory is
  full" (handler FUN_1403cc530, case 0x1B, string 0x12020), which the FloatText addon shows over the
  player. Sent when a quest turn-in is refused for lack of bag space.
  """
  def item_inventory_full, do: 0x1B
end
