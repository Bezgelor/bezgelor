defmodule BezgelorWorld.SchematicPricesTest do
  @moduledoc """
  The prices of the goods that schematics use, for every schematic of the tradeskill table and every pick of
  the tradeskill's effects, with the buy prices the server charges (`Vendor.buy_price/1`, the designed
  prices included) and the value a vendor assigns to the result (`Durability.sell_price/4` at a
  multiplier of 1.0, undamaged).

  A material may also be one the crafter made: its cost is the cheapest way to get it, buying it or
  crafting it (with the effects that make that cheapest), so a change of one price is followed through
  chains of crafts as well.

  Schematic 3304 (Fleeting Density Nanites, Technologist tier 6) is left as it is. It is a hand craft of a
  grid variant, made one at a time with paid additives, and its target is not always hit. It is the only
  exception: the test fails for any other schematic that does not fit.
  """
  use ExUnit.Case, async: true

  alias BezgelorData.{Store, Tradeskills}
  alias BezgelorWorld.{Durability, Vendor}
  alias BezgelorWorld.Tradeskills.Modifiers

  # The one schematic left as it is, with the reason above.
  @known_case 3304

  # Effects that change what a craft takes or gives: fewer materials, more output, a chance a material is kept.
  @cost_types [6, 10, 11]

  # Every item some vendor offers: the stock lists and the captured vendor.
  defp sold_items do
    from_lists =
      for vendor <- Store.get_all_vendors(),
          {:ok, shop} <- [Vendor.stock(vendor.creature_id)],
          entry <- shop.items,
          do: entry.item_id

    captured =
      for vendor <- Store.get_all_vendors(),
          {:ok, %{items: items}} <- [Store.get_entity_vendor(vendor.creature_id)],
          entry <- items,
          do: entry.item_id

    MapSet.new(from_lists ++ captured)
  end

  # The credits one unit of the item costs at a vendor, or nil when it is bought with anything else.
  defp credit_cost(item_id) do
    case Vendor.buy_price(item_id) do
      [{1, amount}, {0, 0}] -> amount / Vendor.buy_stack_count(item_id)
      _ -> nil
    end
  end

  defp credit_value(item_id) do
    for {1, amount} <- Vendor.sell_price(item_id), amount > 0, reduce: 0 do
      acc -> acc + Durability.sell_price(item_id, amount, 1.0, 100)
    end
  end

  # Every way to pick the tradeskill's effects (one per tier, or none), as Modifiers entries.
  defp effect_picks(tradeskill_id) do
    tradeskill_id
    |> Tradeskills.talent_tiers()
    |> Enum.map(fn tier ->
      effects =
        for bonus <- Tradeskills.tier_bonuses(tier),
            entries =
              Enum.filter(Tradeskills.bonus_entries(bonus), &(&1.type in @cost_types)),
            entries != [],
            do: entries

      [[] | effects]
    end)
    |> Enum.reduce([[]], fn options, picks -> for p <- picks, o <- options, do: p ++ o end)
  end

  # One way to craft a schematic with one pick of effects: what each material costs in units and how
  # likely it is spent (the chance a material is kept), the number made, and what that many are worth.
  defp options(schematic, materials, picks) do
    ts = schematic.tradeSkillId
    output = schematic.item2IdOutput
    type = Tradeskills.item_type(output)

    picks
    |> Enum.map(fn entries ->
      count = Modifiers.output_count(entries, ts, type, max(schematic.outputCount, 1))

      spent =
        materials
        |> Modifiers.reduce_materials(entries, ts, type, &Tradeskills.item_type/1)
        |> Enum.map(fn {item_id, n} ->
          kept =
            entries
            |> Modifiers.select(11, ts,
              item_type: type,
              material_type: Tradeskills.item_type(item_id)
            )
            |> Enum.reduce(1.0, &(&2 * (1 - &1.value)))

          {item_id, n * kept}
        end)

      {spent, count, credit_value(output) * count}
    end)
    |> Enum.uniq()
  end

  defp cost_of(spent, costs),
    do: Enum.sum(for {item, n} <- spent, do: Map.fetch!(costs, item) * n)

  # What one unit of every item costs at best: bought at a vendor, or crafted from materials that
  # themselves cost that, with the effects that make it cheapest. Repeated until nothing gets cheaper.
  defp cheapest(vendor_costs, crafts) do
    Enum.reduce_while(1..40, vendor_costs, fn _, costs ->
      better =
        Enum.reduce(crafts, costs, fn {_schematic, output, opts}, acc ->
          opts =
            Enum.filter(opts, fn {spent, _, _} ->
              Enum.all?(spent, &Map.has_key?(acc, elem(&1, 0)))
            end)

          case opts do
            [] ->
              acc

            _ ->
              unit =
                opts
                |> Enum.map(fn {spent, count, _} -> cost_of(spent, acc) / count end)
                |> Enum.min()

              known = Map.get(acc, output)

              if known == nil or unit < known - 1.0e-6,
                do: Map.put(acc, output, unit),
                else: acc
          end
        end)

      if better == costs, do: {:halt, costs}, else: {:cont, better}
    end)
  end

  test "the prices of vendor goods fit every schematic that uses them, whatever the picks" do
    sold = sold_items()

    vendor_costs =
      for item <- sold, cost = credit_cost(item), into: %{}, do: {item, cost}

    schematics =
      for schematic <- Store.list(:tradeskill_schematics),
          match?({:ok, _}, Store.get(:items, schematic.item2IdOutput)),
          materials = Tradeskills.materials(schematic),
          materials != [],
          do: {schematic, materials}

    picks =
      for ts <- schematics |> Enum.map(&elem(&1, 0).tradeSkillId) |> Enum.uniq(),
          into: %{},
          do: {ts, effect_picks(ts)}

    # The effects this test is about are in the tables: more than the pick of no effect.
    assert Enum.any?(picks, fn {_, p} -> length(p) > 1 end)

    crafts =
      for {schematic, materials} <- schematics,
          do:
            {schematic, schematic.item2IdOutput,
             options(schematic, materials, Map.fetch!(picks, schematic.tradeSkillId))}

    costs = cheapest(vendor_costs, crafts)

    # Schematics whose materials every one has a cost, bought or crafted.
    checked =
      for {schematic, materials} <- schematics,
          Enum.all?(materials, fn {item, _} -> Map.has_key?(costs, item) end),
          do: schematic

    assert length(checked) > 50

    # Those whose materials a vendor sells outright, the ones the first check was made of.
    direct =
      for {schematic, materials} <- schematics,
          Enum.all?(materials, fn {item, _} -> Map.has_key?(vendor_costs, item) end),
          do: schematic

    assert length(direct) > 50
    assert length(checked) >= length(direct)

    off =
      for {schematic, _, opts} <- crafts,
          schematic in checked,
          Enum.any?(opts, fn {spent, _count, value} -> value > cost_of(spent, costs) end),
          do: schematic.id

    assert off -- [@known_case] == [],
           "a schematic does not fit the prices of its materials: #{inspect(off -- [@known_case])}"

    assert Enum.all?(direct, &(&1.id != @known_case)),
           "#{@known_case} is made of crafted goods, not of vendor goods alone"
  end
end
