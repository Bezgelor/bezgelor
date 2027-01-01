# The account layer's server packets: currencies, entitlements, generic unlocks
# (dyes), the account inventory and its pending items (NexusForever layouts,
# bit-packed with no alignment; the widths are the client's own, see
# docs/community/protocol/families/account.md and
# test/client_oracle/account_packets_test.exs). Where NexusForever's model
# differs from the client (ServerAccountCurrencyGrant) the client wins.
#
# The client handles these in a separate message switch from the world one; its
# handlers are traced in docs/research/2026-10-11-appearance.md.

defmodule BezgelorProtocol.Packets.World.AccountIdentity do
  @moduledoc false
  # The client's Identity: realm id 14 bits, character id 64 bits.
  alias BezgelorProtocol.{PacketReader, PacketWriter}

  def write(writer, realm_id \\ 0, character_id \\ 0) do
    writer
    |> PacketWriter.write_bits(realm_id, 14)
    |> PacketWriter.write_bits(character_id, 64)
  end

  def read(reader) do
    with {:ok, realm_id, reader} <- PacketReader.read_bits(reader, 14),
         {:ok, character_id, reader} <- PacketReader.read_bits(reader, 64) do
      {:ok, {realm_id, character_id}, reader}
    end
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAccountCurrencyGrant do
  @moduledoc """
  ServerAccountCurrencyGrant (0x0967): an account currency changed. The
  client's layout is `type` 5 bits, then three u64: `new_amount` (the **new
  balance**, which the client stores; it shows the difference to its old
  balance in the "currency gained" notice), `signature_bonus` and
  `essence_bonus` (amounts added by Signature and Essence bonuses, shown on the
  notice). Decompiled handler 0x140005730.

  NexusForever writes an extra u64 (its model is the currency's type and balance
  followed by `NewAmount`, which it fills with the grant reason, and the two
  bonuses): see docs/community/protocol/discrepancies.md.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct type: 0, new_amount: 0, signature_bonus: 0, essence_bonus: 0

  @impl true
  def opcode, do: :server_account_currency_grant

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.type, 5)
     |> PacketWriter.write_bits(p.new_amount, 64)
     |> PacketWriter.write_bits(p.signature_bonus, 64)
     |> PacketWriter.write_bits(p.essence_bonus, 64)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAccountEntitlement do
  @moduledoc """
  ServerAccountEntitlement (0x0973): an account entitlement's new count
  (fires AccountEntitlementUpdate). Entitlement id and count are 32 bits each.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct entitlement_id: 0, count: 0

  @impl true
  def opcode, do: :server_account_entitlement

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.entitlement_id, 32)
     |> PacketWriter.write_bits(p.count, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAccountOperationResult do
  @moduledoc """
  ServerAccountOperationResult (0x0970): the answer to an account operation
  (`AccountOperationResults(operation, result)`). Both are 32 bits (NexusForever
  writes 64: the client wins). Operations: 3 TakeItem, 4 GiftItem, 16
  RequestDailyLoginRewards ...; results: 0 Ok, 1 GenericFail, 6 NotEnoughCurrency,
  8 InvalidAccountItem, 13 AlreadyClaimed, 14 MaxEntitlementCount, 20 Prereq ...
  (see `BezgelorWorld.Account.Items`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct operation: 0, result: 0

  @impl true
  def opcode, do: :server_account_operation_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.operation, 32)
     |> PacketWriter.write_bits(p.result, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerGenericUnlockAccount do
  @moduledoc """
  ServerGenericUnlockAccount (0x0982): the account unlocked one generic unlock
  (a dye); the entry id is 14 bits. The client adds it to what
  ServerGenericUnlockAccountList gave it (`GameLib.GetKnownDyes`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct entry_id: 0

  @impl true
  def opcode, do: :server_generic_unlock_account

  @impl true
  def write(%__MODULE__{} = p, writer),
    do: {:ok, PacketWriter.write_bits(writer, p.entry_id, 14)}
end

defmodule BezgelorProtocol.Packets.World.ServerGenericUnlockResult do
  @moduledoc """
  ServerGenericUnlockResult (0x0985), 3 bits: 0 AlreadyUnlocked, 1 Granted,
  2 Invalid, 3 PartialUnlock (NexusForever `GenericUnlockResult`).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  @results %{already_unlocked: 0, granted: 1, invalid: 2, partial_unlock: 3}

  defstruct result: :granted

  @impl true
  def opcode, do: :server_generic_unlock_result

  @impl true
  def write(%__MODULE__{result: result}, writer) do
    value = if is_atom(result), do: Map.fetch!(@results, result), else: result
    {:ok, PacketWriter.write_bits(writer, value, 3)}
  end

  @doc "The wire value of a result."
  def value(result), do: Map.fetch!(@results, result)
end

defmodule BezgelorProtocol.Packets.World.ServerAccountItems do
  @moduledoc """
  ServerAccountItems (0x096D): the account inventory (`AccountItemLib.GetAccountItems`).
  Each item is `%{id, account_item_id, character_id}`: the row id is the
  UserInventoryId the client takes it by (`ClientAccountItemTake`), the character
  the item is bound to (0 for any; the client doesn't use it). Item layout (180
  bits): UserInventoryId u64, AccountItemId u32, 5 + 1 unused bits, Identity
  (realm 14 bits, character u64).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.AccountIdentity

  defstruct items: []

  @impl true
  def opcode, do: :server_account_items

  @impl true
  def write(%__MODULE__{items: items}, writer) do
    writer = PacketWriter.write_bits(writer, length(items), 32)
    {:ok, Enum.reduce(items, writer, &write_item/2)}
  end

  @doc false
  def write_item(item, writer) do
    writer
    |> PacketWriter.write_bits(item.id, 64)
    |> PacketWriter.write_bits(item.account_item_id, 32)
    |> PacketWriter.write_bits(0, 5)
    |> PacketWriter.write_bits(0, 1)
    |> AccountIdentity.write(Map.get(item, :realm_id, 0), Map.get(item, :character_id) || 0)
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAccountItemAdd do
  @moduledoc "ServerAccountItemAdd (0x0975): one item joined the account inventory (same item layout as ServerAccountItems)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.ServerAccountItems

  defstruct item: nil

  @impl true
  def opcode, do: :server_account_item_add

  @impl true
  def write(%__MODULE__{item: item}, writer), do: {:ok, ServerAccountItems.write_item(item, writer)}
end

defmodule BezgelorProtocol.Packets.World.ServerAccountItemRemove do
  @moduledoc "ServerAccountItemRemove (0x097C): an item left the account inventory (UserInventoryId u64)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct id: 0

  @impl true
  def opcode, do: :server_account_item_remove

  @impl true
  def write(%__MODULE__{id: id}, writer), do: {:ok, PacketWriter.write_bits(writer, id, 64)}
end

defmodule BezgelorProtocol.Packets.World.PendingAccountItem do
  @moduledoc false
  # The client's PendingAccountItem: PendingItemGroupId u64, AccountItemId u32,
  # u64 unused, TransactionId (wide string), u32 unused, Identity, u64 unused,
  # 5 bits (6: not giftable, 7: giftable), u64 unused, Identity.
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.AccountIdentity

  @doc """
  One pending row as the client's PendingAccountItem: a stored `account_pending_items` row, or
  anything with the same fields. The one place a pending row becomes the wire map, shared by
  every packet that carries one.
  """
  @spec from_row(map()) :: map()
  def from_row(row) do
    %{
      transaction_id: row.transaction_id,
      account_item_id: row.account_item_id,
      group_id: row.group_id,
      giftable: row.giftable
    }
  end

  def write(item, writer) do
    writer
    |> PacketWriter.write_bits(item.group_id, 64)
    |> PacketWriter.write_bits(item.account_item_id, 32)
    |> PacketWriter.write_bits(0, 64)
    |> PacketWriter.write_wide_string(item.transaction_id)
    |> PacketWriter.write_bits(0, 32)
    |> AccountIdentity.write()
    |> PacketWriter.write_bits(0, 64)
    |> PacketWriter.write_bits(if(Map.get(item, :giftable, false), do: 7, else: 6), 5)
    |> PacketWriter.write_bits(0, 64)
    |> AccountIdentity.write()
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPendingAccountItemsAdd do
  @moduledoc """
  ServerPendingAccountItemsAdd (0x0979): pending items (gifts, purchases) the
  account can claim, as `%{transaction_id, account_item_id, group_id, giftable}`.
  The client claims one by its `transaction_id`.
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.PendingAccountItem

  defstruct items: []

  @impl true
  def opcode, do: :server_pending_account_items_add

  @impl true
  def write(%__MODULE__{items: items}, writer) do
    writer = PacketWriter.write_bits(writer, length(items), 32)
    {:ok, Enum.reduce(items, writer, &PendingAccountItem.write/2)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPendingAccountItemAdd do
  @moduledoc "ServerPendingAccountItemAdd (0x0976): one pending item."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.Packets.World.PendingAccountItem

  defstruct item: nil

  @impl true
  def opcode, do: :server_pending_account_item_add

  @impl true
  def write(%__MODULE__{item: item}, writer), do: {:ok, PendingAccountItem.write(item, writer)}
end

defmodule BezgelorProtocol.Packets.World.ServerPendingAccountItemRemove do
  @moduledoc """
  ServerPendingAccountItemRemove (0x097D): a pending item is gone, claimed
  (`redeemed: true`) or not (transaction id wide string, then 1 bit).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct transaction_id: "", redeemed: true

  @impl true
  def opcode, do: :server_pending_account_item_remove

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_wide_string(p.transaction_id)
     |> PacketWriter.write_bits(if(p.redeemed, do: 1, else: 0), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPendingAccountItemGroupRemove do
  @moduledoc "ServerPendingAccountItemGroupRemove (0x097E): a pending item group is gone (group id u64, one unused bit)."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0

  @impl true
  def opcode, do: :server_pending_account_item_group_remove

  @impl true
  def write(%__MODULE__{group_id: group_id}, writer) do
    {:ok, writer |> PacketWriter.write_bits(group_id, 64) |> PacketWriter.write_bits(0, 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerPendingAccountItemsClear do
  @moduledoc "ServerPendingAccountItemsClear (0x0977): the pending list is empty (no payload)."
  @behaviour BezgelorProtocol.Packet.Writable

  defstruct []

  @impl true
  def opcode, do: :server_pending_account_items_clear

  @impl true
  def write(%__MODULE__{}, writer), do: {:ok, writer}
end

defmodule BezgelorProtocol.Packets.World.ServerAccountItemCooldowns do
  @moduledoc """
  ServerAccountItemCooldowns (0x0969): the running account item cooldown
  groups, `{group_id, seconds}` (the Take button is disabled while an item's
  cooldown group has time left).
  """
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct cooldowns: []

  @impl true
  def opcode, do: :server_account_item_cooldowns

  @impl true
  def write(%__MODULE__{cooldowns: cooldowns}, writer) do
    writer = PacketWriter.write_bits(writer, length(cooldowns), 32)

    {:ok,
     Enum.reduce(cooldowns, writer, fn {group, seconds}, w ->
       w |> PacketWriter.write_bits(group, 32) |> PacketWriter.write_bits(seconds, 32)
     end)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerAccountItemCooldownSet do
  @moduledoc "ServerAccountItemCooldownSet (0x0974): one cooldown group's remaining seconds."
  @behaviour BezgelorProtocol.Packet.Writable

  alias BezgelorProtocol.PacketWriter

  defstruct group_id: 0, seconds: 0

  @impl true
  def opcode, do: :server_account_item_cooldown_set

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(p.group_id, 32)
     |> PacketWriter.write_bits(p.seconds, 32)}
  end
end

defmodule BezgelorProtocol.Packets.World.ClientAccount do
  @moduledoc """
  Readers for the client's account messages (its pack functions;
  `docs/community/protocol/families/account.md`; bit-packed, no byte alignment).
  `read(opcode, payload)` returns `{:ok, map}`.

  | Opcode | Message | Fields |
  |---|---|---|
  | 0x0839 | ClientAccountItemTake | UserInventoryId u64 |
  | 0x0233 | ClientPendingAccountItemClaim | TransactionId (wide string) |
  | 0x07C6 | ClientAccountItemGiftReturn | TransactionId (wide string) |
  | 0x03F2 | ClientAccountItemGiftByIdentity | TransactionId, Identity |
  | 0x03F1 | ClientAccountItemGiftToAccountFriend | TransactionId, friend id u64, u32, Identity |
  | 0x0400 | ClientItemGenericUnlock | ItemLocation (location 9 bits, bag index u32) |
  """

  alias BezgelorProtocol.PacketReader
  alias BezgelorProtocol.Packets.World.AccountIdentity

  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(opcode, payload), do: do_read(opcode, PacketReader.new(payload))

  defp do_read(:client_account_item_take, r) do
    with {:ok, id, _r} <- PacketReader.read_bits(r, 64), do: {:ok, %{id: id}}
  end

  defp do_read(op, r) when op in [:client_pending_account_item_claim, :client_account_item_gift_return] do
    with {:ok, transaction_id, _r} <- PacketReader.read_wide_string(r),
         do: {:ok, %{transaction_id: transaction_id}}
  end

  defp do_read(:client_account_item_gift_by_identity, r) do
    with {:ok, transaction_id, r} <- PacketReader.read_wide_string(r),
         {:ok, {_realm, character_id}, _r} <- AccountIdentity.read(r),
         do: {:ok, %{transaction_id: transaction_id, character_id: character_id}}
  end

  defp do_read(:client_account_item_gift_to_account_friend, r) do
    with {:ok, transaction_id, r} <- PacketReader.read_wide_string(r),
         {:ok, friend_id, r} <- PacketReader.read_bits(r, 64),
         {:ok, _unused, r} <- PacketReader.read_bits(r, 32),
         {:ok, {_realm, _character_id}, _r} <- AccountIdentity.read(r),
         do: {:ok, %{transaction_id: transaction_id, account_friend_id: friend_id}}
  end

  defp do_read(:client_item_generic_unlock, r) do
    with {:ok, location, r} <- PacketReader.read_bits(r, 9),
         {:ok, bag_index, _r} <- PacketReader.read_bits(r, 32),
         do: {:ok, %{location: location, bag_index: bag_index}}
  end

  defp do_read(opcode, _r), do: {:error, {:unknown_account_message, opcode}}
end
