defmodule BezgelorProtocol.Packets.World.P2PTrade do
  @moduledoc """
  The player-to-player trade family (`docs/research/2026-10-11-trade.md`).
  Layouts are the client's own pack and unpack functions (checked with
  `BezgelorProtocol.ClientOracle`); the names and the result codes are
  NexusForever's models, which carry the same messages but no handlers.

  Client messages, read by `BezgelorProtocol.Packets.World.ClientP2PTrading`:

  | Message | Sent by | Payload |
  |---|---|---|
  | ClientP2PTradingInitiateTrade 0x0192 | `P2PTrading.InitiateTrade(unit)` | TargetUnitId u32 |
  | ClientP2PTradingAcceptInvite 0x018C | `P2PTrading.AcceptInvite` | none |
  | ClientP2PTradingDeclineInvite 0x0191 | `P2PTrading.DeclineInvite` | none |
  | ClientP2PTradingAddItem 0x018D | `P2PTrading.AddItem(inventory item)` | ItemGuid u64 |
  | ClientP2PTradingRemoveItem 0x0194 | `P2PTrading.RemoveItem(item id)` | ItemGuid u64 |
  | ClientP2PTradingSetMoney 0x0197 | `P2PTrading.SetMoney` | Credits u64 |
  | ClientP2PTradingCommit 0x0190 | the Commit / Accept button | none |
  | ClientP2PTradingCancelTrade 0x018F | `P2PTrading.CancelTrade` | none |

  Server messages (each has its own module here):

  | Message | Client handler |
  |---|---|
  | ServerP2PTradeInvite 0x0193 | allocates the trade (inviter, me) and fires `P2PTradeInvite`: the invite prompt |
  | ServerP2PTradeResult 0x0196 | updates the trade's flags by result code and fires `P2PTradeResult`; with `Cancelled` also `P2PCancelTrade` and frees the trade |
  | ServerP2PTradeUpdateItem 0x018E | clears both commit flags, adds the item to the trade list, fires `P2PTradeChange` |
  | ServerP2PTradeItemRemoved 0x0195 | clears both commit flags, removes the item with that guid, fires `P2PTradeChange` |
  | ServerP2PTradeUpdateMoney 0x0198 | stores the money against the unit id (mine or the partner's), fires `P2PTradeChange` |
  """

  # P2PTradeResultCode (the client's constants in order; NexusForever's enum).
  @results %{
    error_initiating: 0,
    player_log_out: 1,
    player_canceled: 2,
    player_accepted_invite: 3,
    player_declined_invite: 4,
    missing_player: 5,
    initiator_committed: 6,
    initiator_uncommitted: 7,
    target_committed: 8,
    target_uncommitted: 9,
    nothing_to_trade: 10,
    finished_success: 11,
    db_failed_to_init: 12,
    db_failed: 13,
    error_adding_item: 14,
    error_removing_item: 15,
    target_busy: 16,
    target_not_allowed_to_trade: 17,
    invite_failed_no_trading: 18
  }

  @doc "The result codes by name."
  @spec results() :: %{atom() => 0..18}
  def results, do: @results

  @doc "The code of a result name (or the integer itself)."
  @spec result(atom() | non_neg_integer()) :: 0..18
  def result(code) when is_integer(code), do: code
  def result(name) when is_map_key(@results, name), do: Map.fetch!(@results, name)
end

defmodule BezgelorProtocol.Packets.World.ClientP2PTrading do
  @moduledoc """
  The trade family's client messages (layouts: `BezgelorProtocol.Packets.World.P2PTrade`).

  The client packs `RemoveItem` and `SetMoney` as 64 bits, like `AddItem`; the
  NexusForever models read them as 32.
  """

  alias BezgelorProtocol.PacketReader

  @empty [
    :client_p2p_trading_accept_invite,
    :client_p2p_trading_decline_invite,
    :client_p2p_trading_cancel_trade,
    :client_p2p_trading_commit
  ]

  @doc "Read a trade message: `{:ok, map}` or `{:error, reason}`."
  @spec read(atom(), binary()) :: {:ok, map()} | {:error, term()}
  def read(opcode, _payload) when opcode in @empty, do: {:ok, %{}}

  def read(:client_p2p_trading_initiate_trade, payload) do
    with {:ok, unit_id, _} <- PacketReader.read_uint32(PacketReader.new(payload)),
         do: {:ok, %{target_unit_id: unit_id}}
  end

  def read(:client_p2p_trading_add_item, payload), do: u64(payload, :item_guid)
  def read(:client_p2p_trading_remove_item, payload), do: u64(payload, :item_guid)
  def read(:client_p2p_trading_set_money, payload), do: u64(payload, :credits)
  def read(opcode, _payload), do: {:error, {:not_a_trade_message, opcode}}

  defp u64(payload, key) do
    with {:ok, value, _} <- PacketReader.read_uint64(PacketReader.new(payload)),
         do: {:ok, %{key => value}}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerP2PTradeInvite do
  @moduledoc "ServerP2PTradeInvite (0x0193): InviterUnitId u32. See `P2PTrade`."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  defstruct inviter_unit_id: 0

  @impl true
  def opcode, do: :server_p2p_trade_invite

  @impl true
  def write(%__MODULE__{} = p, writer),
    do: {:ok, PacketWriter.write_uint32(writer, p.inviter_unit_id)}
