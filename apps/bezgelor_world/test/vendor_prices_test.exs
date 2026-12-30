defmodule BezgelorWorld.VendorPricesTest do
  @moduledoc """
  Vendor prices, over every vendor's list of goods sold for credits alone. A failure names each list's provenance: a
  `guess` row is ours to leave out (`REMOVED_ITEMS` in tools/vendor_inventory_generator.py), a `reference` row was
  recorded and needs a look at its price.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorWorld.Account.Unlocks
  alias BezgelorWorld.Crafting.{LootBags, Salvage}
  alias BezgelorWorld.{Durability, Vendor}

  # %{item id => price of one unit in copper} of every good some vendor sells for credits alone
  defp credit_goods do
    for vendor <- Store.get_all_vendors(),
        {:ok, shop} <- [captured_or_listed(vendor.creature_id)],
        entry <- shop.items,
        not is_map_key(entry, :costs),
        [{1, amount}, {0, 0}] <- [Vendor.buy_price(entry.item_id)],
        into: %{},
        do: {entry.item_id, amount / Vendor.buy_stack_count(entry.item_id)}
  end

  defp captured_or_listed(creature_id) do
    with :error <- Store.get_entity_vendor(creature_id), do: Vendor.stock(creature_id)
  end

  defp value(items),
    do: items |> Enum.map(fn {id, count} -> count * unit_value(id) end) |> Enum.sum()

  defp unit_value(item_id) do
    for {1, amount} <- Vendor.sell_price(item_id), amount > 0, reduce: 0 do
      acc -> acc + Durability.sell_price(item_id, amount, 1.0, 100)
    end
  end

  # What a salvage gives on average, from `Salvage.roll/2` itself. Its first roll (a critical success) multiplies the
  # rest, and the others (the count, then each chance) add up independently, so each is averaged alone over the middles
  # of a hundred equal steps while the others give their least (every chance is a whole percent).
  defp average_salvage(item, slots \\ 0..5) do
    kind = %{
      type_id: item.type_id,
      power_level: item.power_level || 0,
      quality_id: item.quality_id || 0
    }

    with nil <- Process.get({:salvage, kind, slots}) do
      least = rolled(kind, nil, 0.0)

      [crit | rest] =
        for slot <- slots, do: mean(for step <- 0..99, do: rolled(kind, slot, (step + 0.5) / 100))

      average =
        if least == 0,
          do: 0,
          else: crit / least * (least + Enum.sum(for part <- rest, do: part - least))

      Process.put({:salvage, kind, slots}, average)
      average
    end
  end

  # The value of one salvage whose roll number `slot` is `roll`: no critical success, one material and no other otherwise
  defp rolled(kind, slot, roll) do
    counter = :counters.new(1, [])

    next = fn ->
      at = :counters.get(counter, 1)
      :counters.add(counter, 1, 1)
      if at == slot, do: roll, else: Enum.at([0.999, 0.0, 0.999, 0.999, 0.999, 0.999], at)
    end

    kind |> Salvage.roll(next) |> value()
  end

  defp mean(values), do: Enum.sum(values) / length(values)

  # The most a box can give, by the kinds of contents the vendors' boxes have. A dye the account learns is worth nothing.
  defp best_box(%{dye: {:item, quality}}),
    do: quality |> Unlocks.crate_dyes() |> Map.values() |> Enum.map(&unit_value/1) |> Enum.max()

  defp best_box(%{chest: %{open: :all, contents: contents}}), do: value(contents)

  defp best_box(%{chest: %{contents: contents} = chest}) do
    contents
    |> Enum.map(fn {id, _weight} -> unit_value(id) end)
    |> Enum.sort(:desc)
    |> Enum.take(Map.get(chest, :picks, 1))
    |> Enum.sum()
  end

  defp best_box(%{items: items, credits: credits} = box) do
    for kind <- [:gear, :pick, :challenge, :by_level],
        do: refute(is_map_key(box, kind), "a vendor sells a box of kind #{kind}: compare it here")

    credits + value(items)
  end

  defp opened_or_salvaged(item_id) do
    {:ok, item} = Store.get(:items, item_id)

    cond do
      box = LootBags.contents(item_id) ->
        best_box(box)

      Salvage.salvageable?(item) and Salvage.rolls_materials?(item.type_id) ->
        average_salvage(item)

      true ->
        0
    end
  end

  defp worth(item_id), do: max(unit_value(item_id), opened_or_salvaged(item_id))

  # {recipe, materials, output, count} of every recipe that makes an item we know (a variant uses its parent's materials)
  defp recipes do
    for recipe <- Store.list(:tradeskill_schematics),
        [_ | _] = materials <- [Tradeskills.materials(recipe)],
        match?({:ok, _}, Store.get(:items, recipe.item2IdOutput)),
        do: {recipe.id, materials, recipe.item2IdOutput, max(recipe.outputCount, 1)}
  end

  # The least each item costs in credits, bought or made of such goods
  defp costs(costs, recipes) do
    made =
      for {_id, materials, output, count} <- recipes,
          cost = cost(materials, costs),
          reduce: costs do
        acc -> Map.update(acc, output, cost / count, &min(&1, cost / count))
      end

    if made == costs, do: costs, else: costs(made, recipes)
  end

  # What the materials cost, nil when one is not to be had for credits
  defp cost(materials, costs) do
    if Enum.all?(materials, fn {id, _} -> is_map_key(costs, id) end),
      do: Enum.sum(for {id, count} <- materials, do: costs[id] * count)
  end

  # Which kinds of lists hold the item
  defp provenances(item_id) do
    for vendor <- Store.get_all_vendors(),
        {:ok, shop} <- [Store.get_vendor_inventory_for_creature(vendor.creature_id)],
        Enum.any?(shop.items, &(&1.item_id == item_id)),
        uniq: true,
        do: shop.provenance
  end

  test "the price of every good sold for credits" do
    goods = credit_goods()
    assert map_size(goods) > 1_000

    above =
      for {item, price} <- goods,
          got = worth(item),
          got > price,
          do: %{item: item, price: price, worth: got, lists: provenances(item)}

    assert above == []
  end

  test "the price of what is made only of such goods" do
    recipes = recipes()
    costs = costs(credit_goods(), recipes)

    compared =
      for {id, materials, output, count} <- recipes,
          cost = cost(materials, costs),
          do: {id, output, count, cost}

    assert length(compared) > 100

    above =
      for {id, output, count, cost} <- compared,
          got = worth(output) * count,
          got > cost,
          do: %{recipe: id, output: output, cost: cost, worth: got}

    assert above == []
  end

  test "the helper's mean agrees with many rolls" do
    # Blue heavy armour of the last material tier: a second and a third material and a power core
    kind = %{type_id: 15, power_level: 50, quality_id: 3}
    :rand.seed(:exsss, {1, 2, 3})
    real = mean(for _ <- 1..50_000, do: kind |> Salvage.roll() |> value())
    assert_in_delta average_salvage(kind) / real, 1.0, 0.03
  end

  test "the mean counts the Rune Fragment" do
    kind = %{type_id: 15, power_level: 50, quality_id: 3}
    assert unit_value(78_100) > 0
    # 6%, doubled by the quality's critical successes
    part = 0.06 * (1 + Salvage.crit_chance(3)) * unit_value(78_100)
    assert_in_delta average_salvage(kind) - average_salvage(kind, 0..4), part, 1.0e-6
  end
end
