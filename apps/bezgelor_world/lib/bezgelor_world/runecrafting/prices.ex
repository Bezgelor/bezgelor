defmodule BezgelorWorld.Runecrafting.Prices do
  @moduledoc """
  What the client's Runecrafting window charges for a change to an item's rune slots (`CraftingLib.GetEngravingInfo`),
  by the client's own formulas (WildStar64.exe 16042). The client tells the server only what it wants, never the price,
  so the server works it out the same way.

  The price in credits (`0x140513cc0`) goes by the item's level (a copy with a level of its own: that one; one made with
  a power core: the core's) and its quality's `runeCostMultiplier`:

      silver = ceil(f0 * multiplier / 100 * e^(f1 * e^(f2 / f3 * level)))    GameFormula 1327: f0 .. f3

  Adding a slot costs that times GameFormula 962 `datafloat01` (`0x140513f30`), rerolling an empty one times 964
  `datafloat01` (`0x140514170`), recovering a rune the price of a new slot times 963 `datafloat0` (`0x1405143c0`), each
  rounded up to a full silver. How many slots the item has makes no difference. Destroying a rune is free.

  A chosen element, and recovering a rune from the group currency's side, cost **service tokens** instead:

  | Change | Tokens | From |
  |---|---|---|
  | a new slot of a chosen element | `dataint0` + `dataint01` x slots | GameFormula 1313, the item's quality |
  | another, chosen element | `dataint0` + `dataint01` x slots | GameFormula 1312, the item's quality |
  | a rune recovered | (`dataint0` + `dataint01` x slots) x (`dataint02` + the rune's set power) | GameFormula 1314, the rune's quality |

  where slots is the quality's `defaultRunes`, and the set power the rune's `itemSetPower` (none: 0).

  The client works with single precision numbers, and the rounding up shows the difference: each step is rounded to one
  here as well. `runecrafting_prices_test.exs` holds what the client's own code gives.
  """

  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorData.Store

  @curve 1327
  @add 962
  @recover 963
  @reroll 964
  @chosen_reroll 1312
  @chosen_add 1313
  @token_recover 1314
  # The client's e, in single precision.
  @e 2.7182817459106445

  @type kind :: :add | :reroll | :recover

  @doc "The price in credits (copper) for an item row (`power_level`, `quality_id`), or :error without one."
  @spec credits(kind(), map()) :: {:ok, pos_integer()} | :error
  def credits(kind, row) do
    with %{runeCostMultiplier: multiplier} <- Data.item_quality(Map.get(row, :quality_id) || 0),
         {:ok, curve} <- Store.get_game_formula(@curve),
         {:ok, base} <- positive(silver(curve, multiplier, Map.get(row, :power_level) || 0)) do
      kind |> steps() |> Enum.reduce_while({:ok, base}, &part/2) |> copper()
    else
      _ -> :error
    end
  end

  @doc """
  The price in service tokens: of a new or another slot of a chosen element by the item's row, of a recovered rune by the
  rune's row. :error without one.
  """
  @spec tokens(kind(), map()) :: {:ok, pos_integer()} | :error
  def tokens(:add, item), do: chosen(@chosen_add, item)
  def tokens(:reroll, item), do: chosen(@chosen_reroll, item)

  def tokens(:recover, rune) do
    with {:ok, tokens} <- chosen(@token_recover, rune),
         {:ok, %{dataint02: base}} <- Store.get_game_formula(@token_recover),
         do: positive(tokens * (base + set_power(rune.id)))
  end

  defp chosen(formula, row) do
    with %{defaultRunes: slots} <- Data.item_quality(Map.get(row, :quality_id) || 0),
         {:ok, %{dataint0: base, dataint01: each}} <- Store.get_game_formula(formula) do
      positive(base + each * slots)
    else
      _ -> :error
    end
  end

  defp set_power(rune_id) do
    with {:ok, %{itemRuneInstanceId: id}} <- Store.get(:item_rune_links, rune_id),
         {:ok, %{itemSetPower: power}} <- Store.get(:item_rune_instances, id) do
      power
    else
      _ -> 0
    end
  end

  # The formula rows an action's price goes through, one after the other.
  defp steps(:add), do: [{@add, :datafloat01}]
  defp steps(:reroll), do: [{@reroll, :datafloat01}]
  defp steps(:recover), do: [{@add, :datafloat01}, {@recover, :datafloat0}]

  defp part({formula, field}, {:ok, silver}) do
    with {:ok, row} <- Store.get_game_formula(formula),
         {:ok, silver} <- positive(share(silver * 100, Map.fetch!(row, field))) do
      {:cont, {:ok, silver}}
    else
      _ -> {:halt, :error}
    end
  end

  defp copper({:ok, silver}), do: {:ok, silver * 100}
  defp copper(:error), do: :error

  defp positive(price) when price > 0, do: {:ok, price}
  defp positive(_price), do: :error

  defp silver(curve, multiplier, level) do
    most = single(single(single(curve.datafloat0) * single(multiplier)) / 100)
    slope = single(single(curve.datafloat02) / single(curve.datafloat03))
    inner = power(single(slope * level))
    ceil(single(power(single(inner * single(curve.datafloat01))) * most))
  end

  # Of a price in copper, in full silver.
  defp share(copper, factor), do: ceil(single(single(single(copper) * single(factor)) / 100))

  defp power(exponent), do: single(:math.pow(@e, exponent))

  defp single(number) do
    <<rounded::float-32>> = <<number::float-32>>
    rounded
  end
end
