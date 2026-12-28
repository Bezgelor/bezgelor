defmodule BezgelorData.ScaledItems do
  @moduledoc """
  Items whose level belongs to each copy, not to the item.

  Item2 rows with flag `0x100000` hold a placeholder level (often 5): the server says the real one. A stored item
  keeps it in `item_level`, `item_quality` and `prime_tier` (`inventory_items`, `character_mail_attachments`), all nil
  for an item that has none, which then is the level and quality of its Item2 row, as every other item.

  The client reads the three from the last field of the item message, packed as
  `level + quality * 65536 + tier * 16777216` (WildStar64 `0x140445320`). A quality of 0 keeps the item's own but
  does not mark the item as scaled, so its stats and tooltip are wrong (seen in the client): `pack/1` always has one.
  """

  import Bitwise

  alias BezgelorData.Store

  @scalable 0x100000
  @fields [:item_level, :item_quality, :prime_tier]
  # Designed: any level retail or a later Prime system could ask for, and no typing mistake in the thousands.
  @levels 1..200
  # Legendary: the client calls a scaled item Prime up to Excellent (4), Eldan Prime at Superb (5) and Ancient Eldan
  # Prime from Legendary (6) (ToolTips.lua `karPrimeItemQualityStrings`).
  @highest_quality 6

  @type saved :: %{
          item_level: pos_integer(),
          item_quality: pos_integer(),
          prime_tier: non_neg_integer()
        }

  @doc "The names of the three stored fields."
  @spec fields() :: [atom()]
  def fields, do: @fields

  @doc "Does the item (an Item2 id or row) take its level from each copy?"
  @spec scalable?(term()) :: boolean()
  def scalable?(%{flags: flags}) when is_integer(flags), do: (flags &&& @scalable) != 0

  def scalable?(item_id) when is_integer(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> scalable?(item)
      _ -> false
    end
  end

  def scalable?(_item), do: false

  @doc """
  The stored fields that give a new copy of `item_id` the level `level`, at Prime tier 0 and the item's own quality,
  or a higher one up to Legendary (`quality`), which gives it more rune slots to start with (`BezgelorData.Runes`).
  Refused for an item that has a fixed level, an unknown one, a level out of `1..200` and any other quality.
  """
  @spec at_level(term(), term(), term()) ::
          {:ok, saved()} | {:error, :not_scalable | :invalid_level | :invalid_quality}
  def at_level(item_id, level, quality \\ nil) do
    cond do
      not scalable?(item_id) ->
        {:error, :not_scalable}

      not (is_integer(level) and level in @levels) ->
        {:error, :invalid_level}

      true ->
        {:ok, %{quality_id: own}} = Store.get(:items, item_id)
        quality = if quality == nil, do: own, else: quality

        if is_integer(quality) and (quality == own or quality in own..@highest_quality//1),
          do: {:ok, %{item_level: level, item_quality: quality, prime_tier: 0}},
          else: {:error, :invalid_quality}
    end
  end

  @doc """
  The level, quality and tier a stored item has of its own, or nil: none saved, or saved on an item whose level is
  fixed (which keeps the level of its row).
  """
  @spec saved(map() | nil) :: saved() | nil
  def saved(%{item_id: item_id, item_level: level, item_quality: quality} = stored)
      when is_integer(level) and level > 0 and is_integer(quality) and quality > 0 do
    if scalable?(item_id),
      do: %{
        item_level: level,
        item_quality: quality,
        prime_tier: Map.get(stored, :prime_tier) || 0
      }
  end

  def saved(_stored), do: nil

  @doc "The stored fields of an item to copy with it (mail, buyback), nil values included."
  @spec carry(map()) :: map()
  def carry(stored), do: Map.new(@fields, &{&1, Map.get(stored, &1)})

  @doc """
  The Item2 row as this copy has it: its saved level and quality in place of the row's, and `scaled?` for the rules
  that differ for such a copy (`BezgelorData.Runes.add_limit/1`).
  """
  @spec row(map(), saved() | nil) :: map()
  def row(row, nil), do: row

  def row(row, %{item_level: level, item_quality: quality}),
    do: Map.merge(row, %{power_level: level, quality_id: quality, scaled?: true})

  @doc "The number the item message carries for a saved level."
  @spec pack(saved()) :: non_neg_integer()
  def pack(%{item_level: level, item_quality: quality, prime_tier: tier}),
    do: level ||| quality <<< 16 ||| tier <<< 24
end
