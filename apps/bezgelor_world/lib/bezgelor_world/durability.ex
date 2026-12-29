defmodule BezgelorWorld.Durability do
  @moduledoc """
  Item durability and repair: which items have it, how it is lost, what a
  repair costs and what a damaged item sells for. Pure functions; the effects
  (database, packets, timers) are `BezgelorWorld.Durability.Service` and
  `BezgelorWorld.Repair`.

  ## Representation

  `inventory_items.durability` is the item's durability as a percent of its
  maximum (0-100; `max_durability` stays 100). The client wants a fraction of
  its own maximum (ServerItemAdd's and ServerItemDurabilityUpdate's `Durability`
  float, 0.0-1.0) and shows `round(maximum * fraction)` points, the maximum being
  the item's power level plus GameFormula 559 `dataint01` (20): `max_points/1`.
  A percent is a fraction of that; the points the client shows for it are
  `client_points/2`.

  ## What has durability

  Armor and Weapon items (Item2Family 1 and 2), as in the client
  (`Item:GetMaxDurability` is 0 for any other family, and the character sheet
  hides the meter). Costumes have none.

  ## Losing durability (designed, retail's exact numbers are unknown)

  Retail's only evidence is the client's strings: "Your equipped items suffer a
  minor durability loss" (the combat log line of a death), "This will damage
  the durability of all equipment you are carrying" (the free-suicide /stuck
  option) and the HUD alerts for items under 20% and broken ones. So:

    * **Death** (killed by a creature or the environment, not a duel):
      every equipped Armor and Weapon item loses #{5}% of its maximum
      (`death_loss/0`), a "minor" loss: twenty deaths break a set at 5% each.
    * **Use**: a weapon loses 1% after every #{100} hits it lands, an armor
      piece 1% after every #{100} hits its wearer takes (pieces in turn).
      See `BezgelorWorld.Durability.Wear`.
    * **Broken** (0%): the item stays equipped but gives no stats
      (`BezgelorWorld.Spell.PlayerProperties`); repairing restores them.

  ## Repair cost

  The client computes the price of a repair itself (`Item:GetRepairCost`, the
  Vendor window's Repair tab, `GameLib.GetRepairAllCost`, WildStar64
  `0x1403b54a0`): `trunc(f * m * v + 0.5)` in single precision, where `f` is
  GameFormula 559 `datafloat03` (#{0.25}), `m` the missing share of the item's
  durability points `(max - current) / max` (`max_points/1`, `client_points/2`)
  and `v` the item's value in copper: its calculated amount, kept by the
  client's ItemInfo constructor next to the price entries and independent of
  the table's explicit prices (`BezgelorWorld.Vendor.item_value/1`).

  A damaged item also sells for less: the client subtracts the repair cost
  from the sell price (`Item:GetSellPrice`, `0x14041bcc0`), floored at 0.
  """

  alias BezgelorData.{ScaledItems, Store}

  @family_armor 1
  @family_weapon 2

  # GameFormula 559
  @repair_formula 559
  @default_repair_share 0.25

  @death_loss_percent 5

  @doc """
  Percent of its maximum every equipped item loses when its owner dies
  (`config :bezgelor_world, :durability_death_loss`, 5 by default).
  """
  def death_loss,
    do: Application.get_env(:bezgelor_world, :durability_death_loss, @death_loss_percent)

  @doc "Item2Family of armor."
  def family_armor, do: @family_armor

  @doc "Item2Family of weapons."
  def family_weapon, do: @family_weapon

  @doc "Is this item type subject to durability (Armor and Weapon families)?"
  @spec durable?(non_neg_integer()) :: boolean()
  def durable?(item_id) do
    case family(item_id) do
      family when family in [@family_armor, @family_weapon] -> true
      _ -> false
    end
  end

  @doc "The Item2Family of an item (nil when unknown)."
  @spec family(non_neg_integer()) :: non_neg_integer() | nil
  def family(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :family_id)
      :error -> nil
    end
  end

  @doc "Is a stored item broken (durable, at 0%)?"
  @spec broken?(map()) :: boolean()
  def broken?(%{item_id: item_id} = item), do: durable?(item_id) and percent(item) <= 0
  def broken?(_), do: false

  @doc "A stored item's durability percent (100 when unset)."
  @spec percent(map()) :: non_neg_integer()
  def percent(%{durability: durability}) when is_integer(durability), do: clamp(durability)
  def percent(_), do: 100

  @doc """
  The `Durability` float the client wants (a fraction of the maximum) for a
  durability percent.
  """
  @spec fraction(number()) :: float()
  def fraction(percent), do: clamp(percent) / 100.0

  @doc """
  Lose `loss` percent: `[{item, old, new}]` for the durable items among
  `items` (maps with `:item_id` and `:durability`) whose durability changes.
  """
  @spec lose([map()], non_neg_integer()) :: [{map(), non_neg_integer(), non_neg_integer()}]
  def lose(items, loss) do
    for item <- items,
        durable?(item.item_id),
        old = percent(item),
        new = clamp(old - loss),
        new != old,
        do: {item, old, new}
  end

  @doc "The items of `items` that are damaged (durable and under 100%)."
  @spec damaged([map()]) :: [map()]
  def damaged(items), do: Enum.filter(items, &(durable?(&1.item_id) and percent(&1) < 100))

  # -- repair cost ----------------------------------------------------------------

  @doc """
  The most durability points an item has (the client's
  `Item:GetMaxDurability`): its power level plus GameFormula 559 `dataint01`
  (20) for Armor and Weapon items, 0 for any other. `saved` is the copy's own
  level (`BezgelorData.ScaledItems.saved/1`), which then counts instead.
  """
  @spec max_points(non_neg_integer(), ScaledItems.saved() | nil) :: non_neg_integer()
  def max_points(item_id, saved \\ nil) do
    with true <- durable?(item_id),
         {:ok, item} <- Store.get(:items, item_id) do
      (item |> ScaledItems.row(saved) |> Map.get(:power_level) || 0) + base_points()
    else
      _ -> 0
    end
  end

  defp base_points do
    case Store.get_game_formula(@repair_formula) do
      {:ok, %{dataint01: points}} when is_integer(points) -> points
      _ -> 20
    end
  end

  @doc """
  The points the client shows (`Item:GetDurability`, `0x1403b5360`) for an item
  with `max` points at a durability fraction: `trunc(max * fraction + 0.5)` in
  single precision, at least 1 unless the fraction is 0.
  """
  @spec client_points(non_neg_integer(), number()) :: non_neg_integer()
  def client_points(_max, fraction) when fraction <= 0, do: 0
  def client_points(0, _fraction), do: 0

  def client_points(max, fraction) do
    max(trunc(f32(f32(max * 1.0) * f32(fraction)) + 0.5), 1)
  end

  @doc """
  The cost in copper of repairing an item with this durability percent (the
  client's `Item:GetRepairCost`). 0 for items without durability or at 100%.
  `saved`: see `max_points/2`.
  """
  @spec repair_cost(non_neg_integer(), number(), ScaledItems.saved() | nil) :: non_neg_integer()
  def repair_cost(item_id, percent, saved \\ nil) do
    percent = clamp(percent)
    max = max_points(item_id, saved)
    current = client_points(max, fraction(percent))

    if max == 0 or current >= max do
      0
    else
      missing = f32(f32(max - current) / f32(max))
      client_cost(repair_share(), missing, value(item_id, saved))
    end
  end

  @doc "`repair_cost/2` of a stored item."
  @spec repair_cost(map()) :: non_neg_integer()
  def repair_cost(%{item_id: item_id} = item),
    do: repair_cost(item_id, percent(item), ScaledItems.saved(item))

  @doc "What repairing all `items` costs (the client's `GameLib.GetRepairAllCost`)."
  @spec repair_all_cost([map()]) :: non_neg_integer()
  def repair_all_cost(items), do: items |> Enum.map(&repair_cost/1) |> Enum.sum()

  @doc """
  The client's float arithmetic: `trunc(share * missing * value + 0.5)` with
  every step in single precision.
  """
  @spec client_cost(float(), float(), non_neg_integer()) :: non_neg_integer()
  def client_cost(share, missing, value) do
    cost = f32(f32(f32(share) * f32(missing)) * f32(value)) + 0.5
    trunc(f32(cost))
  end

  @doc """
  The price an item sells for at a vendor with sell multiplier `multiplier`,
  per unit: `trunc(amount * multiplier)` minus the repair cost, not below 0
  (the client's `Item:GetSellPrice`).
  """
  @spec sell_price(
          non_neg_integer(),
          non_neg_integer(),
          float(),
          number(),
          ScaledItems.saved() | nil
        ) ::
          non_neg_integer()
  def sell_price(item_id, amount, multiplier, percent, saved \\ nil) do
    max(trunc(f32(f32(amount) * f32(multiplier))) - repair_cost(item_id, percent, saved), 0)
  end

  @doc """
  The value in copper the repair cost scales with: the item's calculated amount
  (GameFormula 1078, `BezgelorWorld.Vendor.calculated_amount/1`).
  """
  @spec value(non_neg_integer(), ScaledItems.saved() | nil) :: non_neg_integer()
  def value(item_id, saved \\ nil) do
    case BezgelorWorld.Vendor.item_value(item_id, saved) do
      value when is_integer(value) and value > 0 -> value
      _ -> 0
    end
  end

  @doc "GameFormula 559 `datafloat03` (the repair share), 0.25 by default."
  @spec repair_share() :: float()
  def repair_share do
    case Store.get_game_formula(@repair_formula) do
      {:ok, %{datafloat03: share}} when is_number(share) and share > 0 -> share / 1
      _ -> @default_repair_share
    end
  end

  @doc "Round a float to single precision (the client computes in `float`)."
  @spec f32(number()) :: float()
  def f32(value) do
    <<single::float-32>> = <<value * 1.0::float-32>>
    single
  end

  defp clamp(value), do: value |> max(0) |> min(100)
end
