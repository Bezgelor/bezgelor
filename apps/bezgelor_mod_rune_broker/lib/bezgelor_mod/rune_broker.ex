defmodule BezgelorMod.RuneBroker do
  @moduledoc """
  Rune broker: the vendors the realm names also sell runes. AzerothCore's `mod-npc-enchanter`, in WildStar's terms.

  Runes are made with the Runecrafting tradeskill and slotted anywhere; what a solo player lacks is the runes
  themselves. The module is one filter on `vendor_stock` and no process: a listed vendor's list gains the runes
  its settings select, after the vendor's own items. Prices are the client's (a rune costs what the client's
  tables say), so the shop, the purchase and the buyback work as they do for any item.

  Settings:

    * `vendors`: creature ids of the vendors that carry runes, comma separated. Empty: no vendor does. (Which
      creatures are the capitals' runecrafting vendors is not in a table; the realm chooses.)
    * `elements`: which elements, comma separated from `air, water, earth, fire, logic, life, fusion`; empty: all.
      A rune that fits two elements is offered when it fits either.
    * `min_level`, `max_level`: the level a rune needs.
    * `min_quality`: the least quality id (the client's ItemQuality; 3 is Good).
    * `max_items`: the most runes added, lowest level first.
  """

  use Bezgelor.Module,
    id: :rune_broker,
    name: "Rune broker",
    version: "1.0.0",
    hook_api: "~> 1.0",
    summary: "Chosen vendors also sell runes, so a solo player can fill a rune slot.",
    url: "https://dred.bezgelor.com/modules/rune_broker"

  alias Bezgelor.Hooks.VendorStock
  alias BezgelorData.{Runes, Store}

  @elements %{
    "air" => 1,
    "water" => 2,
    "earth" => 3,
    "fire" => 4,
    "logic" => 5,
    "life" => 6,
    "fusion" => 7
  }
  @rune_family 33

  @impl true
  def hooks, do: [filter: [vendor_stock: 50]]

  @impl true
  def settings do
    [
      vendors: [
        type: :string,
        default: "",
        doc: "Creature ids of the vendors that carry runes, comma separated"
      ],
      elements: [
        type: :string,
        default: "",
        doc: "Elements: air, water, earth, fire, logic, life, fusion; empty: all"
      ],
      min_level: [type: :integer, default: 1, doc: "Lowest level a rune needs"],
      max_level: [type: :integer, default: 50, doc: "Highest level a rune needs"],
      min_quality: [type: :integer, default: 3, doc: "Least quality id (3 is Good)"],
      max_items: [type: :integer, default: 100, doc: "Most runes added to a shop"]
    ]
  end

  @impl true
  def filter(:vendor_stock, %VendorStock{creature_id: id, items: items} = stock, %{settings: s}) do
    if Integer.to_string(id) in words(s.vendors) do
      have = MapSet.new(items, & &1.item_id)

      added =
        for rune <- runes(s),
            not MapSet.member?(have, rune),
            do: %{item_id: rune, category_index: 0}

      %{stock | items: items ++ added}
    else
      stock
    end
  end

  # The rune items the settings select, lowest level first.
  defp runes(s) do
    wanted = wanted_elements(s.elements)

    all_runes()
    |> Enum.filter(fn {_id, item, fits} ->
      item.required_level in s.min_level..s.max_level//1 and item.quality_id >= s.min_quality and
        (wanted == :all or Enum.any?(fits, &(&1 in wanted)))
    end)
    |> Enum.sort_by(fn {id, item, _} -> {item.required_level, id} end)
    |> Enum.take(max(s.max_items, 0))
    |> Enum.map(&elem(&1, 0))
  end

  defp wanted_elements(text) do
    case words(text) do
      [] -> :all
      names -> for n <- names, e = @elements[String.downcase(n)], do: e
    end
  end

  # Every rune in the client's item table, found once.
  defp all_runes do
    case :persistent_term.get({__MODULE__, :runes}, nil) do
      nil ->
        found =
          for item <- Store.list(:items),
              item.family_id == @rune_family,
              fits = Runes.rune_elements(item.id),
              do: {item.id, item, fits}

        if found != [], do: :persistent_term.put({__MODULE__, :runes}, found)
        found

      found ->
        found
    end
  end

  defp words(text), do: for(w <- String.split(text, ","), w = String.trim(w), w != "", do: w)
end
