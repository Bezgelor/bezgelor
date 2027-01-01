defmodule BezgelorWorld.Storefront do
  @moduledoc """
  The in-game store (the client's `Storefront` window, `StorefrontLib`).

  ## What the client does

  It asks for the catalog (`ClientStorefrontRequestCatalog`, at the character list and
  whenever the store opens) and gets `ServerStoreCategories`, `ServerStoreOffers` and
  `ServerStoreFinalise`. A purchase is `ClientStorefrontPurchaseAccount` (an item for the
  account, or a gift) or `ClientStorefrontPurchaseCharacter` (bound to one character);
  the store UI waits for `ServerStorePurchaseOfferResult` **and** a
  `ServerAccountCurrencyGrant` before it shows "purchase confirmed", so a successful
  purchase always sends the currency grant, even when it cost nothing. What is bought
  lands in the **account inventory**: the character *takes* it (`BezgelorWorld.Account.Items`),
  unless its AccountItem row grants an account currency: the client never shows such a row
  (`AccountItemLib.GetAccountItems` skips every row with a nonzero `accountCurrencyEnum`), so
  the purchase credits that currency itself instead of leaving a row no one can take.

  ## Rules (all designed; see `docs/research/2026-10-12-storefront.md`)

    * The mode (`BezgelorWorld.Storefront.Mode`, `config :bezgelor_world, :storefront_mode`):
      `:paid` charges the offer's price from the account's premium currency
      (`premium_currencies/0`) or Omnibits (`alternative_currency/0`); `:free` shows prices as
      0 and charges nothing. The free store hands out items; account currencies are not part
      of it.
    * The price the client sends must be the current price (a stale catalog is refused as
      InvalidPrice), for one or for the quantity it names; the price of one buys one.
    * A purchase is one Postgres transaction (`BezgelorDb.Storefront.purchase/2`): price,
      the currencies the bought account items grant, account items, Cosmic Reward Points,
      purchase row. Insufficient funds change nothing. The purchase history keeps every
      original AccountItem id of the offer, also those that became currency.
    * A purchase that no character of the receiving account could take any more is refused
      before anything is charged (`BezgelorWorld.Storefront.Limits`).
    * Every purchase earns the buyer Cosmic Reward Points: 2 per premium coin of the list
      price (a retail rule; `loyalty_per_premium/0`), also in free mode.
    * A **gift** (a recipient character name) puts the items in the recipient account's
      pending items, to be claimed, and credits the buyer nothing.
    * The name of another character of the buyer's own account is not a gift: the store's
      character picker sends it that way. The items are bound to that character and wait in
      the buyer's account inventory.
    * Staff can switch an offer off or change its prices and flags (the portal's store page,
      `BezgelorDb.Storefront.put_setting/3`).
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Characters, Storefront}
  alias BezgelorProtocol.Handler.CharacterListHandler
  alias BezgelorProtocol.Packets.World
  alias BezgelorWorld.Account.{Currencies, Delivery, Tier}
  alias BezgelorWorld.Rewards
  alias BezgelorWorld.Storefront.{Catalog, Featured, Limits, Mode}

  require Logger

  # AccountCurrencyType ids
  @omnibits 6
  @loyalty 8

  # StoreError values (ServerStoreError / ServerStorePurchaseOfferResult.reason)
  @err_invalid_offer 2
  @err_invalid_price 3
  @err_generic 4
  @err_ineligible_recipient 18

  # How many of an offer one purchase may buy.
  @max_quantity 10

  # The client's offer timer is (expiry - now) / 10,000 ms in 32 bits: 24.8 days is the most it holds.
  @max_offer_lifetime_days 24

  @type ctx :: %{
          required(:account_id) => integer(),
          optional(:character_id) => integer() | nil,
          optional(any()) => any()
        }

  # -- configuration ---------------------------------------------------------------------

  @doc "Premium currencies the store prices in (AccountCurrencyType ids: Protobucks 11, NCoin 7)."
  @spec premium_currencies() :: [integer()]
  def premium_currencies,
    do: Application.get_env(:bezgelor_world, :storefront_premium_currencies, [11, 7])

  @doc "The alternative currency: Omnibits."
  def alternative_currency, do: @omnibits

  @doc "Cosmic Reward Points per premium coin of list price spent (retail: 2 per NCoin)."
  def loyalty_per_premium,
    do: Application.get_env(:bezgelor_world, :storefront_loyalty_per_premium, 2)

  # -- the catalog -------------------------------------------------------------------------

  @doc """
  The catalog with staff changes applied: `%{categories, offers}`, offers sorted by id,
  each with `:active` and its current list prices.
  """
  @spec catalog(map()) :: %{categories: [map()], offers: [map()]}
  def catalog(settings \\ nil) do
    settings = settings || Storefront.settings()

    offers =
      for offer <- Catalog.offers() do
        apply_setting(offer, Map.get(settings, offer.id))
      end

    %{categories: Catalog.categories(), offers: offers}
  end

  @doc "One offer with staff changes applied, or nil."
  @spec offer(integer()) :: map() | nil
  def offer(id) do
    case Catalog.offer(id) do
      nil -> nil
      offer -> apply_setting(offer, Storefront.setting(id))
    end
  end

  defp apply_setting(offer, nil), do: Map.put(offer, :active, true)

  defp apply_setting(offer, setting) do
    offer
    |> Map.put(:active, setting.active != false)
    |> put_if(:premium_price, setting.premium_price)
    |> put_if(:alternative_price, setting.alternative_price)
    |> put_if(:display_flags, setting.display_flags)
  end

  defp put_if(map, _key, nil), do: map
  defp put_if(map, key, value), do: Map.put(map, key, value)

  @doc """
  The price of an offer in a currency under the current mode: `{:ok, price}` or `:error`
  when the offer isn't priced in that currency. 0 in `:free` mode.
  """
  @spec price(map(), integer()) :: {:ok, non_neg_integer()} | :error
  def price(offer, currency_id) do
    case list_price(offer, currency_id) do
      {:ok, price} -> {:ok, shown(price)}
      :error -> :error
    end
  end

  defp shown(price), do: if(Mode.free?(), do: 0, else: price)

  # -- packets -----------------------------------------------------------------------------

  @doc """
  The packets of a catalog request: categories, the offers (in packets of at most 20 groups),
  finalise. Only active offers are sent; a category that has no active offer in it or its
  children isn't visible.
  """
  @spec catalog_packets() :: [struct()]
  def catalog_packets do
    %{categories: categories, offers: offers} = catalog()
    # Retail offers come in retail's groups, each listed where retail listed it (Featured too);
    # designed ones (a catalog built without the retail data) one per group.
    {retail, active} =
      offers |> Enum.filter(& &1.active) |> Enum.split_with(&Map.has_key?(&1, :group))

    # The Featured Items page: its offers also name the featured category (the client attaches a
    # group to a category only when that category is in the categories message).
    featured = if retail == [], do: Featured.select(active), else: []
    featured_index = featured |> Enum.with_index(1) |> Map.new(fn {o, i} -> {o.id, i} end)

    used =
      if featured == [],
        do: MapSet.new(active, & &1.category_id),
        else: MapSet.new([Catalog.featured_category_id() | Enum.map(active, & &1.category_id)])

    used =
      Enum.reduce(retail, used, fn o, acc ->
        Enum.reduce(o.group.categories, acc, &MapSet.put(&2, elem(&1, 0)))
      end)

    visible_parents =
      for c <- categories, c.parent_id != 0, c.id in used, into: MapSet.new(), do: c.parent_id

    categories_packet =
      %World.ServerStoreCategories{
        categories:
          for c <- categories do
            %{
              name: c.name,
              description: c.description,
              category_id: c.id,
              parent_category_id: Catalog.wire_parent_id(c),
              index: c.index,
              visible: Map.get(c, :visible, true) and (c.id in used or c.id in visible_parents)
            }
          end,
        real_currency: 0,
        currency_packages: []
      }

    index = category_indexes(active)
    expires_at = offer_expiry()

    groups =
      for offer <- active do
        %{
          id: offer.id,
          name: offer.name,
          description: offer.description,
          display_flags: offer.display_flags,
          display_info_override: offer.display_info_id,
          offers: [wire_offer(offer, expires_at)],
          categories:
            [{offer.category_id, Map.fetch!(index, offer.id)}] ++
              case Map.fetch(featured_index, offer.id) do
                {:ok, position} -> [{Catalog.featured_category_id(), position}]
                :error -> []
              end
        }
      end

    retail_groups =
      retail
      |> Enum.group_by(& &1.group.id)
      |> Enum.sort()
      |> Enum.map(fn {_id, [%{group: g} | _] = list} ->
        %{
          id: g.id,
          name: g.name,
          description: g.description,
          display_flags: g.display_flags,
          display_info_override: g.display_info_id,
          offers: for(o <- Enum.sort_by(list, & &1.id), do: wire_offer(o, expires_at)),
          categories: g.categories
        }
      end)

    groups = retail_groups ++ groups

    # Many packets, not one: the client drops a message over its size limit (see
    # `World.ServerStoreOffers.split/1`), and the whole list is 560 KB.
    [categories_packet | World.ServerStoreOffers.split(groups)] ++ [%World.ServerStoreFinalise{}]
  end

  @doc """
  What a catalog costs on the wire: `%{packets, offer_packets, groups, bytes, largest}` (payload
  bytes without the 16-bit opcode and the encryption envelope). Logged when a catalog is sent, to
  compare with what the client reports (it drops a message over 131,070 bytes without a word).
  """
  @spec catalog_stats([struct()]) :: map()
  def catalog_stats(packets) do
    sizes =
      for %module{} = packet <- packets do
        {:ok, writer} = module.write(packet, BezgelorProtocol.PacketWriter.new())
        byte_size(BezgelorProtocol.PacketWriter.to_binary(writer))
      end

    offer_packets = for %World.ServerStoreOffers{} = p <- packets, do: p

    %{
      packets: length(packets),
      offer_packets: length(offer_packets),
      groups: offer_packets |> Enum.map(&length(&1.offer_groups)) |> Enum.sum(),
      bytes: Enum.sum(sizes),
      largest: Enum.max(sizes, fn -> 0 end)
    }
  end

  # 1-based position of each offer in its category (sorted by name).
  defp category_indexes(offers) do
    offers
    |> Enum.group_by(& &1.category_id)
    |> Enum.flat_map(fn {_cat, list} ->
      list
      |> Enum.sort_by(&{&1.name, &1.id})
      |> Enum.with_index(1)
      |> Enum.map(fn {o, i} -> {o.id, i} end)
    end)
    |> Map.new()
  end

  @doc """
  The FILETIME the client treats as the end of this catalog's offers (see
  `World.ServerStoreOffers`: after the finalise the client erases every offer whose time is not
  in the future, so 0 empties the store). `config :bezgelor_world, :storefront_offer_lifetime_days`
  (env `STOREFRONT_OFFER_LIFETIME_DAYS`) sets the lifetime: the default is
  `World.ServerStoreOffers.default_lifetime_days/0`; it is cut to 24 days, the longest the client's
  32-bit timer holds; **0 sends 0, the old behaviour**, to reproduce an empty store.
  """
  @spec offer_expiry(DateTime.t()) :: non_neg_integer()
  def offer_expiry(now \\ DateTime.utc_now()) do
    days =
      Application.get_env(
        :bezgelor_world,
        :storefront_offer_lifetime_days,
        World.ServerStoreOffers.default_lifetime_days()
      )

    cond do
      days <= 0 ->
        0

      days > @max_offer_lifetime_days ->
        World.ServerStoreOffers.filetime_in_days(@max_offer_lifetime_days, now)

      true ->
        World.ServerStoreOffers.filetime_in_days(days, now)
    end
  end

  @doc "`offer_expiry/0` for a log line: an ISO time, or `never (0: the client empties the store)`."
  @spec offer_expiry_label() :: String.t()
  def offer_expiry_label do
    case offer_expiry() do
      0 ->
        "at FILETIME 0 (the client empties the store)"

      ft ->
        (div(ft, 10_000_000) - 11_644_473_600) |> DateTime.from_unix!() |> DateTime.to_iso8601()
    end
  end

  defp wire_offer(offer, expires_at) do
    premium = shown(offer.premium_price || 0)
    alternative = shown(offer.alternative_price || 0)
    discounts = Map.get(offer, :discounts, %{})

    # Only the currencies the offer is sold in (a retail offer may lack Omnibits or Protobucks),
    # with retail's discount: the price is the one paid, the discount what the store shows off.
    currency_data =
      for(c <- premium_currencies(), is_integer(offer.premium_price), do: {c, premium}) ++
        if(is_integer(offer.alternative_price), do: [{@omnibits, alternative}], else: [])

    currency_data =
      for {c, price} <- currency_data do
        {type, value} = Map.get(discounts, if(c == @omnibits, do: c, else: 11), {0, 0.0})

        %{
          currency_id: c,
          price: price / 1,
          discount_type: type,
          discount_value: value / 1,
          ends_at: expires_at
        }
      end

    %{
      id: offer.id,
      name: offer.name,
      # The group carries the description; repeating it here would add a third to the packet.
      # Each offer of a retail group of several repeats it: the purchase window shows this one.
      description: Map.get(offer, :variant_description, ""),
      price_premium: (Map.get(offer, :list_premium_price) || premium) / 1,
      price_alternative: alternative / 1,
      display_flags: offer.display_flags,
      expires_at: expires_at,
      currency_data: currency_data,
      items: offer.items
    }
  end

  @doc "ServerStorePurchaseHistory for an account."
  @spec history_packet(integer()) :: struct()
  def history_packet(account_id) do
    purchases =
      for p <- Storefront.purchases(account_id, limit: 100) do
        %{
          purchase_id: p.id,
          offer_id: p.offer_id,
          currency_id: p.currency_id,
          price: p.price,
          name: p.offer_name,
          timestamp:
            DateTime.to_unix(
              DateTime.from_naive!(NaiveDateTime.truncate(p.inserted_at, :second), "Etc/UTC")
            ),
          quantity: p.quantity
        }
      end

    %World.ServerStorePurchaseHistory{purchases: purchases}
  end

  # -- purchasing ---------------------------------------------------------------------------

  @doc """
  Buy an offer for the player described by `ctx` (`account_id`, `character_id`) from a
  storefront purchase request (`BezgelorProtocol.Packets.World.ClientStorefront` map).

  Returns `{packets, effects}` for the buyer's client: on success the new account items,
  the currency grants and a successful result; on a refusal only a failed result. Packets
  for a gift recipient who is online are pushed to them directly.
  """
  @spec purchase(ctx(), map()) :: {[struct()], [atom()]}
  def purchase(ctx, request) do
    with {:ok, offer} <- fetch_offer(request),
         :ok <- check_mode(offer),
         {:ok, quantity} <- quantity(request),
         {:ok, currency, unit_price, quantity} <- check_price(offer, request, quantity),
         {:ok, request, gift} <- recipient(ctx, offer, request),
         {:ok, bound} <- bound_character(ctx, request, gift) do
      run_purchase(ctx, request, offer, quantity, currency, unit_price, gift, bound)
    else
      {:error, {reason, detail}} -> refuse(ctx, request, reason, detail)
      {:error, reason} -> refuse(ctx, request, reason)
    end
  end

  defp fetch_offer(request) do
    case offer(request.offer_id) do
      %{active: true} = offer -> {:ok, offer}
      _ -> {:error, :invalid_offer}
    end
  end

  # The free store hands out items; account currencies are not part of it.
  defp check_mode(offer) do
    if Mode.free?() and grants_currency?(offer),
      do: {:error, {:generic, "the free store does not hand out account currencies"}},
      else: :ok
  end

  defp grants_currency?(offer) do
    Enum.any?(offer.items, &(currency_component(&1.account_item_id) != {:ok, nil}))
  end

  defp quantity(%{quantity: q}) when q in 1..@max_quantity, do: {:ok, q}

  # The client's purchase body carries a quantity for every offer, but only a stack offer means it: for a
  # single item (a title) it sends 0 or an unrelated number (76 for Title: Smart Shopper, vm1 2026-11-30,
  # bez-y95j), and such an offer is bought once.
  defp quantity(_request), do: {:ok, 1}

  # The client may pay in either of an offer's currencies; its price must be the current one. The
  # price it sends is the one it showed the player, so it says how many are bought: the total for
  # the quantity buys the quantity, the price of one buys one.
  defp check_price(offer, request, quantity) do
    case price(offer, request.currency_id) do
      {:ok, unit} ->
        sent = request.price

        cond do
          sent_matches?(sent, unit * quantity) ->
            {:ok, request.currency_id, unit, quantity}

          sent_matches?(sent, unit) ->
            {:ok, request.currency_id, unit, 1}

          true ->
            {:error,
             {:invalid_price,
              "the client sent #{sent} for currency #{request.currency_id}, the price is #{unit} (x#{quantity})"}}
        end

      :error ->
        {:error, {:invalid_price, "the offer has no price in currency #{request.currency_id}"}}
    end
  end

  # The client saw the price as a float32 (`ServerStoreOffers`) and sends one back, so a large
  # price (above 2^24) is compared as the float32 it became.
  defp sent_matches?(sent, expected),
    do: abs(sent - expected) < 0.5 or abs(sent - float32(expected)) < 0.5

  defp float32(n) do
    <<f::float-32>> = <<n / 1::float-32>>
    f
  end

  # A gift names a character of another account. A name of the buyer's own account comes from
  # the store's character picker: a purchase bound to that character, as if the message had
  # named it by its identity (`bound_character/3`).
  defp recipient(ctx, offer, request) do
    name = request |> Map.get(:gift_name, "") |> String.trim()
    character = if name != "", do: Characters.get_character_by_name(name)

    cond do
      name == "" ->
        {:ok, request, nil}

      character != nil and character.account_id == ctx.account_id ->
        {:ok, Map.put(request, :character_id, character.id), nil}

      # Entitlements and currency are not giftable.
      offer.kind in [:entitlement, :currency] ->
        {:error, {:generic, "a #{offer.kind} offer cannot be a gift (to #{inspect(name)})"}}

      character != nil ->
        {:ok, request,
         %{
           account_id: character.account_id,
           character_id: character.id,
           name: character.name
         }}

      true ->
        {:error, :ineligible_recipient}
    end
  end

  # `ClientStorefrontPurchaseCharacter`: the item is bound to one of the buyer's characters. The
  # identity the client names is the character's id, or its unit id in the world
  # (`BezgelorCore.EntityId.player/1`); one that is neither of this account's
  # characters is the character in play when there is one (a buyer cannot bind to anyone else's,
  # and the purchase is the buyer's own), else it is refused with the id in the log.
  defp bound_character(_ctx, _request, gift) when not is_nil(gift), do: {:ok, nil}

  defp bound_character(ctx, %{character_id: character_id}, _gift)
       when character_id not in [0, nil] do
    candidates =
      Enum.uniq([character_id, unit_id_character(character_id)]) |> Enum.reject(&is_nil/1)

    case Enum.find_value(candidates, fn id ->
           case Characters.get_character(ctx.account_id, id) do
             %{id: found} -> found
             _ -> nil
           end
         end) do
      nil -> bound_in_play(ctx, character_id)
      id -> {:ok, id}
    end
  end

  defp bound_character(_ctx, _request, _gift), do: {:ok, nil}

  defp unit_id_character(id) do
    BezgelorCore.EntityId.character_id(id)
  end

  defp bound_in_play(%{character_id: in_play} = ctx, named) when is_integer(in_play) do
    case Characters.get_character(ctx.account_id, in_play) do
      %{id: id} ->
        Logger.info(
          "[Store] the purchase names character #{named}, which is none of account #{ctx.account_id}'s; bound to the character in play, #{id}"
        )

        {:ok, id}

      _ ->
        {:error,
         {:generic,
          "character #{named} is none of account #{ctx.account_id}'s, and the character in play is not either"}}
    end
  end

  defp bound_in_play(ctx, named),
    do:
      {:error,
       {:generic,
        "character #{named} is none of account #{ctx.account_id}'s, and none is in play"}}

  defp run_purchase(ctx, request, offer, quantity, currency, unit_price, gift, bound) do
    mode = Mode.current()
    {:ok, list_unit} = list_price(offer, currency)
    price = unit_price * quantity
    list_price = list_unit * quantity
    loyalty = loyalty_points(offer, quantity)

    history_ids = expanded_item_ids(offer, quantity)

    case components(offer, quantity, gift) do
      {:ok, item_ids, currency_grants} ->
        params = %{
          offer_id: offer.id,
          offer_name: offer.name,
          category_id: request.category_id,
          quantity: quantity,
          currency_id: currency,
          price: price,
          list_price: list_price,
          mode: mode,
          account_item_ids: item_ids,
          history_account_item_ids: history_ids,
          limits: Limits.of(history_ids, tier_entitlements(gift, ctx)),
          currency_grants: currency_grants,
          character_id: ctx[:character_id],
          bound_character_id: bound,
          gift_to_account_id: gift && gift.account_id,
          gift_to_character: gift && gift.name,
          loyalty_points: loyalty,
          actor: "player #{ctx[:character_id] || ctx.account_id}"
        }

        complete_purchase(ctx, request, offer, params, gift)

      {:error, detail} ->
        refuse(ctx, request, :generic, detail)
    end
  end

  # What the tier of the account that receives the purchase gives it.
  defp tier_entitlements(gift, ctx) do
    receiver = if gift, do: gift.account_id, else: ctx.account_id
    CharacterListHandler.tier_entitlements(Tier.of(receiver) > 0)
  end

  defp complete_purchase(ctx, request, offer, params, gift) do
    case Storefront.purchase(ctx.account_id, params) do
      {:ok, result} ->
        success(ctx, offer, params, result, gift)

      {:error, :insufficient_funds} ->
        refuse(ctx, request, :insufficient_funds)

      {:error, :limit_reached} when gift != nil ->
        refuse(ctx, request, :ineligible_recipient, "the recipient's account has no room for it")

      {:error, :limit_reached} ->
        refuse(ctx, request, :limit_reached)

      {:error, reason} ->
        Logger.error("[Store] purchase of offer #{offer.id} failed: #{inspect(reason)}",
          account_id: ctx.account_id
        )

        refuse(ctx, request, :generic, "the purchase failed: #{inspect(reason)}")
    end
  end

  # What a purchase of the offer delivers, from the validated AccountItem rows of its components:
  # the account inventory rows the buyer will take (`:ok, ids, grants`), and the account currency
  # those rows grant themselves. A row that names a currency is never added to the account
  # inventory: the client skips such a row (`AccountItemLib.GetAccountItems`) and nothing would
  # ever take it, so the purchase credits the currency instead, in its own transaction step.
  # A gift credits the buyer nothing: everything the offer grants waits in the recipient's
  # pending items, as before.
  defp components(offer, quantity, gift) do
    ids = account_item_ids(offer)

    if gift do
      {:ok, ids, []}
    else
      Enum.reduce_while(ids, {:ok, [], %{}}, fn id, {:ok, item_ids, grants} ->
        case currency_component(id) do
          {:ok, nil} ->
            {:cont, {:ok, [id | item_ids], grants}}

          {:ok, {currency, amount}} ->
            grants = Map.update(grants, currency, amount, &(&1 + amount))
            {:cont, {:ok, item_ids, grants}}

          {:error, detail} ->
            {:halt, {:error, detail}}
        end
      end)
      |> case do
        {:ok, item_ids, grants} ->
          {:ok, Enum.reverse(item_ids),
           grants
           |> Enum.sort()
           |> Enum.map(fn {currency, amount} ->
             %{currency_id: currency, amount: amount * quantity}
           end)}

        {:error, detail} ->
          {:error, detail}
      end
    end
  end

  @doc """
  The account currency one AccountItem row grants: `{:ok, {currency_id, amount}}` for a row that
  is **pure currency**, `{:ok, nil}` for a row that is an ordinary item, and `{:error, detail}`
  for a row whose currency grant the purchase cannot honour (an unknown currency, a non-positive
  amount, or a row that would both credit a currency and add an item, entitlement or unlock set:
  one delivery path, not two).

  This is the one definition the store and the login's inventory conversion share: the client
  never shows such a row in the account inventory (`AccountItemLib.GetAccountItems` skips every
  row with a nonzero `accountCurrencyEnum`), so a row that is pure currency has to become the
  currency itself, by whichever path delivered it.
  """
  @spec currency_component(integer()) ::
          {:ok, {integer(), pos_integer()} | nil} | {:error, String.t()}
  def currency_component(id) do
    case Store.get_account_item(id) do
      {:ok, entry} -> currency_component(id, entry)
      # No data row: delivered as an account inventory row, as any other.
      :error -> {:ok, nil}
    end
  end

  @doc false
  @spec currency_component(integer(), map()) ::
          {:ok, {integer(), pos_integer()} | nil} | {:error, String.t()}
  def currency_component(id, entry) do
    currency = Map.get(entry, :accountCurrencyEnum) || 0
    amount = Map.get(entry, :accountCurrencyAmount) || 0

    cond do
      currency == 0 and amount == 0 ->
        {:ok, nil}

      currency == 0 ->
        {:error, "account item #{id} names an amount of no currency (#{inspect(amount)})"}

      not is_integer(currency) or not Currencies.valid?(currency) ->
        {:error, "account item #{id} names an unknown currency (#{inspect(currency)})"}

      not is_integer(amount) or amount <= 0 ->
        {:error, "account item #{id} names an invalid amount (#{inspect(amount)})"}

      also_grants_a_row?(entry) ->
        {:error,
         "account item #{id} both credits currency #{currency} and grants a row; the purchase cannot deliver it once"}

      true ->
        {:ok, {currency, amount}}
    end
  end

  @doc """
  The account currency of the account inventory or pending rows given, by AccountItem id:
  `%{account_item_id => %{currency_id, amount}}`, only for the ids that are pure currency.

  The AccountItem table's row alone decides, by the shared `currency_component/1`: whether an offer
  sells the item, or ever did, does not matter. A row that also grants an item, an entitlement or an
  unlock set is left out, and so is a row the client gates behind a prerequisite (delivering it here
  would bypass the gate).
  """
  @spec currency_components([map()]) :: %{
          integer() => %{currency_id: integer(), amount: pos_integer()}
        }
  def currency_components(rows) do
    rows
    |> Enum.map(& &1.account_item_id)
    |> Enum.uniq()
    |> Enum.reduce(%{}, &put_component/2)
  end

  defp put_component(id, acc) do
    with {:ok, entry} <- Store.get_account_item(id),
         {:ok, {currency, amount}} <- currency_component(id, entry),
         false <- prerequisite_gated?(entry) do
      Map.put(acc, id, %{currency_id: currency, amount: amount})
    else
      _ordinary_ambiguous_or_gated -> acc
    end
  end

  defp prerequisite_gated?(entry), do: (Map.get(entry, :prerequisiteId) || 0) != 0

  defp also_grants_a_row?(entry) do
    Enum.any?([:item2Id, :entitlementId, :genericUnlockSetId, :instantEventEnum], fn field ->
      (Map.get(entry, field) || 0) != 0
    end)
  end

  # The account items one unit of an offer grants: each `{account_item_id, amount}` of the offer
  # is `amount` rows of that AccountItem ("Lockbox Key x3" is [[248, 3]]: three keys; a pack of
  # flasks, five). What an AccountItem row itself grants when taken (30 service tokens, say) is
  # in the client's table and stays one row.
  defp account_item_ids(offer) do
    Enum.flat_map(offer.items, fn item ->
      List.duplicate(item.account_item_id, max(Map.get(item, :amount, 1), 1))
    end)
  end

  # The same ids for a whole purchase: every row of `quantity` units, in the offer's order. This
  # is what the purchase history keeps, whichever of them became a balance instead of a row.
  defp expanded_item_ids(offer, quantity) do
    ids = account_item_ids(offer)
    Enum.flat_map(1..quantity//1, fn _ -> ids end)
  end

  # The list price in the currency, ignoring the mode (what a free purchase would have cost).
  # A retail offer is sold only in the currencies it has a price in (nil: not in that one).
  defp list_price(offer, currency) do
    price =
      cond do
        currency in premium_currencies() -> offer.premium_price
        currency == @omnibits -> offer.alternative_price
        true -> nil
      end

    if is_integer(price), do: {:ok, price}, else: :error
  end

  # 2 points per premium coin of list price; Omnibit purchases count their premium price too.
  defp loyalty_points(offer, quantity),
    do: (offer.premium_price || 0) * quantity * loyalty_per_premium()

  defp success(ctx, offer, params, result, gift) do
    Logger.info(
      "[Store] #{ctx.account_id} bought #{params.quantity}x #{offer.name} (#{offer.id}) for #{params.price} of currency #{params.currency_id} (#{params.mode})",
      account_id: ctx.account_id,
      character_id: ctx[:character_id]
    )

    :telemetry.execute(
      [:bezgelor, :store, :purchased],
      %{price: params.price, quantity: params.quantity},
      %{
        offer_id: offer.id,
        currency_id: params.currency_id,
        mode: params.mode,
        gift: gift != nil
      }
    )

    Bezgelor.Events.emit(:store_purchased, %{
      account_id: ctx.account_id,
      character_id: ctx[:character_id],
      offer_id: offer.id,
      offer_name: offer.name,
      kind: offer.kind,
      category_id: params.category_id,
      quantity: params.quantity,
      currency_id: params.currency_id,
      price: params.price,
      list_price: params.list_price,
      mode: params.mode,
      gift: gift != nil,
      gift_account_id: gift && gift.account_id
    })

    if params.price > 0,
      do:
        BezgelorWorld.EconomyEvents.account_currency(
          ctx.account_id,
          params.currency_id,
          -params.price,
          result.balance,
          :store
        )

    # The currencies the bought account items grant themselves (a service-token pack's tokens):
    # their own credits, apart from the price.
    for grant <- result.currency_grants do
      BezgelorWorld.EconomyEvents.account_currency(
        ctx.account_id,
        grant.currency_id,
        grant.amount,
        grant.balance,
        :store
      )
    end

    # No points (a price of 0 set by staff): no balance came back, nothing changed.
    rewards =
      case result.loyalty_balance do
        nil ->
          []

        balance ->
          BezgelorWorld.EconomyEvents.account_currency(
            ctx.account_id,
            @loyalty,
            params.loyalty_points,
            balance,
            :store
          )

          Rewards.Tracks.loyalty_changed(
            ctx.account_id,
            balance - params.loyalty_points,
            balance,
            ctx
          )
      end

    if gift, do: notify_recipient(gift, offer, result.pending)

    packets =
      Enum.map(result.items, &%World.ServerAccountItemAdd{item: wire_item(&1)}) ++
        account_list(result.items, ctx) ++
        committed_grants(params, result) ++
        rewards ++
        [%World.ServerStorePurchaseOfferResult{success: true, reason: 0}] ++
        claim_hint(result.items, ctx, params.bound_character_id)

    {packets, []}
  end

  # One grant per currency the purchase changed, each the committed balance after the whole
  # transaction (not a value read inside it), the price first: the client waits for the price
  # grant before "purchase confirmed". A currency that is both the price and something else (a
  # pack paid in the tokens it grants, an offer's currency credited by a component) is sent
  # once, with its final balance. A component that became currency has no inventory row, so it
  # adds no item packet.
  defp committed_grants(params, result) do
    grants = Map.get(result, :currency_grants, [])
    loyalty? = params.loyalty_points not in [nil, 0] and result.loyalty_balance != nil
    components = Enum.map(grants, & &1.currency_id)

    currencies =
      Enum.uniq([params.currency_id] ++ components ++ if(loyalty?, do: [@loyalty], else: []))

    for currency <- currencies,
        do: grant(currency, Map.fetch!(result.final_balances, currency))
  end

  defp grant(currency_id, amount),
    do: %World.ServerAccountCurrencyGrant{type: currency_id, new_amount: amount}

  # What is bought waits in the Account Inventory until the character takes it there
  # (`Account.Items.take/2`): a quest that asks for a store item, such as Learning to Shop with
  # the Smart Shopper title, completes only then, and the store window does not say so. One
  # System line per purchase that put items in the buyer's own Account Inventory, to the
  # buyer's connection only (it is in the reply); none for a gift, which goes to the
  # recipient's pending items, and none at the character list, where chat is not shown.
  # The window and button names are the client's own (`InterfaceMenu_AccountInventory`, the
  # Store's button and the Interface menu entry; `AccountInventory_BindToCharacter`, the take
  # button); English like the server's other System lines.
  @claim_hint "Your purchase is waiting in your Account Inventory and must be claimed there: " <>
                "click Account Inventory in the Store, select the item and click Bind to Character."

  @doc false
  def claim_hint_text, do: @claim_hint

  @doc false
  def claim_hint_text(name) do
    "Your purchase for #{name} is waiting in the Account Inventory: play #{name}, click " <>
      "Account Inventory in the Store, select the item and click Bind to Character."
  end

  defp claim_hint([_ | _], %{character_id: cid} = ctx, bound) when is_integer(cid),
    do: [World.Chat.ServerChat.system(claim_text(ctx, bound))]

  defp claim_hint(_items, _ctx, _bound), do: []

  # Bought for another character of the account: only that one can take it.
  defp claim_text(%{character_id: cid} = ctx, bound) when is_integer(bound) and bound != cid do
    case Characters.get_character(ctx.account_id, bound) do
      %{name: name} -> claim_hint_text(name)
      _ -> @claim_hint
    end
  end

  defp claim_text(_ctx, _bound), do: @claim_hint

  # After a purchase that put items into the account inventory, the whole list follows the adds:
  # the client's Account Inventory then holds the same rows the server does even if it ignored
  # an add (the list replaces the client's copy; the adds alone never made one show up on vm1).
  defp account_list([], _ctx), do: []
  defp account_list(_items, ctx), do: [BezgelorWorld.Account.Items.list_packet(ctx.account_id)]

  defp notify_recipient(gift, offer, pending) do
    Logger.info("[Store] gift of #{offer.name} for account #{gift.account_id}",
      account_id: gift.account_id
    )

    packets =
      Enum.map(pending, fn row ->
        %World.ServerPendingAccountItemAdd{
          item: %{
            transaction_id: row.transaction_id,
            account_item_id: row.account_item_id,
            group_id: row.group_id,
            giftable: row.giftable
          }
        }
      end)

    Delivery.push_to_account(gift.account_id, packets)
  end

  defp wire_item(row), do: BezgelorWorld.Account.Items.wire_item(row)

  @reasons %{
    invalid_offer: @err_invalid_offer,
    invalid_price: @err_invalid_price,
    insufficient_funds: @err_invalid_price,
    generic: @err_generic,
    # The client has no store error of its own for this.
    limit_reached: @err_generic,
    ineligible_recipient: @err_ineligible_recipient
  }

  defp refuse(ctx, request, reason, detail \\ nil) do
    Logger.warning(
      "[Store] purchase of offer #{request.offer_id} refused: #{reason}" <>
        if(detail,
          do:
            " (#{detail}; request #{inspect(Map.take(request, [:currency_id, :price, :category_id, :quantity, :character_id, :gift_name]))})",
          else: ""
        ),
      account_id: ctx.account_id,
      character_id: ctx[:character_id]
    )

    :telemetry.execute([:bezgelor, :store, :purchase_refused], %{count: 1}, %{reason: reason})

    Bezgelor.Events.emit(:store_purchase_refused, %{
      account_id: ctx.account_id,
      character_id: ctx[:character_id],
      offer_id: request.offer_id,
      reason: reason
    })

    # The store UI rejects at once on a failed result; no wallet update is needed.
    {[
       %World.ServerStorePurchaseOfferResult{success: false, reason: Map.fetch!(@reasons, reason)}
     ], []}
  end

  @doc "The wallet's balance of the premium currencies and Omnibits: `%{currency_id => amount}`."
  @spec wallet(integer()) :: %{integer() => non_neg_integer()}
  def wallet(account_id) do
    balances = Currencies.balances(account_id)
    for id <- [@omnibits | premium_currencies()], into: %{}, do: {id, Map.get(balances, id, 0)}
  end

  @doc "Number of active offers, for logs and the portal."
  @spec active_count() :: non_neg_integer()
  def active_count, do: catalog().offers |> Enum.count(& &1.active)

  @doc false
  def known_currency?(id), do: Store.get_account_currency_type(id) != :error
end
