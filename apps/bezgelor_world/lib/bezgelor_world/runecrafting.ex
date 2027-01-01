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
  | ClientCraftingRuneSlotClear (item, slot, recover, group currency) | `clear/2`: the rune is destroyed, or (recover) returns to the bags for a fee |
  | ClientCraftingRuneSlotAdd (item, chosen element) | `add_slot/2`: a new slot of a random element for credits, up to the client's own limit (`Runes.add_limit/1`; fixed-socket gear included) |
  | ClientCraftingRuneSlotReroll (item, slot, element) | `reroll/2`: an empty slot changes to another random element for credits |

  and gets ServerTradeskillSigilResult (a `TradeskillResult`) and the item
  again (a ServerItemAdd replaces it in the client, `ItemModified`). A
  **chosen** element costs Service Tokens in the client (an account currency
  this server does not grant), so only the random choices are served; asking for
  an element answers InsufficientFund. The client works out the credit costs
  itself; the server's are **designed** (`docs/design/designed-values.md`,
  "Runecrafting"): item power level x the quality's `runeCostMultiplier` x 20
  (recover), x 100 x slots (add), x 60 (reroll) copper.

  Rules of a slot (`BezgelorData.Runes`): a rune fits its element's slot, a
  Fusion slot takes any rune, a Fusion rune any slot; the same rune twice on
  one item is refused (DuplicateRune); the item must be gear that can carry
  runes. No station is needed: the client's Runecrafting window disables only
  rune creation away from an engraving station (`CraftingLib.IsAtEngravingStation`,
  Runecrafting.lua); editing equipment works anywhere.

  Installed runes give their properties through `BezgelorWorld.ItemProperties`
  while the item is equipped (the same stat system as any item; set bonuses
  are not modelled). One atomic order per message, the character row locked.
  """

  alias BezgelorData.{Runes, ScaledItems, Store}
  alias BezgelorData.Tradeskills, as: Data
  alias BezgelorDb.Repo
  alias BezgelorDb.Tradeskills, as: Db
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorProtocol.Packets.World.Tradeskills, as: P
  alias BezgelorWorld.{EconomyEvents, Inventory, ModuleChecks}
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

  @recover_factor 20
  @add_factor 100
  @reroll_factor 60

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

                wanted in acc or wanted in Enum.map(rows, &elem(&1, 1)) ->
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

  @doc "Credits for recovering a rune, adding a slot (`slots` the item has) or rerolling one (designed)."
  @spec cost(:recover | :add | :reroll, map(), non_neg_integer()) :: non_neg_integer()
  def cost(kind, %{row: row}, slots \\ 0) do
    mult =
      case Data.item_quality(row.quality_id) do
        %{runeCostMultiplier: m} -> m
        _ -> 1.0
      end

    base = (Map.get(row, :power_level) || 1) * mult

    case kind do
      :recover -> round(base * @recover_factor)
      :add -> round(base * @add_factor * (slots + 1))
      :reroll -> round(base * @reroll_factor)
    end
    |> max(1)
  end

  # -- messages -----------------------------------------------------------------------------

  @doc "ClientCraftingRuneInstall. Returns `{:ok, packets, equipped?}` or `{:error, reason}`; `{:denied, text}` from a module."
  @spec install(ctx(), map()) ::
          {:ok, [struct()], boolean()} | {:error, atom() | {:denied, String.t()}}
  def install(ctx, %{item_guid: guid, rune_item_ids: requested}) do
    order(ctx, :install, guid, fn model, item, st ->
      owned =
        for id <- Enum.uniq(requested),
            id != 0,
            into: %{},
            do: {id, Inventory.item_count(model, id)}

      with {:ok, plan} <- plan_install(st, requested, owned),
           installed_now = for({a, b} <- Enum.zip(plan.installed, st.installed), a != b, do: a),
           :ok <- may_install(ctx.character, item, installed_now),
           {:ok, model} <- take_runes(model, plan.consume) do
        model =
          Inventory.set_attrs(model, item, %{
            runes: %{"slots" => st.slots, "installed" => plan.installed}
          })

        {:ok, model, 0, %{installed: installed_now}}
      end
    end)
  end

  # A server module may refuse new runes (`BezgelorWorld.ModuleChecks`): `{:denied, text}`.
  defp may_install(_character, _item, []), do: :ok

  defp may_install(character, item, runes) do
    with {:deny, text} <-
           ModuleChecks.install_runes(character, item.item_id, runes, item.location == @equipped),
         do: {:error, {:denied, text}}
  end

  @doc "ClientCraftingRuneSlotClear."
  def clear(ctx, %{
        item_guid: guid,
        slot_index: index,
        recover: recover?,
        use_group_currency: group?
      }) do
    order(ctx, :clear, guid, fn model, item, st ->
      slot =
        Enum.find([index, index - 1], fn i ->
          i >= 0 and i < length(st.slots) and Enum.at(st.installed, i) != 0
        end)

      cond do
        group? ->
          {:error, :insufficient_fund}

        slot == nil ->
          {:error, :invalid_slot}

        true ->
          rune = Enum.at(st.installed, slot)
          cost = if recover?, do: cost(:recover, st), else: 0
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
  def add_slot(ctx, %{item_guid: guid, not_fusion: chosen?}) do
    order(ctx, :add_slot, guid, fn model, item, st ->
      # The client's own limit (Runes.add_limit/1): fixed-socket gear may add up to it too
      # (the Rune Rundown shoulders, production report 5, were refused while the client offered it).
      cond do
        chosen? ->
          {:error, :insufficient_fund}

        not Runes.may_add_slot?(st.row, length(st.slots)) ->
          {:error, :rune_slot_limit}

        true ->
          type = :rand.uniform(6)

          model =
            Inventory.set_attrs(
              model,
              item,
              %{runes: %{"slots" => st.slots ++ [type], "installed" => st.installed ++ [0]}},
              rebuild: true
            )

          {:ok, model, cost(:add, st, length(st.slots)), %{slot: length(st.slots), type: type}}
      end
    end)
  end

  @doc "ClientCraftingRuneSlotReroll."
  def reroll(ctx, %{item_guid: guid, slot_index: index, rune_type: chosen}) do
    order(ctx, :reroll, guid, fn model, item, st ->
      slot =
        Enum.find([index, index - 1], fn i ->
          i >= 0 and i < length(st.slots) and Enum.at(st.installed, i) == 0
        end)

      cond do
        chosen != 0 ->
          {:error, :insufficient_fund}

        st.fixed? ->
          {:error, :invalid_item}

        slot == nil ->
          {:error, :invalid_slot}

        true ->
          current = Enum.at(st.slots, slot)
          type = Enum.random(Enum.to_list(1..6) -- [current])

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

          {:ok, model, cost(:reroll, st), %{slot: slot, type: type}}
      end
    end)
  end

  # -- the order ----------------------------------------------------------------------------

  # One atomic engraving: the character locked, the item found among the
  # equipped items and the bags; `fun` returns `{:ok,
  # model, cost, info}` or `{:error, reason}`. The credits are paid and the
  # model committed together.
  defp order(%{character: %{id: cid} = character}, kind, guid, fun) do
    result =
      BezgelorDb.WriteBehind.transaction(cid, fn ->
        Db.lock_character!(cid)
        model = Inventory.load(cid)

        with {:ok, item} <- find(model, guid),
             st =
               state(
                 Map.merge(ScaledItems.carry(item.stored), %{id: item.id, item_id: item.item_id}),
                 item.stored.runes
               ),
             :ok <- if(st.max > 0, do: :ok, else: {:error, :invalid_item}),
             {:ok, model, cost, info} <- fun.(model, item, st),
             {:ok, currency_packets} <- pay(cid, cost),
             {:ok, packets} <- Inventory.commit(model, emit: false) do
          %{
            model: model,
            item: item,
            cost: cost,
            info: info,
            packets: currency_packets ++ packets
          }
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, done} ->
        after_commit(character, kind, done)

        {:ok, done.packets ++ reopen_notice(kind) ++ [result_packet(:success)],
         done.item.location == @equipped}

      {:error, reason} ->
        Logger.warning(
          "[Runecraft] #{character[:name] || cid} #{kind} refused: #{inspect(reason)}",
          character_id: cid
        )

        Events.emit(:craft_refused, %{
          character_id: cid,
          schematic_id: 0,
          reason: if(denied?(reason), do: :module, else: reason),
          kind: kind
        })

        {:error, if(is_atom(reason) or denied?(reason), do: reason, else: :unknown_error)}
    end
  end

  defp denied?(reason), do: match?({:denied, _text}, reason)

  # The engraving window keeps the item object it was opened with and redraws only for an
  # ItemModified of that very object (Runecrafting.lua OnItemModified compares the item). A bought or
  # rerolled slot comes with the item deleted and added again (a new object, so the client counts
  # the slots anew), so the open window still holds the old one: the player reopens it.
  defp reopen_notice(kind) when kind in [:add_slot, :reroll],
    do: [
      BezgelorProtocol.Packets.World.Chat.ServerChat.system(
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

  defp pay(_cid, 0), do: {:ok, []}

  defp pay(cid, cost) do
    case BezgelorDb.Inventory.modify_currency(cid, :gold, -cost) do
      {:ok, currency} ->
        EconomyEvents.currency(cid, @currency_credits, -cost, currency.gold, :runecrafting)
        {:ok, [ServerCombatReward.currency(@currency_credits, currency.gold)]}

      {:error, :insufficient_funds} ->
        {:error, :insufficient_fund}

      {:error, _} ->
        {:error, :insufficient_fund}
    end
  end

  defp after_commit(%{id: cid} = character, kind, done) do
    EconomyEvents.items(cid, Inventory.item_deltas(done.model), :runecrafting)
    event = %{character_id: cid, item_id: done.item.item_id, cost: done.cost}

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

    :telemetry.execute([:bezgelor, :runecraft, kind], %{count: 1, cost: done.cost}, %{})

    Logger.info(
      "[Runecraft] #{character[:name] || cid} #{kind} on item #{done.item.item_id}: #{inspect(done.info)}, cost #{done.cost}",
      character_id: cid
    )
  end
end
