defmodule BezgelorWorld.Runecrafting do
  @moduledoc """
  Runecrafting beyond making runes (runes are an ordinary auto-craft of the
  Runecrafting tradeskill, `BezgelorWorld.Crafting`): engraving gear.

  NexusForever has the four client messages' models and the result enum
  (`TradeskillResult`) and nothing else. The client's Runecrafting addon
  (`docs/research/2026-10-11-crafting.md`, section 11) works on an item's
  **rune slots**: each has an element (Air, Water, Earth, Fire, Logic, Life,
  Fusion), is empty or holds a rune. It sends:

  | Message | Server |
  |---|---|
  | ClientCraftingRuneInstall (item, the rune for every slot) | `install/2`: the new runes leave the bags and go in their slots |
  | ClientCraftingRuneSlotClear (item, slot, recover, group currency) | `clear/2`: the rune is destroyed, or (recover) returns to the bags for credits or, with the group currency, service tokens |
  | ClientCraftingRuneSlotAdd (item, chosen element) | `add_slot/2`: a new slot of a random element for credits or of the chosen one for service tokens, up to the client's own limit (`Runes.add_limit/1`; fixed-socket gear included) |
  | ClientCraftingRuneSlotReroll (item, slot, element) | `reroll/2`: an empty slot changes to another random element for credits, or to the chosen one for service tokens |

  and gets ServerTradeskillSigilResult (a `TradeskillResult`) and the item
  again (a ServerItemAdd replaces it in the client, `ItemModified`). The client
  never says what it costs: it works
  the price out for its window, and so does the server, by the same formula
  (`BezgelorWorld.Runecrafting.Prices`). A price that can't be paid refuses the change
  before anything of it is kept, and the chat says what it costs. Service tokens are the
  account's, shared by its characters; a free store takes none (`BezgelorWorld.Storefront.Mode`),
  as for costume dyes and the stylist.

  An element has two numbers: 1 to 7 in a slot, 7 to 13 (`Item.CodeEnumRuneType`) where the client
  asks for one. Fusion is never on offer.

  Rules of a slot (`BezgelorData.Runes`): a rune fits its element's slot, a
  Fusion slot takes any rune, a Fusion rune any slot; the same set rune twice, or
  a second rune with a special, on one item is refused (DuplicateRune,
  `Runes.allowed_with?/2`); the item must be gear that can carry runes. No station is needed: the client's Runecrafting window disables only
  rune creation away from an engraving station (`CraftingLib.IsAtEngravingStation`,
  Runecrafting.lua); editing equipment works anywhere.

  Installed runes give their properties through `BezgelorWorld.ItemProperties`
  while the item is equipped (the same stat system as any item; set bonuses
  are not modelled). One atomic order per message, the character row locked.
  """

  alias BezgelorData.{Runes, ScaledItems, Store}
  alias BezgelorDb.Repo
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{NetworkItem, ServerCombatReward}
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{EconomyEvents, Inventory}
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.Runecrafting.Prices
  alias BezgelorWorld.Storefront.Mode
  alias Bezgelor.Events

  require Logger

  # TradeskillResult (NexusForever; the client's ServerTradeskillSigilResult)
  @results %{
    success: 0,
    insufficient_fund: 1,
    invalid_item: 2,
    invalid_slot: 3,
    missing_engraving_station: 4,
    unknown_error: 6,
    rune_exists: 7,
    missing_rune: 8,
    duplicate_rune: 9,
    rune_slot_limit: 11
  }

  @equipped 0
  @inventory 1
  @currency_credits 1
  # In the account's currency ledger.
  @token_reason "runecrafting"

  @type ctx :: %{character: map(), session: map()}

  @doc "The TradeskillResult number of a result atom."
  def result_code(reason), do: Map.get(@results, reason, @results.unknown_error)

  @doc "ServerTradeskillSigilResult for a result atom."
  def result_packet(reason), do: %P.ServerTradeskillSigilResult{result: result_code(reason)}

  # -- pure: slot state ---------------------------------------------------------------------

  @doc """
  An item's rune state: `%{slots: [type], installed: [rune item or 0], max: n}`.
  Engraved items keep it (`runes`); others have their default slots. The quality
  (how many slots) and the level (the costs) are the copy's own when it has them
  (`BezgelorData.ScaledItems`).
  """
  @spec state(map(), map() | nil) :: map()
  def state(%{id: db_id, item_id: item_id} = item, stored_runes) do
    row = item_id |> item_row() |> ScaledItems.row(ScaledItems.saved(item))

    {slots, installed} =
      case stored_runes do
        %{"slots" => s, "installed" => i} ->
          {s, i}

        _ ->
          s = Runes.default_slots(row, db_id)
          {s, List.duplicate(0, length(s))}
      end

    %{
      slots: slots,
      installed: installed,
      max: Runes.max_for(row),
      fixed?: Runes.fixed_sockets(item_id) != nil,
      row: row
    }
  end

  @doc """
  The rune state an item takes along to another row (a mail, the guild bank, an auction): its own once it was
  engraved, else its default slots, empty. Those are drawn from the id of its row (`state/2`), so without this the
  item would have other slots each time it was sent. `item` holds its row's id, `item_id`, and the level and quality
  of its own (`BezgelorData.ScaledItems`), which decide how many slots it has. Nil for an item that carries no runes.
  """
  @spec kept_runes(map(), map() | nil) :: map() | nil
  def kept_runes(%{id: _, item_id: _} = item, stored_runes) do
    case state(item, stored_runes) do
      %{slots: []} -> stored_runes
      %{slots: slots, installed: installed} -> %{"slots" => slots, "installed" => installed}
    end
  end

  defp item_row(item_id) do
    case Store.get(:items, item_id) do
      {:ok, row} -> Map.put(row, :id, item_id)
      _ -> %{id: item_id, family_id: 0, type_id: 0, quality_id: 0}
    end
  end

  @doc """
  Plan an install: `requested` is the rune for every slot as the client sends
  it. Returns `{:ok, %{installed: [..], consume: %{rune_id => 1}}}` or
  `{:error, reason}`; `owned` maps a rune item id to how many the bags hold.
  """
  @spec plan_install(map(), [non_neg_integer()], %{non_neg_integer() => non_neg_integer()}) ::
          {:ok, map()} | {:error, atom()}
  def plan_install(%{slots: slots, installed: installed}, requested, owned) do
    cond do
      slots == [] -> {:error, :invalid_item}
      length(requested) != length(slots) -> {:error, :invalid_slot}
      true -> do_plan(Enum.zip([slots, installed, requested]), owned)
    end
  end

  defp do_plan(rows, owned) do
    Enum.reduce_while(rows, {:ok, [], %{}}, fn {slot, current, wanted}, {:ok, acc, consume} ->
      cond do
        wanted == current ->
          {:cont, {:ok, acc ++ [current], consume}}

        current != 0 ->
          {:halt, {:error, :rune_exists}}

        wanted == 0 ->
          {:cont, {:ok, acc ++ [0], consume}}

        true ->
          case Runes.rune_elements(wanted) do
            nil ->
              {:halt, {:error, :invalid_item}}

            elements ->
              cond do
                not Runes.fits?(elements, slot) ->
                  {:halt, {:error, :invalid_slot}}

                not Runes.allowed_with?(wanted, acc ++ Enum.map(rows, &elem(&1, 1))) ->
                  {:halt, {:error, :duplicate_rune}}

                Map.get(owned, wanted, 0) <= Map.get(consume, wanted, 0) ->
                  {:halt, {:error, :missing_rune}}

                true ->
                  {:cont, {:ok, acc ++ [wanted], Map.update(consume, wanted, 1, &(&1 + 1))}}
              end
          end
      end
    end)
    |> case do
      {:ok, installed, consume} -> {:ok, %{installed: installed, consume: consume}}
      error -> error
    end
  end

  # -- messages -----------------------------------------------------------------------------

  @doc "ClientCraftingRuneInstall. Returns `{:ok, packets, equipped?}` or `{:error, reason}`."
  @spec install(ctx(), map()) :: {:ok, [struct()], boolean()} | {:error, atom()}
  def install(ctx, %{item_guid: guid, rune_item_ids: requested}) do
    order(ctx, :install, guid, fn model, item, st ->
      owned =
        for id <- Enum.uniq(requested),
            id != 0,
            into: %{},
            do: {id, Inventory.item_count(model, id)}

      with {:ok, plan} <- plan_install(st, requested, owned),
           {:ok, model} <- take_runes(model, plan.consume) do
        installed_now = for {a, b} <- Enum.zip(plan.installed, st.installed), a != b, do: a

        model =
          Inventory.set_attrs(model, item, %{
            runes: %{"slots" => st.slots, "installed" => plan.installed}
          })

        {:ok, model, :free, %{installed: installed_now}}
      end
    end)
  end

  @doc "ClientCraftingRuneSlotClear."
  def clear(ctx, %{
        item_guid: guid,
        slot_index: index,
        recover: recover?,
        use_group_currency: group?
      }) do
    order(ctx, :clear, guid, fn model, item, st ->
      slot = if index < length(st.slots) and Enum.at(st.installed, index) != 0, do: index

      cond do
        slot == nil ->
          {:error, :invalid_slot}

        true ->
          rune = Enum.at(st.installed, slot)

          cost =
            cond do
              not recover? -> :free
              group? -> {:tokens, :recover, rune}
              true -> :recover
            end

          installed = List.replace_at(st.installed, slot, 0)

          with {:ok, model} <-
                 if(recover?, do: Inventory.create(model, rune, 1, :craft), else: {:ok, model}) do
            model =
              Inventory.set_attrs(model, item, %{
                runes: %{"slots" => st.slots, "installed" => installed}
              })

            {:ok, model, cost, %{removed: rune, recovered?: recover?, slot: slot}}
          end
      end
    end)
  end

  @doc "ClientCraftingRuneSlotAdd."
  def add_slot(ctx, %{item_guid: guid, not_fusion: chosen?, rune_type: asked}) do
    order(ctx, :add_slot, guid, fn model, item, st ->
      # The client's own limit (Runes.add_limit/1): fixed-socket gear may add up to it too
      # (the Rune Rundown shoulders, production report 5, were refused while the client offered it).
      # Without a choice the client leaves the slot's number where the element goes.
      chosen = if chosen?, do: element(asked), else: :random

      cond do
        chosen == nil ->
          {:error, :invalid_slot}

        not Runes.may_add_slot?(st.row, length(st.slots)) ->
          {:error, :rune_slot_limit}

        true ->
          type = if chosen == :random, do: :rand.uniform(6), else: chosen

          model =
            Inventory.set_attrs(
              model,
              item,
              %{runes: %{"slots" => st.slots ++ [type], "installed" => st.installed ++ [0]}},
              rebuild: true
            )

          {:ok, model, slot_price(:add, chosen), %{slot: length(st.slots), type: type}}
      end
    end)
  end

  @doc "ClientCraftingRuneSlotReroll."
  def reroll(ctx, %{item_guid: guid, slot_index: index, rune_type: asked}) do
    order(ctx, :reroll, guid, fn model, item, st ->
      slot = if index < length(st.slots) and Enum.at(st.installed, index) == 0, do: index

      chosen = if asked == 0, do: :random, else: element(asked)

      cond do
        st.fixed? ->
          {:error, :invalid_item}

        # (the element it has is not on offer in the client's window)
        slot == nil or chosen in [nil, Enum.at(st.slots, slot)] ->
          {:error, :invalid_slot}

        true ->
          current = Enum.at(st.slots, slot)

          type =
            if chosen == :random,
              do: Enum.random(Enum.to_list(1..6) -- [current]),
              else: chosen

          model =
            Inventory.set_attrs(
              model,
              item,
              %{
                runes: %{
                  "slots" => List.replace_at(st.slots, slot, type),
                  "installed" => st.installed
                }
              },
              rebuild: true
            )

          {:ok, model, slot_price(:reroll, chosen), %{slot: slot, type: type}}
      end
    end)
  end

  # `Item.CodeEnumRuneType` without Fusion (13) as a slot's element (`0x14040f320`), nil for anything else.
  defp element(asked) when asked in 7..12, do: asked - 6
  defp element(_asked), do: nil

  defp slot_price(action, :random), do: action
  defp slot_price(action, _element), do: {:tokens, action, nil}

  # -- the order ----------------------------------------------------------------------------

  # One atomic engraving: the character locked, the item found among the
  # equipped items and the bags; `fun` returns `{:ok, model, what it costs (`price/2`),
  # info}` or `{:error, reason}`. The price is paid and the model committed together:
  # a price that can't be paid leaves everything as it was.
  defp order(%{character: %{id: cid} = character} = ctx, kind, guid, fun) do
    account_id = get_in(ctx, [:session, :account_id])

    result =
      BezgelorDb.WriteBehind.transaction(cid, fn ->
        Db.lock_character!(cid)
        model = Inventory.load(cid)

        with {:ok, item} <- find(model, guid),
             st =
               state(
                 Map.merge(ScaledItems.carry(item.stored), %{id: item.id, item_id: item.item_id}),
                 item.stored.runes
               )
               |> at_core_level(item.stored),
             :ok <- if(st.max > 0, do: :ok, else: {:error, :invalid_item}),
             {:ok, model, action, info} <- fun.(model, item, st),
             {:ok, cost} <- price(action, st),
             {:ok, paid} <- pay(cid, account_id, cost),
             {:ok, packets} <- Inventory.commit(model, emit: false) do
          %{
            model: model,
            item: item,
            paid: paid,
            info: info,
            packets: packets
          }
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, done} ->
        after_commit(character, kind, done)

        {:ok,
         currency_packets(done.paid, account_id) ++
           done.packets ++ reopen_notice(kind) ++ [result_packet(:success)],
         done.item.location == @equipped}

      {:error, reason} ->
        Logger.warning(
          "[Runecraft] #{character[:name] || cid} #{kind} refused: #{inspect(reason)}",
          character_id: cid
        )

        Events.emit(:craft_refused, %{
          character_id: cid,
          schematic_id: 0,
          reason: reason_named(reason),
          kind: kind
        })

        {:error, reason_told(reason)}
    end
  end

  # An item made with a power core costs by the core's level, as the client's window has it.
  defp at_core_level(st, %{circuit: %{"core" => core} = circuit})
       when is_integer(core) and core > 0,
       do: %{
         st
         | row:
             Map.put(
               st.row,
               :power_level,
               NetworkItem.effective_item_level(%{item_id: st.row.id, circuit: circuit})
             )
       }

  defp at_core_level(st, _stored), do: st

  defp reason_told(reason) when is_atom(reason), do: reason
  defp reason_told({:cannot_pay, _action, _cost} = reason), do: reason
  defp reason_told(_reason), do: :unknown_error

  # The event's reason is a plain name: the sum stays out of it.
  defp reason_named({:cannot_pay, _action, _cost}), do: :insufficient_fund
  defp reason_named(reason), do: reason

  # What a change costs: `:free`, or `{action, :credits | :tokens, amount}`.
  defp price(:free, _st), do: {:ok, :free}

  defp price({:tokens, action, rune}, st) do
    with false <- Mode.free?(),
         {:ok, row} <- if(rune, do: Store.get(:items, rune), else: {:ok, st.row}),
         {:ok, tokens} <- Prices.tokens(action, row) do
      {:ok, {action, :tokens, tokens}}
    else
      true -> {:ok, :free}
      _ -> {:error, :unknown_error}
    end
  end

  defp price(action, st) do
    case Prices.credits(action, st.row) do
      {:ok, copper} -> {:ok, {action, :credits, copper}}
      :error -> {:error, :unknown_error}
    end
  end

  @doc """
  What the client is told of a refusal: the result, which its window takes as it is, and for a price that can't be
  paid what it costs, as the result has no number.
  """
  @spec refusal(atom() | {:cannot_pay, Prices.kind(), {:credits | :tokens, pos_integer()}}) :: [
          struct()
        ]
  def refusal({:cannot_pay, action, cost}),
    do: [ServerChat.system(cannot_pay(action, cost)), result_packet(:insufficient_fund)]

  def refusal(reason), do: [result_packet(reason)]

  defp cannot_pay(action, {currency, amount}) do
    what =
      case action do
        :add -> "Adding a rune slot to this item"
        :reroll -> "Changing the element of this rune slot"
        :recover -> "Recovering this rune"
      end

    case currency do
      :credits ->
        "#{what} costs #{money(amount)}, and you don't have that much. Nothing was changed."

      :tokens ->
        "#{what} costs #{amount} service tokens, and your account doesn't have that many. Nothing was changed."
    end
  end

  defp money(copper) do
    [
      {div(copper, 10_000), "gold"},
      {copper |> div(100) |> rem(100), "silver"},
      {rem(copper, 100), "copper"}
    ]
    |> Enum.reject(fn {amount, _} -> amount == 0 end)
    |> Enum.map_join(" ", fn {amount, coin} -> "#{amount} #{coin}" end)
  end

  # The engraving window keeps the item object it was opened with and redraws only for an
  # ItemModified of that very object (Runecrafting.lua OnItemModified compares the item). A bought or
  # rerolled slot comes with the item deleted and added again (a new object, so the client counts
  # the slots anew), so the open window still holds the old one: the player reopens it.
  defp reopen_notice(kind) when kind in [:add_slot, :reroll],
    do: [
      ServerChat.system(
        "The item's rune slots changed: close and reopen the Runecrafting window to use them."
      )
    ]

  defp reopen_notice(_kind), do: []

  defp find(model, guid) do
    case Inventory.get_item_by_guid(model, guid) do
      %{location: loc} = item when loc in [@equipped, @inventory] -> {:ok, item}
      _ -> {:error, :invalid_item}
    end
  end

  defp take_runes(model, consume) do
    Enum.reduce_while(consume, {:ok, model}, fn {rune, n}, {:ok, model} ->
      if Inventory.item_count(model, rune) >= n,
        do: {:cont, {:ok, Inventory.remove_count(model, rune, n, :craft)}},
        else: {:halt, {:error, :missing_rune}}
    end)
  end

  # Part of the order's transaction; `{:ok, :free | {currency, amount, balance after it}}`.
  defp pay(_cid, _account_id, :free), do: {:ok, :free}

  defp pay(cid, account_id, {action, currency, amount}) do
    case take(currency, cid, account_id, amount) do
      {:ok, balance} -> {:ok, {currency, amount, balance}}
      {:error, :insufficient_funds} -> {:error, {:cannot_pay, action, {currency, amount}}}
      {:error, _} -> {:error, :unknown_error}
    end
  end

  defp take(:credits, cid, _account_id, amount) do
    with {:ok, currency} <- BezgelorDb.Inventory.modify_currency(cid, :gold, -amount),
         do: {:ok, currency.gold}
  end

  defp take(:tokens, _cid, nil, _amount), do: {:error, :no_account}

  defp take(:tokens, cid, account_id, amount) do
    BezgelorDb.AccountCurrencies.subtract(
      account_id,
      Currencies.service_token(),
      amount,
      @token_reason,
      actor: "character #{cid}"
    )
  end

  # Told once the price and the change are stored.
  defp currency_packets(:free, _account_id), do: []

  defp currency_packets({:credits, _amount, balance}, _account_id),
    do: [ServerCombatReward.currency(@currency_credits, balance)]

  defp currency_packets({:tokens, amount, balance}, account_id),
    do: Currencies.debited(account_id, Currencies.service_token(), amount, balance, @token_reason)

  defp after_commit(%{id: cid} = character, kind, done) do
    EconomyEvents.items(cid, Inventory.item_deltas(done.model), :runecrafting)

    event =
      case done.paid do
        {:credits, amount, balance} ->
          EconomyEvents.currency(cid, @currency_credits, -amount, balance, :runecrafting)
          %{cost: amount}

        {:tokens, amount, _balance} ->
          %{cost: 0, service_tokens: amount}

        :free ->
          %{cost: 0}
      end
      |> Map.merge(%{character_id: cid, item_id: done.item.item_id})

    case kind do
      :install ->
        Events.emit(:craft_rune_installed, Map.put(event, :runes, done.info.installed))

      :clear ->
        Events.emit(
          :craft_rune_removed,
          Map.merge(event, %{rune_id: done.info.removed, recovered: done.info.recovered?})
        )

      :add_slot ->
        Events.emit(:craft_rune_slot_added, Map.put(event, :slot_type, done.info.type))

      :reroll ->
        Events.emit(:craft_rune_slot_rerolled, Map.put(event, :slot_type, done.info.type))
    end

    :telemetry.execute([:bezgelor, :runecraft, kind], %{count: 1, cost: event.cost}, %{})

    Logger.info(
      "[Runecraft] #{character[:name] || cid} #{kind} on item #{done.item.item_id}: #{inspect(done.info)}, paid #{inspect(done.paid)}",
      character_id: cid
    )
  end
end
