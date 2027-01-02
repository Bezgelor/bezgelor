defmodule BezgelorWorld.Trade do
  @moduledoc """
  Player-to-player trade (`docs/research/2026-10-11-trade.md`; NexusForever has
  the messages but no trade). Two players open a window, offer up to eight items
  and credits each, lock their offers with Commit, and the second Commit runs the
  exchange as one database transaction (`BezgelorDb.Trades`): everything moves
  or nothing does.

  | Module | Role |
  |---|---|
  | `BezgelorWorld.Trade.Core` | the trade as a pure state machine (invite, offers, commits, ending) |
  | `BezgelorWorld.Trade.Server` | a process per pair: timers, probes of the zone, the exchange, packets, events |
  | `BezgelorWorld.Trade.Rules` | the limits and what may be traded |
  | `BezgelorWorld.Handler.TradeHandler` | the eight client messages |
  | `BezgelorWorld.Zone.TradeHooks` | the zone's answer about the traders (range, alive, combat) |
  | `BezgelorDb.Trades` | the atomic transfer |

  Players are in at most one trade (`BezgelorWorld.Trade.Registry`, by
  character id). Everything is logged with a `[Trade]` tag, emitted as
  `trade.*` events (and `item.*` / `currency.*` events with source and sink
  `trade`), and visible in the portal at `/admin/trades`.
  """

  alias BezgelorWorld.Trade.Server

  @registry BezgelorWorld.Trade.Registry
  @supervisor BezgelorWorld.Trade.Supervisor

  @doc "The supervision tree entries: the registry and the trade supervisor."
  def children do
    [
      {Registry, keys: :unique, name: @registry},
      {DynamicSupervisor, strategy: :one_for_one, name: @supervisor}
    ]
  end

  @doc """
  The initiator asked to trade with the player whose unit id is `target_guid`.
  `context`: `%{character_id, guid, name, connection, world_id, instance_id}`.
  Starts the trade process, which checks the pair and either sends the invite or
  tells the initiator why not. A player already trading is ignored (the client
  doesn't offer the option).
  """
  @spec initiate(map(), non_neg_integer()) :: :ok | {:error, term()}
  def initiate(context, target_guid) do
    cond do
      Server.whereis(context.character_id) ->
        {:error, :already_trading}

      # A shadow-muted player's request goes nowhere, without an answer.
      BezgelorWorld.Social.Moderation.shadowed?(context.character_id) ->
        :ok

      true ->
        start(context, target_guid)
    end
  end

  defp start(context, target_guid) do
    args = %{
      trade_id: trade_id(),
      initiator: Map.take(context, [:character_id, :guid, :name, :connection]),
      target_guid: target_guid,
      world: {context.world_id, context.instance_id}
    }

    case DynamicSupervisor.start_child(@supervisor, {Server, args}) do
      {:ok, _pid} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  A client message for the trade `character_id` is in:
  `:accept_invite | :decline_invite | :cancel | :commit | {:add_item, guid} |
  {:remove_item, guid} | {:set_money, credits}`. Ignored when not trading.
  """
  @spec request(integer(), term()) :: :ok | :no_trade
  defdelegate request(character_id, request), to: Server

  @doc "Is this character in a trade?"
  @spec active?(integer()) :: boolean()
  def active?(character_id), do: Server.whereis(character_id) != nil

  @doc """
  The character leaves the world and its connection lives on (`BezgelorProtocol.EntryHandover`): its trade ends as at a
  logout. An exchange that is under way is finished first; this waits for it.
  """
  @spec leave(integer()) :: :ok
  defdelegate leave(character_id), to: Server

  @doc "The running trades (for the portal)."
  defdelegate list, to: Server

  # Unique across restarts: milliseconds since the epoch, then 10 bits of counter.
  # (The event stream stores it as the subject id, a bigint.)
  defp trade_id do
    System.os_time(:millisecond) * 1024 + rem(System.unique_integer([:positive]), 1024)
  end
end
