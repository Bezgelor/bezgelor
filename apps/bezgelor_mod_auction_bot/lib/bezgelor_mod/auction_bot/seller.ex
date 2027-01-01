defmodule BezgelorMod.AuctionBot.Seller do
  @moduledoc """
  The bot's seller: its own process on its own timer, never in a zone. Every cycle it tops the book up, for each
  commodity of the stock list, to the quantity the list names (`Market.open_quantity/3` says what it has resting).
  """

  use GenServer

  alias Bezgelor.Hooks
  alias Bezgelor.Module.Api
  alias Bezgelor.Module.Api.Market
  alias BezgelorMod.AuctionBot.Pricing

  require Logger

  @id :auction_bot
  @first_cycle_ms 5_000

  def start_link(opts), do: GenServer.start_link(__MODULE__, opts)

  @impl true
  def init(_opts) do
    Process.send_after(self(), :cycle, @first_cycle_ms)
    {:ok, %{who: nil}}
  end

  @impl true
  def handle_info(:cycle, state) do
    settings = Hooks.settings(@id)
    state = cycle(settings, state)
    Process.send_after(self(), :cycle, max(settings[:cycle_seconds] || 300, 5) * 1_000)
    {:noreply, state}
  end

  def handle_info(_other, state), do: {:noreply, state}

  @doc "Run one cycle with the module's settings; the character it acts as is made on the first one."
  @spec cycle(map(), map()) :: map()
  def cycle(settings, state) do
    ctx = %{module: @id, settings: settings}

    if :commodity in Pricing.markets(settings.markets) do
      case who(ctx, state) do
        {:ok, who} ->
          stock = Pricing.parse_stock(settings.commodities)

          Enum.each(
            Enum.take(stock, max(settings.listings_per_cycle, 0)),
            &top_up(ctx, who, &1, settings)
          )

          %{state | who: who}

        {:error, reason} ->
          Logger.warning("auction bot: no character: #{inspect(reason)}")
          state
      end
    else
      state
    end
  end

  defp who(_ctx, %{who: %{} = who}), do: {:ok, who}
  defp who(ctx, _state), do: Api.character(ctx, BezgelorMod.AuctionBot.character_name())

  defp top_up(ctx, who, {item_id, target}, settings) do
    have = Market.open_quantity(ctx, who, item_id)
    want = min(target - ((is_integer(have) && have) || target), Pricing.most_per_order())
    value = Market.item_value(ctx, item_id)

    if is_integer(value) and value > 0 and want > 0 do
      order = %{
        side: :sell,
        item_id: item_id,
        count: want,
        price: Pricing.price(value, settings.price_multiplier)
      }

      case Market.place_order(ctx, who, order) do
        {:ok, _} ->
          :ok

        {:error, reason} ->
          Logger.debug("auction bot: #{want} x #{item_id} not listed: #{inspect(reason)}")
      end
    end
  end
end
