defmodule BezgelorData.DecorSources do
  @moduledoc """
  Where the housing decor, the FABkits of a home's plugs and the items that unlock a plug or a remodel option come
  from that no other list hands out: `decor_finds.json` (what creatures, content, challenges, matches and bags give)
  and `decor_vendors.json` (what vendors sell), both written by `tools/housing/decor_plan.py`.
  `tools/housing/decor_sources.py` counts the sources of every decor, `tools/housing/plug_sources.py` those of every
  plug and remodel option.

  A creature's or an end chest's `ratio` is its recorded decor for each recorded piece of gear, so it follows the
  gear the server gives (`BezgelorWorld.Loot.DecorFinds`). Each list carries its own `provenance` and `basis`;
  docs/design/designed-values.md, "Housing decor sources" and "Housing plug and remodel sources".

  Both files are read once (`:persistent_term`); without them nothing is added.
  """

  alias BezgelorData.DataDir

  require Logger

  @finds "decor_finds.json"
  @vendors "decor_vendors.json"

  @typedoc "`{item id, weight}` pairs, and how often one of them comes."
  @type decor_list :: %{items: [{pos_integer(), pos_integer()}], ratio: float()}

  @doc "The decor any creature may drop."
  @spec world() :: decor_list() | nil
  def world, do: finds().world

  @doc "The decor of one creature, a boss as a rule, or nil."
  @spec boss(non_neg_integer()) :: decor_list() | nil
  def boss(creature_id), do: finds().bosses[creature_id]

  @doc "The decor of the end chest of the content public event `event_id` ends, or nil."
  @spec event(non_neg_integer()) :: decor_list() | nil
  def event(event_id), do: finds().events[event_id]

  @doc "What a challenge gives: `%{tier: tier it is given from, items: [item id]}`, or nil."
  @spec challenge(non_neg_integer()) :: %{tier: pos_integer(), items: [pos_integer()]} | nil
  def challenge(challenge_id), do: finds().challenges[challenge_id]

  @doc "The items recorded for a home plot's chest with no plug named: any challenge of a housing plug may give one."
  @spec home_challenge_items() :: [pos_integer()]
  def home_challenge_items, do: finds().home

  @doc "The decor of the battleground and arena reward bags, with the `:chance` of one for a finished match."
  @spec matches() :: %{items: [{pos_integer(), pos_integer()}], chance: float()} | nil
  def matches, do: finds().matches

  @doc "The FABkits any creature may drop, in a list of their own beside the decor's."
  @spec kit_world() :: decor_list() | nil
  def kit_world, do: finds().kit_world

  @doc "The FABkits of the creatures that had one of their own (Forgemaster Trogun), or nil."
  @spec kit_creature(non_neg_integer()) :: decor_list() | nil
  def kit_creature(creature_id), do: finds().kit_creatures[creature_id]

  @doc "The FABkits of the battleground and arena reward bags, as `matches/0`."
  @spec kit_matches() :: %{items: [{pos_integer(), pos_integer()}], chance: float()} | nil
  def kit_matches, do: finds().kit_matches

  @doc "A bag with recorded contents, in the shape of `BezgelorData.Store.decor_chest/1`, or nil."
  @spec chest(non_neg_integer()) :: map() | nil
  def chest(item_id), do: finds().chests[item_id]

  @doc "The vendors of `decor_vendors.json`."
  @spec vendors() :: [map()]
  def vendors, do: stock().vendors

  @doc "Our prices, `%{item id => {currency type id, amount}}`: used only where the client gives the good none."
  @spec prices() :: %{pos_integer() => {pos_integer(), pos_integer()}}
  def prices, do: stock().prices

  @doc "The vendor rows (`npc_vendors.json`'s shape) of the vendors no other table knows. The id is the creature's."
  @spec vendor_rows() :: [map()]
  def vendor_rows do
    for %{new: true} = v <- vendors() do
      %{
        id: v.creature_id,
        creature_id: v.creature_id,
        vendor_type: "housing_decor",
        affiliation_id: 0,
        name_text_id: v.name_text_id,
        buy_price_multiplier: 1.0,
        sell_price_multiplier: 0.25
      }
    end
  end

  @doc """
  The stock records with these vendors' goods added at the end. A good may carry a `:group` (the LocalizedText id
  of its heading in the vendor window), a `:prerequisite_id` (the reputation it asks for) and an `:event` (the live
  event it is sold in). An item a vendor sells already is not added again.
  """
  @spec add_stock([map()]) :: [map()]
  def add_stock(inventories) do
    added = Map.new(vendors(), &{&1.creature_id, &1})

    known =
      Enum.map(inventories, fn inventory ->
        case added[inventory.creature_id] do
          nil ->
            inventory

          vendor ->
            have = MapSet.new(inventory.items, & &1.item_id)

            %{
              inventory
              | items: inventory.items ++ Enum.reject(goods(vendor), &(&1.item_id in have))
            }
        end
      end)

    new =
      for %{new: true} = v <- vendors() do
        %{
          vendor_id: v.creature_id,
          creature_id: v.creature_id,
          vendor_type: "housing_decor",
          name: v.name,
          provenance: v.provenance,
          basis: v.basis,
          items: goods(v)
        }
      end

    known ++ new
  end

  defp goods(vendor) do
    extra = if vendor[:event], do: %{event: vendor.event}, else: %{}

    # (`account_item` marks a good for whoever reads the file; the stock does not need it)
    for good <- vendor.goods,
        do: good |> Map.delete(:account_item) |> Map.merge(extra) |> Map.merge(%{quantity: -1, price_multiplier: 1.0})
  end

  # -- reading ------------------------------------------------------------------------

  defp finds, do: cached(@finds, &read_finds/1)
  defp stock, do: cached(@vendors, &read_vendors/1)

  @doc false
  def reset, do: Enum.each([@finds, @vendors], &:persistent_term.erase({__MODULE__, &1}))

  defp cached(file, read) do
    key = {__MODULE__, file}

    case :persistent_term.get(key, nil) do
      nil ->
        value = file |> load() |> read.()
        :persistent_term.put(key, value)
        value

      value ->
        value
    end
  end

  defp load(file) do
    path = Path.join(DataDir.designed(), file)

    with {:ok, text} <- File.read(path), {:ok, data} <- Jason.decode(text, keys: :atoms) do
      data
    else
      error ->
        Logger.warning("No housing decor sources from #{file}: #{inspect(error, limit: 3)}")
        %{}
    end
  end

  defp read_finds(data) do
    list = &%{items: pairs(&1.items), ratio: &1.ratio}
    matches = &%{items: pairs(&1.items), chance: &1.chance}
    kits = data[:kits] || %{}

    %{
      world: data[:world] && list.(data.world),
      bosses: for(b <- data[:bosses] || [], id <- b.creature_ids, into: %{}, do: {id, list.(b)}),
      events:
        for(e <- data[:events] || [], id <- e.public_event_ids, into: %{}, do: {id, list.(e)}),
      challenges:
        Map.new(data[:challenges] || [], &{&1.challenge_id, Map.take(&1, [:tier, :items])}),
      home: get_in(data, [:home_challenges, :items]) || [],
      matches: data[:matches] && matches.(data.matches),
      kit_world: kits[:world] && list.(kits.world),
      kit_creatures: for(c <- kits[:creatures] || [], id <- c.creature_ids, into: %{}, do: {id, list.(c)}),
      kit_matches: kits[:matches] && matches.(kits.matches),
      chests:
        Map.new(
          data[:chests] || [],
          &{&1.item_id, %{open: :one, picks: 1, contents: pairs(&1.items), account_items: []}}
        )
    }
  end

  defp read_vendors(data) do
    %{
      vendors: data[:vendors] || [],
      prices:
        for(
          p <- data[:prices] || [],
          id <- p.item_ids,
          into: %{},
          do: {id, {p.currency_type_id, p.amount}}
        )
    }
  end

  defp pairs(items), do: Enum.map(items, fn [item_id, weight] -> {item_id, weight} end)
end
