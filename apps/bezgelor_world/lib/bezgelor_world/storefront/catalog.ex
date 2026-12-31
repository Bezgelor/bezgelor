defmodule BezgelorWorld.Storefront.Catalog do
  @moduledoc """
  The storefront catalog, **designed from the client's tables**.

  The client has no offers or prices; the retail server read them from a database
  (NexusForever keeps them in its world database, which is empty). What the client
  data does have is the *things a store sells*: `AccountItem.tbl` (2,219 rows: an item,
  an entitlement, an account currency or a generic unlock set that a purchase puts in
  the account inventory), `Item2.tbl` for their names, qualities and tooltips,
  `StoreDisplayInfo.tbl` for the preview models, and `StoreLink.tbl` for the category ids
  the client deep-links to (Pets 78, Mounts 31, Dyes 39). The catalog is built from them:

    * one **offer** per AccountItem that a store would sell: items, the entitlements of
      `Pricing.sold_entitlements/0` and the currency bundles of `Pricing.sold_currencies/0`;
      not the items that only a reward track or the daily login hands out, and not the
      premium currencies themselves;
    * **categories** designed here (`categories/0`), with the client's own ids where
      `StoreLink` gives them;
    * **prices** from `Storefront.Pricing` (designed), in premium currency and Omnibits;
    * each offer's **display info** (the preview model) when a `StoreDisplayInfo` row has
      the item's exact name.

  The result is built once and kept in `:persistent_term` (a few thousand small maps);
  `reload/0` rebuilds it. Staff changes (`store_offer_settings`) are applied on top by
  `Storefront.catalog/0`, not here, so this module is pure.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Storefront.Pricing

  @key {__MODULE__, :catalog}

  # The store's root category: the client's `StorefrontLib.GetCategoryTree` lists the
  # categories whose parent is 26 (51 on a PTR client) as the top level, and the store
  # window shows "catalog unavailable" when that list is empty (`0x1404eae60`,
  # Storefront.lua BuildNavigation). The featured page is category 76 (77 on a PTR
  # client; GameFormula 1320, `0x1404f1a30`).
  @root_category 26
  @featured_category 76

  # Beginner Basics, the section Learning to Shop (10510) sends a new player to: first in the tree
  # so it is the store's first tab. A designed id, unused by the client's StoreLink.tbl.
  @beginner_basics 80

  # Category tree, [id, parent, name, description]. 31 Mounts, 78 Pets and 39 Dyes are the
  # ids StoreLink.tbl gives; the rest are designed.
  @categories [
    {@beginner_basics, 0, "Beginner Basics", "A first purchase for new adventurers."},
    {31, 0, "Mounts", "Ground mounts and hoverboards."},
    {32, 31, "Mount Flair", "Front, side and rear flair for your mounts."},
    {78, 0, "Pets", "Vanity companions that follow you around."},
    {40, 0, "Style", "Make your character look the way you like."},
    {39, 40, "Dyes", "Colours for your costumes."},
    {41, 40, "Costume Pieces", "Single armour and weapon appearances."},
    {42, 40, "Costume Kits", "Whole outfits."},
    {43, 40, "Titles", "Show off with a title."},
    {44, 40, "Disguises", "Dress up as something else."},
    {50, 0, "Housing", "Decor, sky and ground remodels, and homes."},
    {51, 50, "Decor", "Furnishings for your home."},
    {52, 50, "Homes and Remodels", "Houses, sky and ground remodels and FABkits."},
    {53, 50, "Decor Bags", "Surprise bags of decor."},
    {60, 0, "Account", "Upgrades that apply to your whole account."},
    {61, 60, "Account Upgrades", "Slots, unlocks and conveniences."},
    {62, 60, "Services and Tokens", "Service tokens, renames, transfers and boosts."},
    {70, 0, "Fun and Utility", "Toys, bags and other helpful things."},
    # The home page (`Storefront.Featured`). Parent 0 on the wire too (see wire_parent_id/1):
    # the client lists no navigation entry for it.
    {@featured_category, 0, "Featured Items", "A few of the best-value offers in the store."}
  ]

  # Item2 type_id => {kind, category id}. The type ids are the client's (the survey of the
  # 2,121 item AccountItems is in docs/research/2026-10-12-storefront.md).
  @type_kinds %{
    183 => {:mount, 31},
    367 => {:mount, 31},
    368 => {:mount_flair, 32},
    369 => {:mount_flair, 32},
    370 => {:mount_flair, 32},
    372 => {:mount_flair, 32},
    373 => {:mount_flair, 32},
    374 => {:mount_flair, 32},
    136 => {:pet, 78},
    332 => {:dye, 39},
    450 => {:dye_bag, 39},
    184 => {:costume_piece, 41},
    185 => {:costume_piece, 41},
    186 => {:costume_piece, 41},
    187 => {:costume_piece, 41},
    188 => {:costume_piece, 41},
    189 => {:costume_piece, 41},
    192 => {:costume_weapon, 41},
    449 => {:costume_kit, 42},
    212 => {:costume_kit, 42},
    143 => {:title, 43},
    496 => {:disguise, 44},
    155 => {:decor, 51},
    142 => {:house, 52},
    553 => {:remodel, 52},
    164 => {:fabkit, 52},
    451 => {:decor_bag, 53},
    462 => {:boost, 62},
    554 => {:toy, 70},
    134 => {:bag, 70},
    153 => {:lockbox_key, 70}
  }

  @type offer :: %{
          id: pos_integer(),
          account_item_id: pos_integer(),
          name: String.t(),
          description: String.t(),
          kind: atom(),
          category_id: pos_integer(),
          quality: integer() | nil,
          premium_price: pos_integer(),
          alternative_price: pos_integer(),
          display_info_id: non_neg_integer(),
          display_flags: non_neg_integer(),
          items: [%{account_item_id: pos_integer(), amount: pos_integer()}]
        }

  @type t :: %{
          categories: [map()],
          offers: %{pos_integer() => offer()},
          by_category: %{pos_integer() => [pos_integer()]}
        }

  @doc "The catalog (built on first use)."
  @spec get() :: t()
  def get do
    case :persistent_term.get(@key, nil) do
      nil -> reload()
      catalog -> catalog
    end
  end

  @doc "Rebuild the catalog from the loaded tables."
  @spec reload() :: t()
  def reload do
    catalog = build()
    :persistent_term.put(@key, catalog)
    catalog
  end

  @doc """
  The parent id the top-level categories carry on the wire (`parent_id` 0 here): 26,
  the client's root (`config :bezgelor_world, :storefront_root_category`, 51 for a PTR
  client).
  """
  @spec root_category_id() :: pos_integer()
  def root_category_id,
    do: Application.get_env(:bezgelor_world, :storefront_root_category, @root_category)

  @doc """
  The parent id a category carries on the wire. A top-level category is under the client's root
  (`root_category_id/0`, 26). The featured category keeps 0: the client's navigation tree
  (`GetCategoryTree`) lists only categories under the root and the children of those, so a
  category under 0 never becomes a second tab next to the client's own Featured button. It is
  still a category the client knows, which is what the groups' `categories` need.
  """
  @spec wire_parent_id(map()) :: non_neg_integer()
  # A retail category carries the parent retail sent (its top level under 26, Featured too).
  def wire_parent_id(%{wire_parent_id: parent}), do: parent
  def wire_parent_id(%{id: @featured_category}), do: 0
  def wire_parent_id(%{parent_id: 0}), do: root_category_id()
  def wire_parent_id(%{parent_id: parent}), do: parent

  @doc "The client's featured category (the store's home page grid): 76 (77 on a PTR client)."
  @spec featured_category_id() :: pos_integer()
  def featured_category_id, do: @featured_category

  @doc """
  The category tree, `[%{id, parent_id, name, description, index}]`.
  """
  @spec categories() :: [map()]
  def categories, do: get().categories

  @doc "One offer by id (the AccountItem id), or nil."
  @spec offer(integer()) :: offer() | nil
  def offer(id), do: Map.get(get().offers, id)

  @doc "Every offer, sorted by id."
  @spec offers() :: [offer()]
  def offers, do: get().offers |> Map.values() |> Enum.sort_by(& &1.id)

  @doc "The category ids a category contains (itself and its children), for browsing."
  @spec descendants(integer()) :: [integer()]
  def descendants(id), do: [id | for(c <- categories(), c.parent_id == id, do: c.id)]

  @doc "AccountItem ids that only a reward track or the daily login hands out."
  @spec reward_only() :: MapSet.t()
  def reward_only do
    tracks =
      for r <- Store.list(:reward_track_rewards),
          i <- 0..2,
          Map.get(r, :"rewardTrackRewardTypeEnum0#{i}", 0) == 1,
          id = Map.get(r, :"rewardChoiceId0#{i}", 0),
          id > 0,
          do: id

    daily = for r <- Store.list(:daily_login_rewards), do: r.rewardObjectValue
    MapSet.new(tracks ++ daily)
  end

  @doc """
  AccountItem ids the store sells, an offer that staff switched off too: retail's catalog, or the designed one
  when its file is missing. The setting that picks the designed one (`build/0`) is not followed: that one sells
  nearly every row, and a bought row is found in the buyer's account inventory
  (`BezgelorWorld.Account.Items.claimable_again?/2`).
  """
  @spec sold_account_items() :: MapSet.t()
  def sold_account_items do
    catalog = if data = retail_data(), do: build_retail(data), else: build_designed()
    for {_id, offer} <- catalog.offers, item <- offer.items, into: MapSet.new(), do: item.account_item_id
  end

  # -- building ------------------------------------------------------------------------

  @retail_file "store_catalog.json"
  # The currencies of retail's prices (AccountCurrencyType).
  @protobucks 11
  @omnibit_currency 6

  @doc false
  # The retail catalog (`priv/data/store_catalog.json`), unless `config :bezgelor_world,
  # :storefront_catalog, :designed` asks for the designed one (or the file is missing).
  @spec build() :: t()
  def build do
    with :retail <- Application.get_env(:bezgelor_world, :storefront_catalog, :retail),
         %{"groups" => [_ | _]} = data <- retail_data() do
      build_retail(data)
    else
      _ -> build_designed()
    end
  end

  defp retail_data do
    path = Path.join(:code.priv_dir(:bezgelor_data), "data/" <> @retail_file)

    with {:ok, body} <- File.read(path),
         {:ok, data} <- Jason.decode(body),
         do: data,
         else: (_ -> nil)
  end

  @doc """
  The catalog as retail sold it at the end: its categories (ids, parents, order, visibility), and
  one offer per retail offer with its group (`:group`: id, name, description, flags, preview, the
  categories it is listed in with its position) and its prices by currency (`:prices`, after any
  discount; `:discounts`, the retail discount of each). `premium_price` and `alternative_price`
  are the Protobucks and Omnibit prices (nil when it is not sold in that currency).
  """
  @spec build_retail(map()) :: t()
  def build_retail(%{"categories" => categories, "groups" => groups}) do
    categories =
      for c <- categories do
        %{
          id: c["id"],
          parent_id: c["parent"],
          wire_parent_id: c["parent"],
          name: c["name"],
          description: c["description"] || "",
          index: c["index"],
          visible: c["visible"] != false
        }
      end

    offers =
      for g <- groups, o <- g["offers"], into: %{} do
        group = %{
          id: g["id"],
          name: g["name"],
          description: g["description"] || "",
          display_flags: g["display_flags"] || 0,
          display_info_id: g["display_info"] || 0,
          categories: for([id, index] <- g["categories"], do: {id, index})
        }

        prices = Map.new(o["prices"], &{&1["currency"], &1["price"]})
        items = for [account_item, amount] <- o["items"], do: %{account_item_id: account_item, amount: amount}
        first = List.first(items) || %{account_item_id: 0}

        offer = %{
          id: o["id"],
          account_item_id: first.account_item_id,
          name: o["name"],
          description: o["description"] || "",
          variant_description: if(length(g["offers"]) > 1, do: o["description"] || "", else: ""),
          kind: retail_kind(items),
          category_id: group.categories |> List.first({0, 0}) |> elem(0),
          quality: nil,
          premium_price: price_or_nil(prices, @protobucks),
          alternative_price: price_or_nil(prices, @omnibit_currency),
          list_premium_price: o["list_premium"],
          prices: prices,
          discounts:
            for(p <- o["prices"], (p["discount_type"] || 0) != 0, into: %{}, do: {p["currency"], {p["discount_type"], p["discount"]}}),
          display_info_id: group.display_info_id,
          display_flags: o["display_flags"] || 0,
          items: items,
          group: group
        }

        {offer.id, offer}
      end

    by_category =
      offers
      |> Map.values()
      |> Enum.flat_map(fn o -> for {cat, index} <- o.group.categories, do: {cat, {index, o.id}} end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Map.new(fn {cat, list} -> {cat, list |> Enum.sort() |> Enum.map(&elem(&1, 1)) |> Enum.uniq()} end)

    %{categories: categories, offers: offers, by_category: by_category}
  end

  defp price_or_nil(prices, currency) do
    case Map.get(prices, currency) do
      price when is_number(price) and price >= 0 -> round(price)
      _ -> nil
    end
  end

  # What an offer sells, for the rules that ask (gifts: an entitlement or currency is not giftable).
  defp retail_kind([%{account_item_id: id}]) do
    case Store.get(:account_items, id) do
      {:ok, %{entitlementId: e}} when e not in [0, nil] -> :entitlement
      {:ok, %{accountCurrencyEnum: c}} when c not in [0, nil] -> :currency
      {:ok, %{item2Id: item_id}} when item_id not in [0, nil] -> item_kind(item_id)
      _ -> :misc
    end
  end

  defp retail_kind(_items), do: :bundle

  defp item_kind(item_id) do
    case Store.get(:items, item_id) do
      {:ok, item} -> @type_kinds |> Map.get(item.type_id, {:misc, 70}) |> elem(0)
      _ -> :misc
    end
  end

  @doc false
  @spec build_designed() :: t()
  def build_designed do
    reward_only = reward_only()
    display = display_infos()

    offers =
      Store.list(:account_items)
      |> Enum.sort_by(& &1.id)
      |> Enum.reject(&MapSet.member?(reward_only, &1.id))
      |> Enum.flat_map(fn entry ->
        case offer_for(entry, display) do
          nil -> []
          offer -> [beginner_basics(offer)]
        end
      end)
      |> Map.new(&{&1.id, &1})

    by_category =
      offers
      |> Map.values()
      |> Enum.group_by(& &1.category_id)
      |> Map.new(fn {cat, list} -> {cat, list |> Enum.sort_by(&{&1.name, &1.id}) |> Enum.map(& &1.id)} end)

    categories =
      @categories
      |> Enum.with_index(1)
      |> Enum.map(fn {{id, parent, name, description}, index} ->
        %{id: id, parent_id: parent, name: name, description: description, index: index}
      end)

    %{categories: categories, offers: offers, by_category: by_category}
  end

  # An offer for an AccountItem row, or nil when the store doesn't sell it.
  defp offer_for(%{instantEventEnum: instant}, _display) when instant not in [0, nil], do: nil

  defp offer_for(%{item2Id: item_id} = entry, display) when item_id not in [0, nil] do
    with {:ok, item} <- Store.get(:items, item_id),
         name when name != "" <- text(item.name_text_id),
         {kind, category} <- Map.get(@type_kinds, item.type_id, {:misc, 70}) do
      premium = Pricing.item(kind, item.quality_id)

      build_offer(entry, %{
        name: name,
        description: item |> Map.get(:tooltip_text_id) |> text() |> String.slice(0, 240),
        kind: kind,
        category_id: category,
        quality: item.quality_id,
        premium: premium,
        display_info_id: Map.get(display, name, 0)
      })
    else
      _ -> nil
    end
  end

  defp offer_for(%{entitlementId: ent_id} = entry, _display) when ent_id not in [0, nil] do
    with price when is_integer(price) <- Pricing.entitlement(ent_id, entry.entitlementCount),
         {:ok, ent} <- Store.get_entitlement(ent_id),
         name when name != "" <- text(Map.get(ent, :localizedTextIdName, 0)) do
      build_offer(entry, %{
        name: name,
        description: "",
        kind: :entitlement,
        category_id: 61,
        quality: nil,
        premium: price,
        display_info_id: 0
      })
    else
      _ -> nil
    end
  end

  defp offer_for(%{accountCurrencyEnum: currency, accountCurrencyAmount: amount} = entry, _display)
       when currency not in [0, nil] and amount > 0 do
    if currency in Pricing.sold_currencies() do
      with {:ok, type} <- Store.get_account_currency_type(currency),
           name when name != "" <- text(Map.get(type, :localizedTextId, 0)) do
        build_offer(entry, %{
          name: if(amount == 1, do: name, else: "#{amount} x #{name}"),
          description: "",
          kind: :currency,
          category_id: 62,
          quality: nil,
          premium: Pricing.currency_bundle(currency, amount),
          display_info_id: 0
        })
      else
        _ -> nil
      end
    end
  end

  defp offer_for(_entry, _display), do: nil

  # A Beginner Basics offer (`Pricing.beginner_basics/0`) moves to that category at its own price.
  defp beginner_basics(%{id: id} = offer) do
    case Map.fetch(Pricing.beginner_basics(), id) do
      {:ok, %{premium: premium, omnibits: omnibits}} ->
        %{offer | category_id: @beginner_basics, premium_price: premium, alternative_price: omnibits}

      :error ->
        offer
    end
  end

  @doc false
  # What an AccountItem row grants, in the words the catalog uses for it ("Common Dye Bag",
  # "30 x Service Token", an entitlement's name), or "" when the tables don't say.
  @spec grant_name(map()) :: String.t()
  def grant_name(%{item2Id: item_id}) when item_id not in [0, nil] do
    case Store.get(:items, item_id) do
      {:ok, item} -> text(item.name_text_id)
      _ -> ""
    end
  end

  def grant_name(%{entitlementId: ent_id} = entry) when ent_id not in [0, nil] do
    with {:ok, ent} <- Store.get_entitlement(ent_id),
         name when name != "" <- text(Map.get(ent, :localizedTextIdName, 0)) do
      counted(name, Map.get(entry, :entitlementCount, 1))
    else
      _ -> ""
    end
  end

  def grant_name(%{accountCurrencyEnum: currency, accountCurrencyAmount: amount})
      when currency not in [0, nil] and amount > 0 do
    with {:ok, type} <- Store.get_account_currency_type(currency),
         name when name != "" <- text(Map.get(type, :localizedTextId, 0)) do
      counted(name, amount)
    else
      _ -> ""
    end
  end

  def grant_name(_entry), do: ""

  defp counted(name, n) when n in [0, 1, nil], do: name
  defp counted(name, n), do: "#{n} x #{name}"

  defp build_offer(entry, attrs) do
    %{
      id: entry.id,
      account_item_id: entry.id,
      name: attrs.name,
      description: attrs.description,
      kind: attrs.kind,
      category_id: attrs.category_id,
      quality: attrs.quality,
      premium_price: attrs.premium,
      alternative_price: Pricing.alternative(attrs.premium),
      display_info_id: attrs.display_info_id,
      display_flags: 0,
      items: [%{account_item_id: entry.id, amount: 1}]
    }
  end

  # %{name => StoreDisplayInfo id} for the rows whose name text matches an item's name.
  defp display_infos do
    for info <- Store.list(:store_display_infos),
        name = text(info.localizedTextIdName),
        name != "",
        reduce: %{} do
      acc -> Map.put_new(acc, name, info.id)
    end
  end

  @doc false
  # A client text with its markup removed ("{p:Flasks of Riches}" plural forms, "$(item=..)").
  def text(id) when is_integer(id) and id > 0 do
    case BezgelorData.get_text(id) do
      {:ok, text} when is_binary(text) -> clean(text)
      _ -> ""
    end
  end

  def text(_), do: ""

  defp clean(text) do
    text
    |> String.replace(~r/\{[a-zA-Z]:[^}]*\}/, "")
    |> String.replace(~r/\$\([^)]*\)/, "")
    |> String.replace(~r/<[^>]*>/, "")
    |> String.trim()
  end
end
