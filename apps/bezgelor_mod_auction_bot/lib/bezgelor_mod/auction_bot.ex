defmodule BezgelorMod.AuctionBot do
  @moduledoc """
  Auction bot: a seller and a buyer for solo and small realms, where the market is empty because nobody else is
  selling. AzerothCore's `mod-ah-bot`, as a module.

  WildStar has two markets, the commodity exchange and the auction house, and both are shared between the
  factions (design 5.4), so the bot is one module character, "Exchange Agent".

    * The **seller** (`BezgelorMod.AuctionBot.Seller`, its own process) keeps the commodities of `commodities` on
      the book up to the quantities listed, at the item's value times `price_multiplier`. Gear listings are not
      made.
    * The **buyer** (`handle_event/3` on `market_listed`) buys what a player lists at or under what its
      temperament pays: an auction at its buyout, a commodity sell order in full.

  The seller's items and the buyer's credits are minted, so the bot is an economy faucet by design; the daily caps
  and the `module` field of every economy event keep it measurable. What the seller earns stays with its
  character and leaves the economy.

  Settings:

    * `markets`: `commodity`, `auction`, comma separated. The seller serves the commodity exchange; the buyer
      each market listed.
    * `commodities`: `item:count` entries, comma separated, the commodities the seller keeps on the book.
      Empty: the seller sells nothing.
    * `price_multiplier`: the multiplier over an item's value, for the seller's prices and the buyer's limit.
    * `listings_per_cycle`, `cycle_seconds`: how many commodities the seller tops up each cycle, and how often.
    * `buyer`: `off`, `fair` (pays up to the fair price) or `stingy` (60% of it).
    * `mint_items_per_day`, `mint_credits_per_day`: the daily caps on what it mints.
  """

  use Bezgelor.Module,
    id: :auction_bot,
    name: "Auction bot",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary:
      "A seller and a buyer for the commodity exchange and the auction house, for realms with few players.",
    url: "https://dred.bezgelor.com/modules/auction_bot"

  alias Bezgelor.Hooks.MarketListed
  alias Bezgelor.Module.Api
  alias Bezgelor.Module.Api.Market
  alias BezgelorMod.AuctionBot.{Pricing, Seller}

  @character_name "Exchange Agent"

  @doc "The module character's name."
  def character_name, do: @character_name

  @impl true
  def hooks, do: [event: [:market_listed]]

  @impl true
  def settings do
    [
      markets: [type: :string, default: "commodity,auction", doc: "Markets: commodity, auction"],
      commodities: [
        type: :string,
        default: "",
        doc: "Commodities the seller keeps listed, item:count, comma separated"
      ],
      price_multiplier: [
        type: :float,
        default: 1.2,
        min: 0.1,
        max: 10.0,
        doc: "Multiplier over an item's value"
      ],
      listings_per_cycle: [type: :integer, default: 10, doc: "Commodities topped up per cycle"],
      cycle_seconds: [type: :integer, default: 300, doc: "Seconds between cycles"],
      buyer: [type: :string, default: "off", doc: "Buyer: off, fair, stingy"],
      mint_items_per_day: [type: :integer, default: 500, doc: "Most items minted a day"],
      mint_credits_per_day: [
        type: :integer,
        default: 1_000_000,
        doc: "Most credits minted a day (copper)"
      ]
    ]
  end

  def child_spec(opts), do: %{id: Seller, start: {Seller, :start_link, [opts]}}

  @impl true
  def handle_event(:market_listed, %MarketListed{} = listing, state) do
    settings = Bezgelor.Hooks.settings(:auction_bot)
    ctx = %{module: :auction_bot, settings: settings}

    with true <- settings.buyer in ["fair", "stingy"],
         {:ok, who} <- character(ctx, state),
         true <- listing.character_id != who.id do
      buy(ctx, who, listing, settings)
      {:ok, Map.put(state, :who, who)}
    else
      _ -> {:ok, state}
    end
  end

  defp character(_ctx, %{who: %{} = who}), do: {:ok, who}
  defp character(ctx, _state), do: Api.character(ctx, @character_name)

  # An auction at its buyout when the unit price is within what the buyer pays.
  defp buy(ctx, who, %MarketListed{kind: :auction, buyout: buyout, quantity: n} = l, settings)
       when is_integer(buyout) and buyout > 0 and is_integer(n) and n > 0 do
    if :auction in Pricing.markets(settings.markets) and within?(ctx, l, div(buyout, n), settings) do
      with :ok <- Api.mint(:credits, %{character_id: who.id, amount: buyout}, ctx) do
        Market.buy(ctx, who, %{auction_id: l.auction_id, buyout: buyout})
      end
    end
  end

  # A commodity sell order in full.
  defp buy(
         ctx,
         who,
         %MarketListed{kind: :order, side: :sell, price: price, quantity: n} = l,
         settings
       )
       when is_integer(price) and price > 0 and is_integer(n) and n > 0 do
    if :commodity in Pricing.markets(settings.markets) and within?(ctx, l, price, settings) do
      with :ok <- Api.mint(:credits, %{character_id: who.id, amount: price * n}, ctx) do
        Market.place_order(ctx, who, %{
          side: :buy,
          item_id: l.item_id,
          count: min(n, Pricing.most_per_order()),
          price: price
        })
      end
    end
  end

  defp buy(_ctx, _who, _listing, _settings), do: :ok

  defp within?(ctx, listing, unit_price, settings) do
    case Market.item_value(ctx, listing.item_id) do
      value when is_integer(value) and value > 0 ->
        unit_price <= Pricing.buyer_limit(settings.buyer, value, settings.price_multiplier)

      _ ->
        false
    end
  end
end
