defmodule BezgelorWorld.Handler.VendorPurchaseHandler do
  @moduledoc "ClientVendorPurchase (0x00BE), NexusForever `ClientVendorPurchaseHandler` (see `BezgelorWorld.Vendor.purchase/4`)."
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientVendorPurchase
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.{SupplySatchel, Vendor}

  require Logger

  @impl true
  def handle(payload, state) do
    case ClientVendorPurchase.read(PacketReader.new(payload)) do
      {:ok, p, _} ->
        if Vendor.repeated?(p.vendor_index) do
          Logger.debug("[Vendor] the client's repeat of the purchase at #{p.vendor_index}: not bought twice")
          {:ok, state}
        else
          result = buy(state, p)
          Vendor.bought(p.vendor_index)
          result
        end

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp buy(state, p) do
    InventoryHandler.run_vendor(
      state,
      "ClientVendorPurchase",
      fn model, money ->
        satchel = fn -> SupplySatchel.stored(model.character_id) end
        Vendor.purchase(model, money, p.vendor_index, p.vendor_item_qty, satchel)
      end,
      Vendor.expire_buyback(),
      purchase_notice(state.session_data, p.vendor_index)
    )
  end

  # What the zone is told once a purchase is saved: the open vendor's unit and the item, for the
  # VirtualCollect objectives that ask for a purchase (`BezgelorWorld.Quest.ObjectiveRules.purchase_matches?/3`).
  defp purchase_notice(session, vendor_index) do
    with unit when is_integer(unit) <- Vendor.selected_unit(),
         item_id when is_integer(item_id) <- Vendor.item_at(vendor_index),
         world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      zone_key = {world_id, session[:instance_id] || 1}
      fn -> BezgelorWorld.Zone.Instance.vendor_purchase(zone_key, guid, unit, item_id) end
    else
      _ -> nil
    end
  end
end

defmodule BezgelorWorld.Handler.VendorSellHandler do
  @moduledoc "ClientSellItemToVendor (0x0166), NexusForever `ClientVendorSellHandler` (see `BezgelorWorld.Vendor.sell/4`)."
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.{ClientVendorSell, ServerItemError}
  alias BezgelorWorld.Bank.Access
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Vendor

  @impl true
  def handle(payload, state) do
    case ClientVendorSell.read(PacketReader.new(payload)) do
      {:ok, p, _} ->
        gate = Access.check(state.session_data, [p.item_location])

        InventoryHandler.run_vendor(
          state,
          "ClientSellItemToVendor",
          &sell(&1, p, state.session_data[:account_id], gate),
          Vendor.expire_buyback()
        )

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp sell(model, p, account_id, :ok),
    do: Vendor.sell(model, p.item_location, p.quantity, account_id)

  defp sell(_model, _p, _account_id, {:error, reason}),
    do: {:error, %ServerItemError{item_guid: 0, error_code: reason}}
end

defmodule BezgelorWorld.Handler.VendorSellJunkHandler do
  @moduledoc "ClientSellJunkToVendor (0x0167), the Vendor window's Sell Junk button (see `BezgelorWorld.Vendor.sell_junk/2`); not in NexusForever."
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientSellJunkToVendor
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Vendor

  @impl true
  def handle(payload, state) do
    {:ok, _, _} = ClientSellJunkToVendor.read(PacketReader.new(payload))

    InventoryHandler.run_vendor(
      state,
      "ClientSellJunkToVendor",
      &Vendor.sell_junk(&1, state.session_data[:account_id]),
      Vendor.expire_buyback()
    )
  end
end

defmodule BezgelorWorld.Handler.VendorBuybackHandler do
  @moduledoc "ClientBuybackItemFromVendor (0x00BB), NexusForever `ClientBuybackItemFromVendorHandler` (see `BezgelorWorld.Vendor.buyback/3`)."
  @behaviour BezgelorProtocol.Handler

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.ClientBuybackItemFromVendor
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Vendor

  @impl true
  def handle(payload, state) do
    case ClientBuybackItemFromVendor.read(PacketReader.new(payload)) do
      {:ok, p, _} ->
        InventoryHandler.run_vendor(
          state,
          "ClientBuybackItemFromVendor",
          fn model, money -> Vendor.buyback(model, money, p.unique_id) end,
          Vendor.expire_buyback()
        )

      {:error, reason} ->
        {:error, reason}
    end
  end
end
