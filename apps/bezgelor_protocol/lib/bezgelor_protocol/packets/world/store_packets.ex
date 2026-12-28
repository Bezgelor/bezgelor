# The storefront's other packets (the catalog itself is ServerStoreCategories,
# ServerStoreOffers and ServerStoreFinalise). Layouts are the client's own, from
# its pack and unpack functions (docs/research/2026-10-12-storefront.md);
# bit-packed, no alignment.
#
# Which unnamed message is which is inferred from the shape of its unpack
# function and the events the client's Lua handles (StoreError,
# StorePurchaseOfferResult, StorePurchaseHistoryReady); the checklist in the
# research doc says what to look at in the client to confirm them.

defmodule BezgelorProtocol.Packets.World.ServerStoreError do
  @moduledoc """
  ServerStoreError (0x098A, unnamed in NexusForever): one 5-bit store error, the
  Lua event `StoreError(eError)` (`StorefrontLib.CodeEnumStoreError`:
  CatalogUnavailable, StoreDisabled, InvalidOffer, InvalidPrice, GenericFail,
  PurchasePending, ...).

  The error values are the enum's order in `LuaDocData`: 0 CatalogUnavailable,
  1 StoreDisabled, 2 InvalidOffer, 3 InvalidPrice, 4 GenericFail,
  5 PurchasePending (the payment-gateway ones follow, which we never send).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct error: 4

  @impl true
  def opcode, do: :server_store_error

  @impl true
  def write(%__MODULE__{error: error}, writer), do: {:ok, PacketWriter.write_bits(writer, error, 5)}
end

defmodule BezgelorProtocol.Packets.World.ServerStorePurchaseOfferResult do
  @moduledoc """
  ServerStorePurchaseOfferResult (0x098C): the answer to a purchase, the Lua event
  `StorePurchaseOfferResult(bSuccess, eReason)`: a success bit and a 5-bit store
  error (`ServerStoreError` values) that is read when the bit is clear. The
  store UI waits for this and for `AccountCurrencyChanged` before it shows the
  purchase as confirmed, so a successful purchase is followed by the
  `ServerAccountCurrencyGrant` of the currency it spent (in the same flush).

  Failure reasons the store UI maps to text (`Storefront.lua`): 6 to 16 are the
  payment-gateway ones; IneligibleGiftRecipient (18) is the one it singles out.
  The numbers are the client's own list (WildStar64.exe, file offset 0xc34ff0). We
  use 2 InvalidOffer, 3 InvalidPrice, 4 GenericFail, 18 for a gift that its
  recipient cannot get.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct success: true, reason: 0

  @impl true
  def opcode, do: :server_store_purchase_offer_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(if(p.success, do: 1, else: 0), 1)
     |> PacketWriter.write_bits(p.reason, 5)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerStorePurchaseHistory do
  @moduledoc """
  ServerStorePurchaseHistory (0x098E): the purchase history window's rows
  (`StorefrontLib.GetPurchaseHistory`, event `StorePurchaseHistoryReady`).

      count u32, then per purchase (decompiled 0x1400a14c0):
        purchase_id u64, offer_id u64, currency_id u5, real_currency u3,
        price f32, name wstring, refunded u1, timestamp u64, quantity u32

  The field names are inferred from the Lua `History` window (strPurchaseId, strName,
  nTimestamp, monPrice, eRealCurrency/nPrice, bRefunded); `offer_id` and
  `quantity` are the two columns the window doesn't use. `timestamp` is Unix
  seconds. `real_currency` is 0 for a purchase made with an account currency.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct purchases: []

  @impl true
  def opcode, do: :server_store_purchase_history

  @impl true
  def write(%__MODULE__{purchases: purchases}, writer) do
    writer = PacketWriter.write_uint32(writer, length(purchases))

    {:ok,
     Enum.reduce(purchases, writer, fn p, w ->
       w
       |> PacketWriter.write_bits(p.purchase_id, 64)
       |> PacketWriter.write_bits(Map.get(p, :offer_id, 0), 64)
       |> PacketWriter.write_bits(p.currency_id, 5)
       |> PacketWriter.write_bits(Map.get(p, :real_currency, 0), 3)
       |> PacketWriter.write_float32(p.price / 1)
       |> PacketWriter.write_wide_string(p.name)
       |> PacketWriter.write_bits(if(Map.get(p, :refunded, false), do: 1, else: 0), 1)
       |> PacketWriter.write_bits(p.timestamp, 64)
       |> PacketWriter.write_uint32(Map.get(p, :quantity, 1))
     end)}
  end
end

defmodule BezgelorProtocol.Packets.World.ClientStorefront do
  @moduledoc """
  Readers for the client's storefront messages (its pack functions;
  docs/community/protocol/families/storefront.md).

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x082D | ClientStorefrontRequestCatalog | u14 (unused by us) |
  | 0x0828 | ClientStorefrontPurchaseAccount | purchase body, u32, Identity, wstring |
  | 0x082A | ClientStorefrontPurchaseCharacter | purchase body |
  | 0x082E | ClientStorefrontRequestHistory | nothing (inferred) |

  The **purchase body** (decompiled `0x1400acf80`; `StorefrontLib.PurchaseOffer(
  offerId, monPrice, categoryId, quantity, friendId, giftCharacterName)`): offer
  id u32, currency id u5, price f32, category id u14, quantity u32, an Identity
  (u14 realm, u64 id: the target character), u32. `PurchaseAccount` appends a
  u32, an Identity (the gift's friend, by the Lua signature) and the gift
  recipient's character name. NexusForever reads the body with other widths
  (offer id 20 bits); the client's pack function writes the above.
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.AccountIdentity

  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(opcode, payload), do: do_read(opcode, PacketReader.new(payload))

  defp do_read(:client_storefront_request_catalog, r) do
    with {:ok, v, _r} <- PacketReader.read_bits(r, 14), do: {:ok, %{unknown: v}}
  end

  defp do_read(:client_storefront_request_history, _r), do: {:ok, %{}}

  defp do_read(:client_storefront_purchase_character, r) do
    with {:ok, body, _r} <- body(r), do: {:ok, Map.put(body, :gift_name, "")}
  end

  defp do_read(:client_storefront_purchase_account, r) do
    with {:ok, body, r} <- body(r),
         {:ok, _unknown, r} <- PacketReader.read_bits(r, 32),
         {:ok, {_realm, friend_id}, r} <- AccountIdentity.read(r),
         {:ok, name, _r} <- PacketReader.read_wide_string(r) do
      {:ok, body |> Map.put(:friend_id, friend_id) |> Map.put(:gift_name, name)}
    end
  end

  defp do_read(opcode, _r), do: {:error, {:unknown_storefront_message, opcode}}

  defp body(r) do
    with {:ok, offer_id, r} <- PacketReader.read_bits(r, 32),
         {:ok, currency_id, r} <- PacketReader.read_bits(r, 5),
         {:ok, price, r} <- PacketReader.read_bits(r, 32),
         {:ok, category_id, r} <- PacketReader.read_bits(r, 14),
         {:ok, quantity, r} <- PacketReader.read_bits(r, 32),
         {:ok, {_realm, character_id}, r} <- AccountIdentity.read(r),
         {:ok, _unknown, r} <- PacketReader.read_bits(r, 32) do
      <<price::float-little-32>> = <<price::little-32>>

      {:ok,
       %{
         offer_id: offer_id,
         currency_id: currency_id,
         price: price,
         category_id: category_id,
         quantity: quantity,
         character_id: character_id,
         friend_id: 0
       }, r}
    end
  end
end
