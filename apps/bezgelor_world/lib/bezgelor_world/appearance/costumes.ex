defmodule BezgelorWorld.Appearance.Costumes do
  @moduledoc """
  Costumes (NexusForever `CostumeManager` and `AccountCostumeManager`): the
  holo-wardrobe. A character saves up to its CostumeSlots costumes (the reward
  property: 4 plus the CostumeSlots entitlement), each with seven pieces drawn
  from the account's unlocked costume items and dyed with the account's unlocked
  dyes, and wears one; others see the worn costume laid over the gear
  (`BezgelorProtocol.Appearance`).

  Every function takes a context `%{account_id, character}` (the character has
  `:id`, `:level`) and returns `{packets, effects}`: the packet structs for the
  client, in order, and what the caller must do besides, `:visuals_changed`
  (the worn costume's look changed: broadcast the player's visuals) and
  `:currency_changed` (credits were spent). The costume's own state is stored
  here (`BezgelorDb.Costumes`); the zone is not touched.

  **Save** (ClientCostumeSave) is checked as NexusForever does, in its order:
  a personal costume (a mannequin's is for the zone of its home,
  `BezgelorWorld.Zone.HousingHooks`, which checks it with `check/3`; `save/2`
  refuses one with UnknownMannequinError), the index below 12 and
  below the character's slots, then each piece: the item exists, can be worn in
  that slot (NexusForever's TODO: UnusableItem), is unlocked for the account,
  and each dyed channel exists on the item's display, names a real ramp and is
  one the account has unlocked. **Then the charge** (NexusForever's TODO): the
  dye cost of the channels that changed (`BezgelorWorld.Appearance.CostumeRules`),
  in credits, or in service tokens when the client asked (UseServiceToken). The
  answer is ServerCostume (the stored costume) then ServerCostumeSaveResult.

  A piece with no item can still carry dyes: they colour the gear equipped in
  that slot (see `BezgelorProtocol.Appearance`), so they are checked against the
  equipped item's display and priced as its dyes.

  A dye the costume already has on a channel the shown item lacks is kept, not
  refused, and costs nothing. The client builds the costume it sends from the
  saved one: a slot without a costume item keeps its saved dyes
  (`0x14073f5c0`), the editor disables the channels the shown piece lacks
  (`GetAvailableDyeChannel`), and its price leaves those channels out
  (`GetCostOfChanges`). So after the gear under such a slot changed, the dye
  could not be removed and every save was refused. A new dye on a missing
  channel is still InvalidDye.

  An item or a dye the costume already has in that place needs no unlock: a
  mannequin is dressed by its home's owner and roommates in turn, each from the
  own wardrobe, and the client sends the whole costume every time.

  **Wear** (ClientCostumeSet): the index is -1 (none) or below the character's
  slots, and at least 15 s after the previous change (the client counts the same
  cooldown; NexusForever throws on a violation). The client has already switched
  by the time it asks and gets no reply, so a refusal is logged and the stored
  costume stays as it was.
  """

  alias BezgelorData.Store
  alias BezgelorDb.{Costumes, Inventory}
  alias BezgelorProtocol.{Appearance, EquippedSlot}

  alias BezgelorProtocol.Packets.World.{
    ServerCostume,
    ServerCostumeItemUnlock,
    ServerCostumeSaveResult
  }

  alias BezgelorWorld.Account.{Currencies, Entitlements, Rewards, Tier, Unlocks}
  alias BezgelorWorld.Appearance.CostumeRules

  require Logger

  # AccountCurrencyType.ServiceToken
  @service_token 9
  @max_index 12

  # -- caps ---------------------------------------------------------------------------

  @doc "How many costumes this character can have (CostumeSlots reward property)."
  @spec cap(map()) :: 0..12
  def cap(ctx) do
    Rewards.costume_cap(Tier.of(ctx.account_id), Entitlements.counts(entitlement_ctx(ctx)))
  end

  @doc "How many items this account can unlock for its wardrobe."
  @spec unlock_cap(map()) :: non_neg_integer()
  def unlock_cap(ctx) do
    CostumeRules.max_unlocks(Entitlements.count(%{account_id: ctx.account_id}, 36))
  end

  # -- save ---------------------------------------------------------------------------

  @doc "Save a costume (see the module doc). `request` is the parsed ClientCostumeSave."
  @spec save(map(), map()) :: {[struct()], [atom()]}
  def save(ctx, request) do
    character = ctx.character

    case do_save(ctx, request) do
      {:ok, costume, charged, effects} ->
        Logger.info("[Costume] costume #{request.index} saved", character_id: character.id)
        telemetry(:saved, %{charged: charged_amount(charged)})
        Bezgelor.Events.emit(:costume_saved, %{character_id: character.id, slot: request.index, cost: charged_amount(charged)})

        {charged_packets(charged) ++
           [
             %ServerCostume{costume: costume, type: request.type},
             %ServerCostumeSaveResult{index: request.index, type: request.type, result: :saved}
           ], effects}

      {:error, result} ->
        Logger.warning("[Costume] save of costume #{request.index} refused: #{result}", character_id: character.id)
        telemetry(:save_refused, %{reason: result})
        {[%ServerCostumeSaveResult{index: max(request.index, 0), type: request.type, result: result}], []}
    end
  end

  defp do_save(ctx, request) do
    character = ctx.character

    with :ok <- check_type(request.type),
         :ok <- check_index(ctx, request.index),
         previous = Costumes.get(character.id, request.index),
         {:ok, items, cost} <- check(ctx, request, previous),
         {:ok, charged, charge_effects} <- charge(ctx, cost, request.use_service_token) do
      {:ok, costume} = Costumes.save(character.id, request.index, request.visibility_mask, items)

      effects =
        if Costumes.active_index(character.id) == request.index,
          do: [:visuals_changed | charge_effects],
          else: charge_effects

      {:ok, costume, charged, effects}
    end
  end

  @doc """
  Check the pieces of a costume to save against the saved one, `previous` (nil: none): its items
  (`%{slot => %{item2_id, dye_data}}`) and the price of its new dyes in credits, or the
  ServerCostumeSaveResult that refuses it. Nothing is charged or stored.
  """
  @spec check(map(), map(), map() | nil) :: {:ok, map(), non_neg_integer()} | {:error, atom()}
  def check(ctx, request, previous) do
    with {:ok, pieces} <- check_pieces(ctx, request, previous),
         {:ok, cost} <- price(ctx, pieces, previous) do
      items =
        pieces
        |> Enum.with_index()
        |> Map.new(fn {piece, slot} -> {slot, %{item2_id: piece.item2_id, dye_data: piece.dye_data}} end)

      {:ok, items, cost}
    end
  end

  defp check_type(0), do: :ok
  defp check_type(_mannequin), do: {:error, :unknown_mannequin_error}

  defp check_index(_ctx, index) when index < 0 or index >= @max_index, do: {:error, :invalid_costume_index}
  defp check_index(ctx, index), do: if(index >= cap(ctx), do: {:error, :costume_index_not_unlocked}, else: :ok)

  # Seven validated pieces: %{item2_id, dye_ramp_ids, ramp_indexes, dye_data, item_slot}.
  defp check_pieces(ctx, request, previous) do
    equipped = equipped_by_item_slot(ctx.character.id)
    known_ramps = Unlocks.known_ramp_ids(ctx.account_id)

    request.parts
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {part, slot}, {:ok, acc} ->
      case check_piece(ctx, slot, part, equipped, known_ramps, previous) do
        {:ok, piece} -> {:cont, {:ok, [piece | acc]}}
        {:error, result} -> {:halt, {:error, result}}
      end
    end)
    |> case do
      {:ok, pieces} -> {:ok, Enum.reverse(pieces)}
      error -> error
    end
  end

  defp check_piece(ctx, slot, %{item2_id: item_id, dye_ramp_ids: ramp_ids}, equipped, known_ramps, previous) do
    item_slot = Appearance.item_slot(slot)

    with {:ok, shown_item} <- check_item(ctx, item_id, item_slot, equipped, previous_item(previous, slot)),
         {:ok, indexes} <- check_dyes(ramp_ids, shown_item, known_ramps, previous_indexes(previous, slot)) do
      {:ok,
       %{
         item2_id: item_id,
         dye_ramp_ids: ramp_ids,
         ramp_indexes: indexes,
         dye_data: Appearance.pack_dye_data(indexes),
         item_slot: item_slot,
         shown_item: shown_item
       }}
    end
  end

  # The item shown in the slot: the costume's, else the equipped gear's (nil: nothing).
  defp check_item(_ctx, 0, item_slot, equipped, _saved), do: {:ok, Map.get(equipped, item_slot)}

  defp check_item(ctx, item_id, item_slot, _equipped, saved) do
    cond do
      Store.get(:items, item_id) == :error ->
        {:error, :invalid_item}

      Store.get_item_slot(item_id) != item_slot ->
        {:error, :unusable_item}

      item_id != saved and not Costumes.unlocked?(ctx.account_id, item_id) ->
        {:error, :item_not_unlocked}

      true ->
        {:ok, item_id}
    end
  end

  # Ramp indexes per channel (0 for none). Every dyed channel needs a real ramp, a
  # dye channel on the shown item's display and an unlocked dye (unless the saved
  # costume has that dye there already: see the module doc). `saved` is the saved
  # costume's ramp indexes for the slot.
  defp check_dyes(ramp_ids, shown_item, known_ramps, saved) do
    channels = if shown_item, do: Store.item_display_dye_channels(Store.get_item_display_id(shown_item)), else: 0

    ramp_ids
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn
      {0, _channel}, {:ok, acc} ->
        {:cont, {:ok, [0 | acc]}}

      {ramp_id, channel}, {:ok, acc} ->
        with {:ok, %{rampIndex: index}} <- Store.get_dye_color_ramp(ramp_id) |> or_invalid_dye(),
             true <-
               Bitwise.band(channels, Bitwise.bsl(1, channel)) != 0 or index == Enum.at(saved, channel) or
                 {:error, :invalid_dye},
             true <-
               MapSet.member?(known_ramps, ramp_id) or (index != 0 and index == Enum.at(saved, channel)) or
                 {:error, :dye_not_unlocked} do
          {:cont, {:ok, [index | acc]}}
        else
          {:error, result} -> {:halt, {:error, result}}
        end
    end)
    |> case do
      {:ok, indexes} -> {:ok, Enum.reverse(indexes)}
      error -> error
    end
  end

  defp or_invalid_dye({:ok, ramp}), do: {:ok, ramp}
  defp or_invalid_dye(:error), do: {:error, :invalid_dye}

  # -- price and charge -----------------------------------------------------------------

  # Credits for the channels that changed against the saved costume at this index.
  defp price(ctx, pieces, previous) do
    level = ctx.character.level || 1

    credits =
      pieces
      |> Enum.with_index()
      |> Enum.flat_map(fn {piece, slot} ->
        old = previous_indexes(previous, slot)

        for {ramp_id, channel} <- Enum.with_index(piece.dye_ramp_ids),
            ramp_id != 0,
            Enum.at(piece.ramp_indexes, channel) != Enum.at(old, channel) do
          {:ok, ramp} = Store.get_dye_color_ramp(ramp_id)
          CostumeRules.channel_cost(level, piece.item_slot, channel, ramp.costMultiplier)
        end
      end)
      |> Enum.sum()

    {:ok, credits}
  end

  defp previous_item(%{items: %{} = items}, slot), do: get_in(items, [slot, :item2_id])
  defp previous_item(_none, _slot), do: nil

  defp previous_indexes(nil, _slot), do: [0, 0, 0]

  defp previous_indexes(%{items: items}, slot),
    do: items |> Map.get(slot, %{}) |> Map.get(:dye_data, 0) |> CostumeRules.ramp_indexes()

  # {:ok, charge, effects}: charge is :none, {:credits, n, packets} or {:tokens, n, packets}.
  defp charge(_ctx, 0, _use_tokens), do: {:ok, :none, []}

  # Service tokens work like the store's premium currency: free in :free storefront mode
  # (BezgelorWorld.Storefront.Mode), a game master grant in :paid mode.
  defp charge(ctx, _credits, true) do
    if BezgelorWorld.Storefront.Mode.free?(), do: {:ok, :none, []}, else: charge_tokens(ctx)
  end

  defp charge(ctx, credits, false) do
    case Inventory.modify_currency(ctx.character.id, :gold, -credits) do
      {:ok, currency} ->
        BezgelorWorld.EconomyEvents.currency(ctx.character.id, 1, -credits, currency.gold, :dye)

        {:ok, {:credits, credits, [BezgelorProtocol.Packets.World.ServerCombatReward.currency(1, currency.gold)]},
         [:currency_changed]}

      {:error, :insufficient_funds} ->
        {:error, :insufficient_funds}

      {:error, _} ->
        {:error, :unknown_error}
    end
  end

  @doc "Save a mannequin costume with its service-token payment, waived in free mode."
  @spec save_with_service_tokens(map(), (-> :ok | {:error, term()})) ::
          {:ok, [struct()]} | {:error, atom()}
  def save_with_service_tokens(ctx, write) do
    if BezgelorWorld.Storefront.Mode.free?() do
      case write.() do
        :ok -> {:ok, []}
        {:error, _} -> {:error, :unknown_error}
      end
    else
      with {:ok, charged, _effects} <- charge_tokens(ctx, write: write),
           do: {:ok, charged_packets(charged)}
    end
  end

  defp charge_tokens(ctx, opts \\ []) do
    price = CostumeRules.service_token_price()
    opts = Keyword.put(opts, :actor, "character #{ctx.character.id}")

    case Currencies.spend(ctx.account_id, @service_token, price, "costume_dyes", opts) do
      {:ok, _balance, packets} -> {:ok, {:tokens, price, packets}, []}
      {:error, :insufficient_funds} -> {:error, :not_enough_tokens}
      {:error, _} -> {:error, :unknown_error}
    end
  end

  defp charged_packets(:none), do: []
  defp charged_packets({_kind, _amount, packets}), do: packets

  defp charged_amount(:none), do: 0
  defp charged_amount({_kind, amount, _packets}), do: amount

  # -- wear ---------------------------------------------------------------------------

  @doc """
  Wear costume `index` (-1: none). `last_change` is the monotonic millisecond of
  the previous change (nil: none yet). Returns `{:ok, effects}` or `{:error, reason}`.
  """
  @spec wear(map(), integer(), integer() | nil, integer()) ::
          {:ok, [atom()]} | {:error, :invalid_index | :not_unlocked | :too_soon | :already_worn}
  def wear(ctx, index, last_change, now) do
    character = ctx.character

    cond do
      index < -1 or index >= @max_index ->
        refuse(character, :invalid_index)

      index >= 0 and index >= cap(ctx) ->
        refuse(character, :not_unlocked)

      last_change != nil and now - last_change < CostumeRules.swap_cooldown_ms() ->
        refuse(character, :too_soon)

      Costumes.active_index(character.id) == index ->
        {:error, :already_worn}

      true ->
        :ok = Costumes.set_active(character.id, index)
        Logger.info("[Costume] wearing costume #{index}", character_id: character.id)
        telemetry(:worn, %{index: index})
        {:ok, [:visuals_changed]}
    end
  end

  defp refuse(character, reason) do
    Logger.warning("[Costume] wear refused: #{reason}", character_id: character.id)
    telemetry(:wear_refused, %{reason: reason})
    {:error, reason}
  end

  # -- unlock and forget --------------------------------------------------------------

  @doc """
  Unlock the item in the character's bags at `location`/`bag_index` for the
  account's wardrobe (ClientCostumeItemUnlock). The item is not consumed (it
  stays in the bags; NexusForever has a TODO to bind it).
  """
  @spec unlock_item(map(), integer(), integer()) :: {[struct()], [atom()]}
  def unlock_item(ctx, location, bag_index) do
    model = BezgelorWorld.Inventory.load(ctx.character.id)

    case BezgelorWorld.Inventory.get_item(model, location, bag_index) do
      nil ->
        unlock_result(ctx, 0, :invalid_item)

      %{item_id: item_id} ->
        unlock_item_id(ctx, item_id)
    end
  end

  @doc "Unlock an Item2 for the account's wardrobe, charging its unlock cost (the GM command skips the charge)."
  @spec unlock_item_id(map(), integer(), keyword()) :: {[struct()], [atom()]}
  def unlock_item_id(ctx, item_id, opts \\ []) do
    with {:ok, item} <- Store.get(:items, item_id) |> bad_item(),
         :ok <- usable(item_id),
         :ok <- not_known(ctx, item_id),
         :ok <- room(ctx),
         {:ok, charged} <- pay(ctx, item, Keyword.get(opts, :free, false)) do
      :ok = Costumes.unlock_item(ctx.account_id, item_id)
      Logger.info("[Costume] item #{item_id} unlocked", character_id: ctx.character.id)
      telemetry(:item_unlocked, %{item_id: item_id})
      {packets, effects} = unlock_result(ctx, item_id, :unlock_success)
      {charged ++ packets, effects ++ if(charged == [], do: [], else: [:currency_changed])}
    else
      {:error, result} ->
        Logger.warning("[Costume] unlock of item #{item_id} refused: #{result}", character_id: ctx.character.id)
        telemetry(:unlock_refused, %{reason: result})
        unlock_result(ctx, item_id, result)
    end
  end

  @doc "Forget an unlocked item (ClientCostumeItemForget)."
  @spec forget_item(map(), integer()) :: {[struct()], [atom()]}
  def forget_item(ctx, item_id) do
    cond do
      Store.get(:items, item_id) == :error ->
        unlock_result(ctx, item_id, :invalid_item)

      not Costumes.unlocked?(ctx.account_id, item_id) ->
        unlock_result(ctx, item_id, :forget_item_failed)

      in_use?(ctx.character.id, item_id) ->
        unlock_result(ctx, item_id, :item_in_use)

      true ->
        Costumes.forget_item(ctx.account_id, item_id)
        Logger.info("[Costume] item #{item_id} forgotten", character_id: ctx.character.id)
        telemetry(:item_forgotten, %{item_id: item_id})
        unlock_result(ctx, item_id, :forget_item_success)
    end
  end

  defp unlock_result(_ctx, item_id, result),
    do: {[%ServerCostumeItemUnlock{item2_id: item_id, result: result}], []}

  defp bad_item({:ok, item}), do: {:ok, item}
  defp bad_item(:error), do: {:error, :invalid_item}

  defp usable(item_id) do
    if CostumeRules.usable_item_slot?(Store.get_item_slot(item_id)), do: :ok, else: {:error, :invalid_item}
  end

  defp not_known(ctx, item_id),
    do: if(Costumes.unlocked?(ctx.account_id, item_id), do: {:error, :already_known}, else: :ok)

  defp room(ctx),
    do: if(Costumes.unlock_count(ctx.account_id) >= unlock_cap(ctx), do: {:error, :out_of_space}, else: :ok)

  defp pay(_ctx, _item, true), do: {:ok, []}

  defp pay(ctx, item, false) do
    cost = CostumeRules.unlock_cost(Map.get(item, :power_level, 0) || 0)

    if cost == 0 do
      {:ok, []}
    else
      case Inventory.modify_currency(ctx.character.id, :gold, -cost) do
        {:ok, currency} ->
          BezgelorWorld.EconomyEvents.currency(ctx.character.id, 1, -cost, currency.gold, :costume)
          {:ok, [BezgelorProtocol.Packets.World.ServerCombatReward.currency(1, currency.gold)]}

        {:error, :insufficient_funds} -> {:error, :insufficient_credits}
        {:error, _} -> {:error, :unknown_failure}
      end
    end
  end

  defp in_use?(character_id, item_id) do
    character_id
    |> Costumes.list()
    |> Enum.any?(fn costume -> Enum.any?(costume.items, fn {_slot, piece} -> piece.item2_id == item_id end) end)
  end

  # -- equipped gear ----------------------------------------------------------------

  # The visible equipped items by ItemSlot: %{item_slot => item_id}.
  defp equipped_by_item_slot(character_id) do
    character_id
    |> Inventory.get_items(:equipped)
    |> Enum.filter(&EquippedSlot.visual?(&1.slot))
    |> Enum.reduce(%{}, fn %{item_id: item_id}, acc ->
      case Store.get_item_slot(item_id) do
        slot when is_integer(slot) -> Map.put(acc, slot, item_id)
        _ -> acc
      end
    end)
  end

  defp entitlement_ctx(ctx), do: %{account_id: ctx.account_id, character_id: ctx.character.id}

  defp telemetry(event, meta),
    do: :telemetry.execute([:bezgelor, :costume, event], %{count: 1}, Map.new(meta))
end
