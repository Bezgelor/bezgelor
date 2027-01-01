defmodule BezgelorWorld.Tradeskills.RunesAndHerbsTablesTest do
  @moduledoc """
  Rune elements and herb nodes against every row of the client's tables. The server reads them from
  ids (the rune's Item2Type, the node's Creature2 display group and TradeskillHarvestingInfo), so a
  text table in another language changes nothing. The expected values come from the English names,
  which the server does not read.

  Not async: the language tests rewrite rows of the shared text table and put them back.
  """
  use ExUnit.Case, async: false

  alias BezgelorData.{Runes, Store, Tradeskills}
  alias BezgelorWorld.Harvest.Yields

  @farmer 20
  @herbs_category 10
  @rune_family 33

  # Single elements by number, and the element pair of each combination rune's name.
  @singles %{"air" => 1, "water" => 2, "earth" => 3, "fire" => 4, "logic" => 5, "life" => 6}
  @combos %{
    "steam" => ~w(fire water),
    "magma" => ~w(fire earth),
    "smoke" => ~w(fire air),
    "phoenix" => ~w(fire life),
    "plasma" => ~w(fire logic),
    "clay" => ~w(water earth),
    "mist" => ~w(water air),
    "blood" => ~w(water life),
    "ice" => ~w(water logic),
    "sand" => ~w(earth air),
    "floral" => ~w(earth life),
    "metal" => ~w(earth logic),
    "zephyr" => ~w(air life),
    "lightning" => ~w(air logic),
    "genetic" => ~w(life logic)
  }

  defp text(id) do
    case BezgelorData.get_text(id) do
      {:ok, text} -> text |> String.replace(~r/\{p:[^}]*\}/, "") |> String.trim()
      :error -> ""
    end
  end

  # The elements an English Item2Type name gives ("Fire Rune - Basic", "Steam Rune"), or nil.
  defp by_name(type_id) do
    with {:ok, %{localizedTextId: id}} <- Store.get(:item_types, type_id),
         [_, word] <- Regex.run(~r/^(\w+) Rune\b/i, text(id)) do
      case String.downcase(word) do
        "fusion" -> Enum.to_list(1..7)
        word when is_map_key(@singles, word) -> [@singles[word]]
        word when is_map_key(@combos, word) -> Enum.map(@combos[word], &@singles[&1])
        _ -> nil
      end
    else
      _ -> nil
    end
  end

  defp rune_family_items do
    for %{family_id: @rune_family} = item <- Store.list(:items), do: item
  end

  # Farm nodes: `{creature_id, English node name}`.
  defp farm_nodes do
    for %{id: id, localizedTextIdName: name} <- Tradeskills.harvest_creatures(),
        match?(%{tradeskill_id: @farmer}, Tradeskills.harvest_node(id)),
        do: {id, text(name)}
  end

  # The satchel's herbs: `{item_id, item name text id}`.
  defp herbs do
    for %{tradeskillMaterialCategoryId: @herbs_category, item2IdStatRevolution: item_id} <-
          Tradeskills.materials_list() do
      {:ok, item} = BezgelorData.get_item(item_id)
      {item_id, item.name_text_id}
    end
  end

  defp expected_yield(name, herbs_by_name) do
    {base, range} =
      case name do
        "Overgrown " <> base -> {base, {3, 6}}
        base -> {base, {2, 4}}
      end

    case Map.get(herbs_by_name, base) do
      nil -> nil
      item -> {item, nil, nil, range}
    end
  end

  # Run `fun` with other words in the text table, then put the rows back.
  defp with_texts(rows, fun) do
    table = :bezgelor_data_texts
    before = Enum.flat_map(rows, fn {id, _} -> :ets.lookup(table, id) end)
    :ets.insert(table, rows)

    try do
      fun.()
    after
      :ets.insert(table, before)
    end
  end

  test "every rune item of every type gives the elements of its type; no other item of the family does" do
    items = rune_family_items()

    results =
      for item <- items, do: {item.type_id, Runes.rune_elements(item.id), by_name(item.type_id)}

    assert Enum.reject(results, fn {_type, got, expected} -> got == expected end) == []

    types = for {type, elements, _} <- results, elements != nil, uniq: true, do: type
    # Every single element type with items (352-358, 419-424; Fusion - Set, 425, has none).
    assert Enum.all?(Enum.to_list(352..358) ++ Enum.to_list(419..424), &(&1 in types))
    assert Enum.count(results, fn {_, elements, _} -> elements != nil end) == 1_331
    assert length(items) == 2_264
  end

  test "all sixty herb nodes give their herb, the overgrown ones more; the other farm nodes nothing" do
    herbs_by_name = Map.new(herbs(), fn {item, name_id} -> {text(name_id), item} end)
    nodes = farm_nodes()

    results =
      for {id, name} <- nodes do
        {id, name, Yields.table(Tradeskills.harvest_node(id)),
         expected_yield(name, herbs_by_name)}
      end

    assert Enum.reject(results, fn {_, _, got, expected} -> got == expected end) == []

    given = for {_, _, {item, _, _, range}, _} <- results, do: {item, range}
    assert length(nodes) == 78
    assert length(given) == 60
    assert given |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> length() == 20
    assert Enum.count(given, fn {_, range} -> range == {3, 6} end) == 20
  end

  test "every herb node can give the seeds of its own herb" do
    seeds_by_herb =
      for {id, "" <> name} <- farm_nodes(),
          {seeds, chance} <- [Yields.seeds(Tradeskills.harvest_node(id))] do
        {:ok, item} = BezgelorData.get_item(seeds)
        herb = String.replace_prefix(name, "Overgrown ", "")
        assert text(item.name_text_id) =~ ~r/^#{herb} Seeds/, "#{id} #{name}: #{seeds}"
        assert chance == if(herb == name, do: 0.1, else: 0.5)
        {herb, seeds}
      end

    assert length(seeds_by_herb) == 60
    assert seeds_by_herb |> Enum.uniq() |> length() == 20
  end

  test "rune elements do not depend on the language of the text table" do
    items = rune_family_items() |> Enum.uniq_by(& &1.type_id)
    before = Map.new(items, &{&1.id, Runes.rune_elements(&1.id)})

    renamed =
      for item <- items,
          {:ok, %{localizedTextId: id}} <- [Store.get(:item_types, item.type_id)] do
        {id, "Rune élémentaire #{item.type_id}"}
      end

    with_texts(renamed, fn ->
      assert Map.new(items, &{&1.id, Runes.rune_elements(&1.id)}) == before
    end)
  end

  test "herb nodes do not depend on the language of the text table" do
    nodes = for {id, _} <- farm_nodes(), do: Tradeskills.harvest_node(id)
    before = Enum.map(nodes, &Yields.table/1)

    node_names =
      for %{creature_id: id} <- nodes, {:ok, c} <- [Store.get(:tradeskill_creatures, id)] do
        {c.localizedTextIdName, "Pflanze #{id}"}
      end

    item_names = for {item, name_id} <- herbs(), do: {name_id, "Kraut #{item}"}

    with_texts(Enum.uniq_by(node_names, &elem(&1, 0)) ++ item_names, fn ->
      assert Enum.map(nodes, &Yields.table/1) == before
    end)
  end
end
