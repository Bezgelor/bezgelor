defmodule BezgelorWorld.Crafting.Materials do
  @moduledoc """
  Which materials a craft takes from where (pure). A schematic needs up to
  five `{item_id, count}` (a variant uses its parent's), times the number of
  crafts; each comes from the supply satchel first, then the bags, then the
  bank (designed: the satchel holds the gathered stock, the bags what the
  player chose to carry, the bank what is stored away; the client counts the
  satchel, the bags and the bank). Catalysts are taken from the satchel and
  the bags only. The plan takes exactly what the recipe needs, never more:
  `BezgelorWorld.Crafting` applies it in one transaction.
  """

  @typedoc "What to take: satchel slots, bag item counts and bank item counts."
  @type plan :: %{
          satchel: %{non_neg_integer() => pos_integer()},
          bags: %{non_neg_integer() => pos_integer()},
          bank: %{non_neg_integer() => pos_integer()}
        }

  @doc "The needs of `count` crafts of a recipe, merged by item: `[{item_id, count}]`."
  @spec needs([{non_neg_integer(), pos_integer()}], pos_integer()) :: [{non_neg_integer(), pos_integer()}]
  def needs(recipe, count) do
    recipe
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n * count, &(&1 + n * count)) end)
    |> Enum.sort()
  end

  @doc """
  `plan/5` without the bank: a payment that takes from the satchel and the bags
  only (`Crafting.Payment`).
  """
  @spec plan([{non_neg_integer(), pos_integer()}], map(), map(), (non_neg_integer() -> non_neg_integer() | nil)) ::
          {:ok, plan()} | {:error, {:missing, non_neg_integer(), pos_integer()}}
  def plan(needs, bags, satchel, material_of), do: plan(needs, bags, satchel, material_of, %{})

  @doc """
  Plan where each need comes from. `bags` is `%{item_id => count in bags}`,
  `bank` `%{item_id => count in the bank}`, `satchel`
  `%{material_id => amount}`, `material_of` maps an item to its satchel material
  id (or nil). Returns `{:ok, plan}` or `{:error, {:missing, item_id, short_by}}`
  for the first missing item.
  """
  @spec plan(
          [{non_neg_integer(), pos_integer()}],
          map(),
          map(),
          (non_neg_integer() -> non_neg_integer() | nil),
          map()
        ) ::
          {:ok, plan()} | {:error, {:missing, non_neg_integer(), pos_integer()}}
  def plan(needs, bags, satchel, material_of, bank) do
    Enum.reduce_while(needs, {:ok, %{satchel: %{}, bags: %{}, bank: %{}}}, fn {item, n},
                                                                              {:ok, plan} ->
      material = material_of.(item)
      in_satchel = if material, do: Map.get(satchel, material, 0) - Map.get(plan.satchel, material, 0), else: 0
      from_satchel = min(max(in_satchel, 0), n)
      rest = n - from_satchel
      in_bags = Map.get(bags, item, 0) - Map.get(plan.bags, item, 0)
      from_bags = min(max(in_bags, 0), rest)
      rest = rest - from_bags
      in_bank = Map.get(bank, item, 0) - Map.get(plan.bank, item, 0)
      from_bank = min(max(in_bank, 0), rest)

      if from_bank < rest do
        {:halt, {:error, {:missing, item, rest - from_bank}}}
      else
        plan =
          plan
          |> then(&if(from_satchel > 0, do: put_in(&1, [:satchel, material], Map.get(&1.satchel, material, 0) + from_satchel), else: &1))
          |> then(&if(from_bags > 0, do: put_in(&1, [:bags, item], Map.get(&1.bags, item, 0) + from_bags), else: &1))
          |> then(&if(from_bank > 0, do: put_in(&1, [:bank, item], Map.get(&1.bank, item, 0) + from_bank), else: &1))

        {:cont, {:ok, plan}}
      end
    end)
  end

  @doc "How many of each item a plan takes in total (satchel slots mapped back through `item_of`)."
  @spec taken(plan(), (non_neg_integer() -> non_neg_integer())) :: %{non_neg_integer() => pos_integer()}
  def taken(plan, item_of) do
    from_satchel = Enum.map(plan.satchel, fn {material, n} -> {item_of.(material), n} end)

    (from_satchel ++ Map.to_list(plan.bags) ++ Map.to_list(Map.get(plan, :bank, %{})))
    |> Enum.reduce(%{}, fn {item, n}, acc -> Map.update(acc, item, n, &(&1 + n)) end)
  end

  @doc "How many crafts the stock allows (0 when something is missing)."
  @spec craftable([{non_neg_integer(), pos_integer()}], map(), map(), (non_neg_integer() -> non_neg_integer() | nil)) :: non_neg_integer()
  def craftable([], _bags, _satchel, _material_of), do: 0

  def craftable(recipe, bags, satchel, material_of) do
    recipe
    |> Enum.map(fn {item, n} ->
      material = material_of.(item)
      have = Map.get(bags, item, 0) + if(material, do: Map.get(satchel, material, 0), else: 0)
      div(have, n)
    end)
    |> Enum.min()
  end
end
