defmodule BezgelorWorld.ModuleApi do
  @moduledoc """
  What a server module may do (design 3.7), carried out here so `bezgelor_module_api` depends on nothing of the
  game. Registered as the backend of `Bezgelor.Module.Api` when the world starts.

  A module's characters are on accounts of kind `module`, made on first use and never logged in. Market calls are
  the `BezgelorDb.Marketplace` transactions a player's request is, with a module character as the actor, so
  fees, mail, expiry, the `market.*` events and the admin pages work unchanged. What a module puts into the
  economy is counted against its daily caps (`BezgelorDb.Modules.mint/5`) and emitted with `source: :module` and
  `module: id`.

  Not done here, and why: the market's access rules for players (an entitlement, an open broker window) and a
  player's order and listing limits do not apply to a module character; the daily mint caps bound what it can do.
  """

  @behaviour Bezgelor.Module.Api.Backend

  alias BezgelorCore.Zone
  alias BezgelorDb.{Mail, Marketplace, Modules}
  alias BezgelorWorld.EconomyEvents
  alias BezgelorWorld.Marketplace, as: Market
  alias BezgelorWorld.Marketplace.Rules

  @credits 1
  # Exile Human, the one race and faction pair every realm has; a module character never plays.
  @race 1
  @faction 167
  @max_order 200

  @doc "Register as the backend of `Bezgelor.Module.Api`."
  @spec register() :: :ok
  def register, do: Bezgelor.Module.Api.put_backend(__MODULE__)

  @impl true
  def character(%{module: module}, name) when is_binary(name) do
    start = Zone.veteran_start(@faction, @race)

    attrs = %{
      sex: 0,
      race: @race,
      class: 1,
      faction_id: @faction,
      world_id: start.world_id,
      world_zone_id: start.zone_id,
      location_x: elem(start.position, 0),
      location_y: elem(start.position, 1),
      location_z: elem(start.position, 2)
    }

    case Modules.character(id(module), BezgelorCore.Realm.id(), name, attrs) do
      {:ok, %{character_id: character_id}} -> {:ok, %{id: character_id, name: name}}
      {:error, reason} -> {:error, reason}
    end
  end

  @impl true
  def mint(:credits, %{character_id: character_id, amount: amount}, %{module: module} = ctx)
      when is_integer(character_id) and is_integer(amount) and amount > 0 do
    with :ok <- Modules.mint(id(module), "credits", amount, cap(ctx, :mint_credits_per_day)),
         {:ok, balance} <- Mail.adjust_credits(character_id, amount) do
      EconomyEvents.currency(character_id, @credits, amount, balance, :module, %{
        module: id(module)
      })

      :ok
    end
  end

  def mint(_kind, _spec, _ctx), do: {:error, :bad_request}

  @impl true
  def mail_reward(%{module: module}, character_id, %{key: key, subject: subject} = reward)
      when is_integer(character_id) and is_binary(key) and is_binary(subject) do
    items = Map.get(reward, :items, [])
    credits = Map.get(reward, :credits, 0)

    cond do
      key == "" or String.length(key) > 128 ->
        {:error, :bad_key}

      items == [] and credits == 0 ->
        {:error, :nothing_to_send}

      true ->
        Modules.reward_once(id(module), BezgelorCore.Realm.id(), character_id, key, fn ->
          with {:ok, mail} <-
                 BezgelorWorld.Mail.send_system(character_id,
                   sender: {:name, Map.get(reward, :sender, "Server")},
                   subject: subject,
                   message: Map.get(reward, :message, ""),
                   items: items,
                   credits: credits,
                   source: "module:#{id(module)}"
                 ),
               do: {:ok, mail.id}
        end)
    end
  end

  def mail_reward(_ctx, _character_id, _reward), do: {:error, :bad_request}

  @impl true
  def grant_title(_ctx, character_id, title_id)
      when is_integer(character_id) and is_integer(title_id),
      do: BezgelorWorld.Progress.command(character_id, {:grant_title, title_id})

  def grant_title(_ctx, _character_id, _title_id), do: {:error, :bad_request}

  @impl true
  def tell(_ctx, character_id, text) when is_integer(character_id) and is_binary(text),
    do: BezgelorWorld.Social.system_message(character_id, text)

  def tell(_ctx, _character_id, _text), do: {:error, :bad_request}

  @impl true
  def place_order(%{module: module} = ctx, %{id: character_id}, %{
        side: side,
        item_id: item_id,
        count: count,
        price: price
      })
      when side in [:buy, :sell] and is_integer(item_id) and is_integer(count) and
             count in 1..@max_order and
             is_integer(price) and price > 0 do
    with :ok <- open?(:commodities),
         true <- Rules.commodity_item?(item_id) or {:error, :item_bad_id},
         true <-
           side == :buy or not BezgelorWorld.Trade.Rules.soulbound?(item_id) or
             {:error, :item_bad_id} do
      params = %{
        character_id: character_id,
        item_id: item_id,
        side: side,
        quantity: count,
        unit_price: price,
        immediate?: false
      }

      escrow = if side == :sell, do: fn -> mint_items(ctx, count) end
      BezgelorDb.WriteBehind.flush(character_id)

      case Marketplace.place_order(params,
             settings: Rules.settings(),
             now: DateTime.utc_now(),
             escrow: escrow
           ) do
        {:ok, r} ->
          committed(
            character_id,
            module,
            r,
            if(side == :sell, do: [{item_id, count}], else: []),
            :commodity
          )

          {:ok, %{filled: r.filled, rests: r.rests, order_id: order_id(r)}}

        {:error, {:escrow, reason}} ->
          {:error, reason}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  def place_order(_ctx, _who, _order), do: {:error, :bad_request}

  @impl true
  def post_auction(%{module: module} = ctx, %{id: character_id}, %{
        item_id: item_id,
        count: count,
        min_bid: min_bid,
        buyout: buyout
      })
      when is_integer(item_id) and is_integer(count) and count in 1..@max_order and
             is_integer(min_bid) and
             is_integer(buyout) do
    with :ok <- open?(:auctions),
         true <- Rules.auctionable?(%{item_id: item_id, bound: false}) or {:error, :item_bad_id} do
      fee = Rules.listing_fee(item_id, count)

      item =
        Map.merge(
          %{
            item_id: item_id,
            quantity: count,
            max_stack: Rules.max_stack(item_id),
            durability: 100,
            max_durability: 100,
            bound: false,
            charges: nil,
            random_seed: nil,
            enchant_id: nil,
            gem_ids: []
          },
          Rules.search_fields(item_id)
        )

      params = %{seller_id: character_id, item: item, min_bid: min_bid, buyout: buyout, fee: fee}
      BezgelorDb.WriteBehind.flush(character_id)

      case Marketplace.post_auction(params,
             settings: Rules.settings(),
             now: DateTime.utc_now(),
             escrow: fn -> mint_items(ctx, count) end
           ) do
        {:ok, r} ->
          committed(character_id, module, r, [{item_id, count}], :auction)
          {:ok, %{auction_id: r.auction.id, fee: fee}}

        {:error, reason} ->
          {:error, unwrap(reason)}
      end
    end
  end

  def post_auction(_ctx, _who, _listing), do: {:error, :bad_request}

  @impl true
  def buy(ctx, who, %{auction_id: auction_id, buyout: buyout}) when buyout > 0,
    do: bid(ctx, who, %{auction_id: auction_id, amount: buyout})

  def buy(_ctx, _who, _listing), do: {:error, :bad_request}

  @impl true
  def bid(%{module: module}, %{id: character_id}, %{auction_id: auction_id, amount: amount})
      when is_integer(auction_id) and is_integer(amount) and amount > 0 do
    with :ok <- open?(:auctions) do
      BezgelorDb.WriteBehind.flush(character_id)

      case Marketplace.bid(auction_id, character_id, amount,
             settings: Rules.settings(),
             now: DateTime.utc_now()
           ) do
        {:ok, r} ->
          committed(character_id, module, r, [], :auction)
          {:ok, %{kind: r.kind}}

        {:error, reason} ->
          {:error, unwrap(reason)}
      end
    end
  end

  def bid(_ctx, _who, _bid), do: {:error, :bad_request}

  @impl true
  def item_value(_ctx, item_id), do: BezgelorWorld.Vendor.item_value(item_id)

  @impl true
  def open_quantity(_ctx, %{id: character_id}, item_id) do
    character_id
    |> Marketplace.owned_orders()
    |> Enum.filter(&(&1.item_id == item_id and &1.side == :sell))
    |> Enum.map(& &1.remaining)
    |> Enum.sum()
  end

  # -- helpers ----------------------------------------------------------------------

  # What a transaction does once it has committed (events, mail pushes), and the gain of the minted items.
  defp committed(character_id, module, result, gained, kind) do
    Market.after_commit(%{character_id: character_id}, result, [], kind)
    EconomyEvents.items(character_id, gained, :module, %{module: id(module)})
  end

  # Inside the order's or listing's transaction: the items are minted, counted against the daily cap.
  defp mint_items(%{module: module} = ctx, count) do
    case Modules.mint(id(module), "item", count, cap(ctx, :mint_items_per_day)) do
      :ok -> :ok
      {:error, :cap} -> {:error, :cap}
    end
  end

  defp cap(%{settings: settings}, key) do
    case Map.get(settings, key) do
      n when is_integer(n) and n > 0 -> n
      _ -> 0
    end
  end

  defp open?(group) do
    if group in Market.disabled(),
      do:
        {:error, if(group == :commodities, do: :commodity_disabled, else: :item_auction_disabled)},
      else: :ok
  end

  defp order_id(%{order: %{id: id}}), do: id
  defp order_id(_), do: nil

  defp unwrap({:escrow, reason}), do: reason
  defp unwrap(reason), do: reason

  defp id(module) when is_atom(module), do: Atom.to_string(module)
end
