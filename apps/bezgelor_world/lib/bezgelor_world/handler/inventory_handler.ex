defmodule BezgelorWorld.Handler.InventoryHandler do
  @moduledoc """
  Shared runner for the item message handlers (NexusForever
  `WorldServer/Network/Message/Handler/Item`): load the character's
  inventory, apply one `BezgelorWorld.Inventory` operation, persist it, send
  the resulting packets, and refresh the zone's view of the player when the
  equipment changed (properties, default attack, visuals).

  Handlers aren't told their opcode, so each message has its own module:
  `ItemMoveHandler` (ClientItemMove), `ItemSplitHandler` (ClientItemSplit),
  `ItemDeleteHandler` (ClientItemDelete).
  """

  alias BezgelorData.Tradeskills
  alias BezgelorDb.{Characters, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: DbInventory
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorProtocol.Packets.World.{ServerGenericError, ServerItemError}
  alias BezgelorProtocol.PacketWriter
  alias BezgelorWorld.Account.Currencies
  alias BezgelorWorld.{EconomyEvents, Interaction, Inventory, SupplySatchel, Vendor}
  alias BezgelorWorld.Zone.Instance, as: ZoneInstance

  require Logger

  @doc """
  Run `operation` for the session's character. It gets the inventory model
  (and, when it takes two arguments, the character's money by CurrencyType id)
  and returns `{:ok, model}`, `{:ok, model, currency_deltas, after_packets}`,
  `{:error, %ServerItemError{}}` or `{:ignore, reason}`. Currency and
  inventory changes are saved in one transaction; the reply is the currency
  updates (ServerCombatReward), the inventory packets, then `after_packets`.
  `on_commit`, when given, is called once the change is saved (a vendor purchase tells the zone).
  """
  @spec run(map(), String.t(), function(), [struct()], (-> any()) | nil) :: {:ok, map()} | tuple()
  def run(state, label, operation, before \\ [], on_commit \\ nil) do
    run_operation(state, label, before, on_commit, fn character_id ->
      with {:ok, model, deltas, after_packets} <- plan(character_id, operation, false) do
        case commit(character_id, model, deltas, economy_reasons(label)) do
          {:ok, packets} -> {:saved, model, packets ++ after_packets}
          {:error, reason} -> {:save_failed, reason}
        end
      end
    end)
  end

  @doc """
  Plan vendor exchanges after locking the character, and publish only after commit.

  The vendor the connection opened must be within reach (`BezgelorWorld.Interaction`), as for a
  repair: the selection outlives the window and a teleport, and the client's own window is not a
  check. Out of reach the answer is ServerGenericError VendorTooFar and nothing changes. With no
  vendor opened the operation runs and passes the request over itself (`:no_vendor`).
  """
  @spec run_vendor(map(), String.t(), function(), [struct()], (-> any()) | nil) ::
          {:ok, map()} | tuple()
  def run_vendor(state, label, operation, before \\ [], on_commit \\ nil) do
    unit = Vendor.selected_unit()

    if unit == nil or Interaction.near?(state.session_data, unit) do
      run_exchange(state, label, operation, before, on_commit)
    else
      Logger.warning(
        "[Inventory] #{label} from #{state.session_data[:character_name]} without the vendor in " <>
          "reach (unit #{unit}): refused"
      )

      too_far = %ServerGenericError{error: ServerGenericError.vendor_too_far()}
      reply(before ++ [too_far], state)
    end
  end

  @doc """
  `run_vendor/5` without the look at the opened vendor, for an exchange with another creature: the caller
  has checked its reach (`BezgelorWorld.ResourceConversion.prepare/3`). A vendor opened before, elsewhere,
  has no say in it.
  """
  @spec run_exchange(map(), String.t(), function(), [struct()], (-> any()) | nil) ::
          {:ok, map()} | tuple()
  def run_exchange(state, label, operation, before \\ [], on_commit \\ nil) do
    {item_reason, currency_reason} = economy_reasons(label)

    run_operation(state, label, before, on_commit, fn character_id ->
      case vendor_transaction(character_id, operation) do
        {:ok, {:saved, model, packets, currency_changes, satchel_items}} ->
          Vendor.publish_currency(character_id, currency_changes, currency_reason)
          EconomyEvents.items(character_id, Inventory.item_deltas(model) ++ satchel_items, item_reason)
          {:saved, model, packets}

        {:ok, refusal} ->
          refusal

        {:error, reason} ->
          {:save_failed, reason}
      end
    end)
  end

  defp run_operation(state, label, before, on_commit, execute) do
    session = state.session_data

    case session[:character_id] do
      nil ->
        {:ok, state}

      character_id ->
        # Vendor operations update the connection's vendor session; put it
        # back if the change can't be saved.
        vendor_session = Vendor.session()

        case execute.(character_id) do
          {:saved, model, packets} ->
            if Inventory.equipment_changed?(model), do: refresh_equipment(session)
            quest_items_changed(session)
            if on_commit, do: on_commit.()
            reply(before ++ packets, state)

          {:save_failed, reason} ->
            Logger.warning("[Inventory] #{label} failed to save: #{inspect(reason)}")
            Vendor.restore_session(vendor_session)
            reply(before ++ not_saved(reason), state)

          # a refusal is any packet struct: a ServerItemError, or a guild result for a repair a guild won't pay
          {:error, %{__struct__: _} = error} ->
            reply(before ++ [error], state)

          # or several, answered in order (an item use refused with a generic error and a cast result)
          {:error, [%{__struct__: _} | _] = errors} ->
            reply(before ++ errors, state)

          {:ignore, reason} ->
            Logger.warning("[Inventory] #{label} ignored: #{inspect(reason)}")
            reply(before, state)
        end
    end
  end

  # What the player is told of a change that was refused as it was written.
  defp not_saved(:timeout), do: [still_saving()]
  defp not_saved(:item_inventory_full), do: [%ServerItemError{error_code: :item_inventory_full}]
  # Something else took from the stack, or moved the item, since the change was planned.
  defp not_saved(stale) when stale in [:stale_stack, :stale_item], do: [%ServerItemError{error_code: :item_unknown_item}]
  defp not_saved(_reason), do: []

  defp plan(character_id, operation, locked?) do
    read_opts = [flush_pending: not locked?]

    model =
      if locked?,
        do: Inventory.new(character_id, DbInventory.get_items(character_id, read_opts)),
        else: Inventory.load(character_id)

    result =
      if is_function(operation, 2),
        do: operation.(model, DbInventory.money(character_id, read_opts)),
        else: operation.(model)

    case result do
      {:ok, model} -> {:ok, model, [], []}
      other -> other
    end
  rescue
    # NexusForever logs the exception and leaves the inventory as is.
    error -> {:ignore, Exception.message(error)}
  end

  defp vendor_transaction(character_id, operation) do
    # The writer needs some of the same locks. Drain it before locking and
    # use persisted rows, not the optimistic inventory overlay, for the plan.
    # Keep new loot out of the queue until the exchange has committed.
    Inventory.with_write_lock(character_id, fn ->
      with :ok <- WriteBehind.flush(character_id, [:inventory, :currency, :paths, :satchel]) do
        WriteBehind.refuse_locked(fn ->
          Repo.transaction(fn ->
            case Characters.lock_for_write(character_id) do
              :ok -> save_vendor_plan(character_id, operation)
              {:error, reason} -> Repo.rollback(reason)
            end
          end)
        end)
      end
    end)
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp save_vendor_plan(character_id, operation) do
    with {:ok, model, deltas, after_packets} <- plan(character_id, operation, true) do
      {from_satchel, deltas} = Enum.split_with(deltas, &match?({{:satchel, _}, _}, &1))
      {account_payments, deltas} = Enum.split_with(deltas, &match?({:account, _, _, _}, &1))

      {rewards, currency_changes} =
        Vendor.stage_currency(character_id, deltas, flush_pending: false)

      # Splits and moves can still touch the item rows without taking the
      # character lock. A stale stack rolls back the items and the price.
      case Inventory.commit(model, emit: false, flush_pending: false, check_stack_changes: true) do
        {:ok, packets} ->
          satchel_packets = pay_from_satchel(character_id, from_satchel)
          satchel_items = for {{:satchel, id}, n} <- from_satchel, do: {Tradeskills.material(id).item2IdStatRevolution, n}
          # Last, as it reports the payment at once: nothing after it can refuse the exchange.
          paid = pay_account(character_id, account_payments)
          {:saved, model, paid ++ rewards ++ packets ++ satchel_packets ++ after_packets, currency_changes, satchel_items}

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end
  end

  # What a purchase pays from the supply satchel (`Vendor.purchase/5`), in the purchase's transaction.
  defp pay_from_satchel(_character_id, []), do: []

  defp pay_from_satchel(character_id, deltas) do
    before = SupplySatchel.stored(character_id)
    left = Enum.reduce(deltas, before, fn {{:satchel, id}, n}, s -> Map.update!(s, id, &(&1 + n)) end)
    SupplySatchel.save(character_id, before, left)
  end

  # A delta `{:account, account_id, currency_id, -cost}` is paid in an account currency (a conversion).
  defp pay_account(character_id, payments) do
    Enum.flat_map(payments, fn {:account, account_id, currency, delta} when delta < 0 ->
      case Currencies.spend(account_id, currency, -delta, "resource_conversion",
             actor: "character #{character_id}"
           ) do
        {:ok, _balance, packets} -> packets
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # CollectItem quest objectives count what's in the bags.
  defp quest_items_changed(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      BezgelorWorld.Zone.Instance.items_changed(
        {world_id, session[:instance_id] || 1},
        guid,
        :all
      )
    end
  end

  # The event stream's source/sink of the item and currency changes of each message.
  defp economy_reasons("ClientVendorPurchase"), do: {:vendor, :vendor_buy}
  defp economy_reasons("ClientSellItemToVendor"), do: {:vendor, :vendor_sell}
  defp economy_reasons("ClientSellJunkToVendor"), do: {:vendor, :vendor_sell}
  defp economy_reasons("ClientBuybackItemFromVendor"), do: {:vendor_buyback, :vendor_buyback}
  defp economy_reasons("ClientConvertResource"), do: {:conversion, :conversion}
  defp economy_reasons("ClientItemDelete"), do: {:destroy, :destroy}
  defp economy_reasons("ClientRepairItems"), do: {:repair, :repair}
  defp economy_reasons(_label), do: {nil, :unknown}

  # A delta `{:guild, ctx, guild_id, price}` is a repair paid from a guild's
  # credits (BezgelorWorld.Guild.Bank): paid in the same transaction as the
  # repair, which fails with it.
  defp commit(_character_id, model, [], {item_reason, _}),
    do: Inventory.commit(model, item_opts(item_reason))

  defp commit(character_id, model, [{_, _} | _] = deltas, {item_reason, currency_reason}) do
    # The zone can enqueue a character save followed by loot while we hold
    # the character lock. Do not wait for the writer again inside this repair.
    with :ok <- WriteBehind.flush(character_id),
         {:ok, {packets, currency_changes}} <-
           WriteBehind.refuse_locked(fn ->
             Repo.transaction(fn ->
               {rewards, currency_changes} =
                 Vendor.stage_currency(character_id, deltas, flush_pending: false)

               case Inventory.commit(model, [flush_pending: false] ++ item_opts(item_reason)) do
                 {:ok, packets} -> {rewards ++ packets, currency_changes}
                 {:error, reason} -> Repo.rollback(reason)
               end
             end)
           end) do
      Vendor.publish_currency(character_id, currency_changes, currency_reason)
      {:ok, packets}
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  defp commit(character_id, model, deltas, {item_reason, currency_reason}) do
    {guild_payments, deltas} = Enum.split_with(deltas, &match?({:guild, _, _, _}, &1))

    BezgelorDb.WriteBehind.transaction(character_id, fn ->
      for {:guild, ctx, guild_id, price} <- guild_payments do
        case BezgelorWorld.Guild.Bank.pay_repair(ctx, guild_id, price) do
          :ok -> :ok
          {:error, reason} -> BezgelorDb.Repo.rollback({:guild_repair, reason})
        end
      end

      rewards = BezgelorWorld.Vendor.apply_currency(character_id, deltas, currency_reason)

      case Inventory.commit(model, item_opts(item_reason)) do
        {:ok, packets} -> rewards ++ packets
        {:error, reason} -> BezgelorDb.Repo.rollback(reason)
      end
    end)
  rescue
    error -> {:error, Exception.message(error)}
  end

  @doc "The answer to a request refused because the player's earlier changes are still being written."
  @spec still_saving() :: struct()
  def still_saving,
    do: ServerChat.system("Your last changes are still being saved. Nothing was done. Please try again.")

  defp item_opts(nil), do: []
  defp item_opts(reason), do: [reason: reason]

  @doc "Reply with packet structs, world-encrypted, in order."
  def reply([], state), do: {:ok, state}

  def reply(packets, state) do
    encoded =
      Enum.map(packets, fn packet ->
        module = packet.__struct__
        {:ok, writer} = module.write(packet, PacketWriter.new())
        {module.opcode(), PacketWriter.to_binary(writer)}
      end)

    {:reply_multi_world_encrypted, encoded, state}
  end

  defp refresh_equipment(session) do
    with world_id when not is_nil(world_id) <- session[:world_id],
         guid when not is_nil(guid) <- session[:entity_guid] do
      ZoneInstance.refresh_equipment({world_id, session[:instance_id] || 1}, guid)
    end
  end
end
