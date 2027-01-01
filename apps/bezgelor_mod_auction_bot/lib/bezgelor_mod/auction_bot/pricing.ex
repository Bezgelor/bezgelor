defmodule BezgelorMod.AuctionBot.Pricing do
  @moduledoc """
  The bot's arithmetic, pure: the stock list setting, the price of an item, and what the buyer will pay.
  """

  # The share of fair value the buyer pays at most, by temperament (designed).
  @shares %{"fair" => 1.0, "stingy" => 0.6}
  @most_per_order 200

  @doc "The most units one order carries."
  def most_per_order, do: @most_per_order

  @doc """
  `"15891:100, 15892:50"` as `[{15891, 100}, {15892, 50}]`: the commodities the bot keeps on the book, with the
  quantity it keeps. An entry that is not `item:count` with positive integers is left out.
  """
  @spec parse_stock(String.t()) :: [{pos_integer(), pos_integer()}]
  def parse_stock(text) when is_binary(text) do
    for entry <- String.split(text, ","),
        [item, count] <- [String.split(String.trim(entry), ":")],
        {item, ""} <- [Integer.parse(item)],
        {count, ""} <- [Integer.parse(count)],
        item > 0 and count > 0,
        do: {item, count}
  end

  @doc "The unit price of an item the bot sells: its value times `multiplier`, at least 1 copper."
  @spec price(non_neg_integer(), number()) :: pos_integer()
  def price(value, multiplier), do: max(round(value * multiplier), 1)

  @doc """
  The most the buyer pays per unit for an item of `value`, in copper, for a temperament (`"off"` pays nothing):
  `value * multiplier * share`.
  """
  @spec buyer_limit(String.t(), non_neg_integer(), number()) :: non_neg_integer()
  def buyer_limit(temperament, value, multiplier) do
    case Map.fetch(@shares, temperament) do
      {:ok, share} -> round(value * multiplier * share)
      :error -> 0
    end
  end

  @doc "Which markets the setting lists: `[:commodity, :auction]` for `\"commodity, auction\"`."
  @spec markets(String.t()) :: [:commodity | :auction]
  def markets(text) do
    for word <- String.split(text, ","),
        w = String.trim(word),
        w in ["commodity", "auction"],
        do: String.to_atom(w)
  end
end
