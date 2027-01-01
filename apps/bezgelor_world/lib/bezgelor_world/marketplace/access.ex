defmodule BezgelorWorld.Marketplace.Access do
  @moduledoc """
  Who may use the commodity exchange and the auction house right now: the
  connection side of `BezgelorWorld.Marketplace`, like `BezgelorWorld.Bank.Access`.

  The client opens the windows itself when the player interacts with a unit
  (InteractionType 0x4B `CommodityMarketplace`, 0x4C `ItemAuctionhouse`;
  `ToggleMarketplaceWindow` and `ToggleAuctionWindow`). The server records the
  unit as the session's `:market_unit` (`{kind, unit_id}`) when it is a broker
  or auctioneer in the zone within reach (Creature2 `activationFlags` bit 17
  for a commodities broker, bit 18 for an auctioneer), and every request that
  lists, buys or sells checks it again, so a window left open after walking
  away or teleporting buys nothing. The player's own order and auction lists
  and cancels are allowed anywhere (the Listings window opens from the menu).
  Any other interaction, including the client's close (type 0x65), closes it.
  """

  import Bitwise, only: [band: 2]

  alias BezgelorData.Store
  alias BezgelorWorld.{Interaction, ModuleChecks}

  require Logger

  @interaction_commodity 0x4B
  @interaction_auction 0x4C
  # Creature2.activationFlags
  @flag_commodity 0x20000
  @flag_auction 0x40000

  @doc "InteractionType CommodityMarketplace."
  def interaction_commodity, do: @interaction_commodity
  @doc "InteractionType ItemAuctionhouse."
  def interaction_auction, do: @interaction_auction

  @doc "The kind of window an interaction type opens, or nil."
  @spec kind(non_neg_integer()) :: :commodity | :auction | nil
  def kind(@interaction_commodity), do: :commodity
  def kind(@interaction_auction), do: :auction
  def kind(_), do: nil

  @doc "Is this creature a commodities broker (`:commodity`) or an auctioneer (`:auction`)?"
  @spec broker?(:commodity | :auction, non_neg_integer() | nil) :: boolean()
  def broker?(kind, creature_id) when is_integer(creature_id) do
    flag = if kind == :commodity, do: @flag_commodity, else: @flag_auction

    case Store.get_creature_full(creature_id) do
      {:ok, %{activationFlags: flags}} when is_integer(flags) -> band(flags, flag) != 0
      _ -> false
    end
  end

  def broker?(_, _), do: false

  @doc """
  The player interacts with unit `unit_id` for a window of `kind`: it must be
  a broker of that kind in the zone within reach. `{:ok, session}` with
  `:market_unit`, or `{:error, reason}`; `{:denied, text}` when a server module keeps the character from the markets
  (`BezgelorWorld.ModuleChecks`).
  """
  @spec open(map(), :commodity | :auction, non_neg_integer()) ::
          {:ok, map()} | {:error, atom() | {:denied, String.t()}}
  def open(session, kind, unit_id) do
    with {:ok, unit} <- unit(session, unit_id),
         true <- broker?(kind, unit.creature_id) || {:error, :not_a_broker},
         true <- Interaction.in_range?(session, unit.position) || {:error, :too_far},
         :ok <- allowed(session) do
      Logger.debug("[Marketplace] #{session[:character_name]} opened the #{kind} window at unit #{unit_id}")

      :telemetry.execute([:bezgelor, :marketplace, :opened], %{count: 1}, %{
        character_id: session[:character_id],
        kind: kind,
        unit_id: unit_id
      })

      {:ok, Map.put(session, :market_unit, {kind, unit_id})}
    end
  end

  defp allowed(session) do
    character = %{
      id: session[:character_id],
      name: session[:character_name],
      level: Map.get(session[:character] || %{}, :level)
    }

    with {:deny, text} <- ModuleChecks.interact(:market, character), do: {:error, {:denied, text}}
  end

  defp unit(session, unit_id) do
    case Interaction.unit(session, unit_id) do
      {:ok, unit} -> {:ok, unit}
      :error -> {:error, :no_unit}
    end
  end

  @doc "The player's interaction ended or moved on."
  @spec close(map()) :: map()
  def close(session), do: Map.delete(session, :market_unit)

  @doc "Is the window of `kind` open with its broker still in the zone and within reach?"
  @spec open?(map(), :commodity | :auction) :: boolean()
  def open?(session, kind) do
    with {^kind, unit_id} <- session[:market_unit],
         {:ok, unit} <- Interaction.unit(session, unit_id) do
      broker?(kind, unit.creature_id) and Interaction.in_range?(session, unit.position) and
        allowed(session) == :ok
    else
      _ -> false
    end
  end
end