end

defmodule BezgelorProtocol.Packets.World.ServerP2PTradeResult do
  @moduledoc """
  ServerP2PTradeResult (0x0196): Result 5 bits, Cancelled 1 bit. `result` is a
  name from `BezgelorProtocol.Packets.World.P2PTrade.results/0` or the code.
  `cancelled` ends the trade on the client (it fires `P2PCancelTrade` and frees
  the trade). See `P2PTrade`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World.P2PTrade
  defstruct result: :error_initiating, cancelled: false

  @impl true
  def opcode, do: :server_p2p_trade_result

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_bits(P2PTrade.result(p.result), 5)
     |> PacketWriter.write_bits(if(p.cancelled, do: 1, else: 0), 1)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerP2PTradeItemRemoved do
  @moduledoc "ServerP2PTradeItemRemoved (0x0195): ItemGuid u64. See `P2PTrade`."
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  defstruct item_guid: 0

  @impl true
  def opcode, do: :server_p2p_trade_item_removed

  @impl true
  def write(%__MODULE__{} = p, writer),
    do: {:ok, PacketWriter.write_uint64(writer, p.item_guid)}
end

defmodule BezgelorProtocol.Packets.World.ServerP2PTradeUpdateMoney do
  @moduledoc """
  ServerP2PTradeUpdateMoney (0x0198): UnitId u32, then Credits u64. The client
  stores the credits against whichever of the two traders' unit ids it names.
  (NexusForever's model writes the credits first; the client's unpack reads the
  unit id first.) See `P2PTrade`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter
  defstruct unit_id: 0, credits: 0

  @impl true
  def opcode, do: :server_p2p_trade_update_money

  @impl true
  def write(%__MODULE__{} = p, writer) do
    {:ok,
     writer
     |> PacketWriter.write_uint32(p.unit_id)
     |> PacketWriter.write_uint64(p.credits)}
  end
end

defmodule BezgelorProtocol.Packets.World.ServerP2PTradeUpdateItem do
  @moduledoc """
  ServerP2PTradeUpdateItem (0x018E), 80 bytes in the client's trade list:

  ```
  TradeIndex u32, OwnerUnitId u32, ItemId 18, ItemGuid u64, Quantity u32,
  RandomCircuitData u64, RandomGlyphData u32, ThresholdData u64,
  CoreItem2Id 18, Microchips[5] u32
  ```

  The three values after Quantity are the item's random-property fields in the
  order of `NetworkItem`; the last 18 bits are the power core a crafted item was
  made with and the five words its stat multipliers (float32), as in
  `NetworkItem.circuit_fields/1`: the trade window gives them to the item stat
  calculation (WildStar64 `0x14074b688`-`0x14074b6e4`). Zero for any other item.
  See `P2PTrade`.
  """
  @behaviour BezgelorProtocol.Packet.Writable
  alias BezgelorProtocol.PacketWriter

  defstruct trade_index: 0,
            owner_unit_id: 0,
            item_id: 0,
            item_guid: 0,
            quantity: 1,
            random_circuit_data: 0,
            random_glyph_data: 0,
            threshold_data: 0,
            core_item_id: 0,
            microchips: [0, 0, 0, 0, 0]

  @impl true
  def opcode, do: :server_p2p_trade_update_item

  @impl true
  def write(%__MODULE__{} = p, writer) do
    writer =
      writer
      |> PacketWriter.write_uint32(p.trade_index)
      |> PacketWriter.write_uint32(p.owner_unit_id)
      |> PacketWriter.write_bits(p.item_id, 18)
      |> PacketWriter.write_uint64(p.item_guid)
      |> PacketWriter.write_uint32(p.quantity)
      |> PacketWriter.write_uint64(p.random_circuit_data)
      |> PacketWriter.write_uint32(p.random_glyph_data)
      |> PacketWriter.write_uint64(p.threshold_data)
      |> PacketWriter.write_bits(p.core_item_id, 18)

    {:ok, Enum.reduce(p.microchips, writer, &PacketWriter.write_uint32(&2, &1))}
  end
end
