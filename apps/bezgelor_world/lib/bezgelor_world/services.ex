defmodule BezgelorWorld.Services do
  @moduledoc """
  The everyday services (bank, repair and durability, bind point and recall) as
  operations on a character by id: what the GM chat commands
  (`BezgelorWorld.Services.Commands`) and the admin portal call.

  An operation on an **online** character runs inside that character's
  connection process (`run/2`), serialised with the player's own item messages
  and with its packets sent at once; on an **offline** one it edits the stored
  data and sends nothing. Every operation answers `{:ok, value}` or
  `{:error, reason}`; the portal writes the audit log entry.

  Reads (`bank_state/1`, `durability_state/1`, `bind_state/1`) never need the
  connection.
  """

  alias BezgelorData.Store
  alias BezgelorDb.CharacterServices
  alias BezgelorDb.Inventory, as: Db

  alias BezgelorProtocol.Packets.World.{ServerBindPoint, ServerEntitlement}

  alias BezgelorWorld.{
    Bank,
    BindPoint,
    Durability,
    Inventory,
    Recall,
    Repair,
    Vendor,
    WorldManager
  }

  alias BezgelorWorld.Durability.Service, as: DurabilityService

  require Logger

  @run_timeout 5_000
  @location_equipped 0
  @location_bag 1
  @location_bank 2

  # -- running an operation -----------------------------------------------------------

  @doc """
  Run `fun` for a character. `fun` takes the connection state (a minimal map
  with `session_data.character_id` when offline) and returns
  `{result, packets, state}`, `packets` being `{opcode, payload}` pairs.
  """
  @spec run(integer(), (map() -> {term(), [{atom(), binary()}], map()})) :: term()
  def run(character_id, fun) do
    case WorldManager.get_session_by_character(character_id) do
      %{connection_pid: pid} when is_pid(pid) ->
        ref = make_ref()
        send(pid, {:run, self(), ref, fun})

        receive do
          {^ref, result} -> result
        after
          @run_timeout -> {:error, :timeout}
        end

      _ ->
        {result, _packets, _state} = fun.(%{session_data: %{character_id: character_id}})
        result
    end
  end

  @doc "Is the character online?"
  @spec online?(integer()) :: boolean()
  def online?(character_id), do: WorldManager.get_session_by_character(character_id) != nil

  # -- bank ---------------------------------------------------------------------------

  @doc """
  A character's bank: its items (in slot order, with the bank bags), the
  capacity, and the bank bag slots (free, bought, total, next price).
  """
  @spec bank_state(integer()) :: map()
  def bank_state(character_id) do
    model = Inventory.load(character_id)
    slots = Bank.Slots.of(character_id)

    items =
      model
      |> Inventory.items()
      |> Enum.filter(&(&1.location == @location_bank))
      |> Enum.sort_by(& &1.index)
      |> Enum.map(&item_row/1)

    bags =
      model
      |> Inventory.items()
      |> Enum.filter(&(&1.location == @location_equipped and Bank.bank_bag_index?(&1.index)))
      |> Enum.sort_by(& &1.index)
      |> Enum.map(&item_row/1)

    %{
      items: items,
      bags: bags,
      capacity: model.bags[@location_bank].slots,
      free: Inventory.free_slots(model, @location_bank),
      base_slots: Bank.base_bag_slots(),
      bought: slots.own,
      account_slots: slots.account + slots.claimed,
      bag_slots: slots.total,
      max_bought: Bank.max_bought(),
      next_price: next_slot_price(slots)
    }
  end

  @doc "Move a bank item (database id) to the first free bag slot."
  @spec bank_withdraw(integer(), integer()) :: {:ok, map()} | {:error, atom()}
  def bank_withdraw(character_id, item_id),
    do: run(character_id, bank_withdraw_fun(character_id, item_id))

  @doc false
  def bank_withdraw_fun(character_id, item_id) do
    fn state ->
      model = Inventory.load(character_id)

      with %{location: @location_bank} = item <- Inventory.get_item_by_guid(model, item_id),
           index when is_integer(index) <- Inventory.first_free(model, @location_bag),
           nil <- Inventory.can_move_item(model, item, @location_bag, index),
           model = Inventory.move(model, item, {@location_bag, index}),
           {:ok, packets} <- Inventory.commit(model) do
        Logger.info(
          "[Bank] character #{character_id}: item #{item.item_id} withdrawn by an admin"
        )

        {{:ok, %{item_id: item.item_id}}, DurabilityService.encode(packets), state}
      else
        nil -> {{:error, :no_item}, [], state}
        {:error, reason} -> {{:error, reason}, [], state}
        reason when is_atom(reason) -> {{:error, reason}, [], state}
        _ -> {{:error, :bags_full}, [], state}
      end
    end
  end

  @doc "Put `quantity` of `item_id` into the bank (an admin grant)."
  @spec bank_grant(integer(), integer(), pos_integer()) :: {:ok, map()} | {:error, atom()}
  def bank_grant(character_id, item_id, quantity) when quantity > 0 do
    if Store.get(:items, item_id) == :error do
      {:error, :unknown_item}
    else
      run(character_id, bank_grant_fun(character_id, item_id, quantity))
    end
  end

  @doc false
  def bank_grant_fun(character_id, item_id, quantity) do
    fn state ->
      model = Inventory.load(character_id)

      with {:ok, model} <-
             Inventory.create(model, item_id, quantity, :player_requested,
               location: @location_bank
             ),
           {:ok, packets} <- Inventory.commit(model) do
        Logger.info(
          "[Bank] character #{character_id}: #{quantity} x item #{item_id} granted to the bank"
        )

        {{:ok, %{item_id: item_id, quantity: quantity}}, DurabilityService.encode(packets), state}
      else
        {:error, :item_inventory_full} -> {{:error, :bank_full}, [], state}
        {:error, reason} -> {{:error, reason}, [], state}
      end
    end
  end

  @doc """
  Buy the next bank bag slot with credits (the stand-in for the storefront's
  BankSlots purchase; price `Bank.slot_price/1`). The credits are charged and
  the entitlement stored in one transaction; the client gets the new total
  (ServerCombatReward), ServerEntitlement and the new BankSlots property.
  The price goes by the slots this character bought with credits. With every
  slot open, the account's from the store counted too, there is none to buy
  (`{:error, :maxed}`) and nothing is charged.
  """
  @spec buy_bank_slot(integer()) :: {:ok, map()} | {:error, atom()}
  def buy_bank_slot(character_id), do: run(character_id, buy_bank_slot_fun(character_id))

  @doc false
  def buy_bank_slot_fun(character_id) do
    fn state ->
      with %{} <- CharacterServices.get(character_id) || {:error, :no_character},
           %{own: bought} = slots = Bank.Slots.of(character_id),
           price when is_integer(price) <- next_slot_price(slots),
           true <- Map.get(Db.money(character_id), 1, 0) >= price || {:error, :not_enough_credits},
           {:ok, rewards} <- charge_and_unlock(character_id, price, bought + 1) do
        Logger.info(
          "[Bank] character #{character_id} bought bank bag slot #{bought + 1} for #{price}"
        )

        Bezgelor.Events.emit(:bank_slot_bought, %{character_id: character_id, amount: price, slot: bought + 1})

        packets = DurabilityService.encode(rewards ++ slot_packets(character_id))
        total = Bank.Slots.of(character_id).total

        {{:ok, %{bought: bought + 1, price: price, bag_slots: total}}, packets, state}
      else
        :none -> {{:error, :maxed}, [], state}
        {:error, reason} -> {{:error, reason}, [], state}
        _ -> {{:error, :no_character}, [], state}
      end
    end
  end

  @doc "Set the number of bank bag slots bought (0-#{8}): an admin grant."
  @spec set_bank_slots(integer(), non_neg_integer()) :: {:ok, map()} | {:error, atom()}
  def set_bank_slots(character_id, count) when count in 0..8,
    do: run(character_id, set_bank_slots_fun(character_id, count))

  def set_bank_slots(_character_id, _count), do: {:error, :out_of_range}

  @doc false
  def set_bank_slots_fun(character_id, count) do
    fn state ->
      case CharacterServices.set_bank_slots_bought(character_id, count) do
        :ok ->
          Logger.info("[Bank] character #{character_id}: bank slots bought set to #{count}")

          {{:ok, %{bought: count, bag_slots: Bank.Slots.of(character_id).total}},
           DurabilityService.encode(slot_packets(character_id)), state}

        {:error, reason} ->
          {{:error, reason}, [], state}
      end
    end
  end

  defp charge_and_unlock(character_id, price, bought) do
    BezgelorDb.WriteBehind.transaction(character_id, fn ->
      rewards = Vendor.apply_currency(character_id, [{1, -price}], :bank_slot)

      case CharacterServices.set_bank_slots_bought(character_id, bought) do
        :ok -> rewards
        {:error, reason} -> BezgelorDb.Repo.rollback(reason)
      end
    end)
  end

  # The price of the next slot for credits, `:none` when all of them are open already.
  defp next_slot_price(%{own: own, total: total}),
    do: if(total >= Bank.max_bag_slots(), do: :none, else: Bank.slot_price(own))

  # The packets that tell the client its bank bag slots changed.
  defp slot_packets(character_id) do
    [
      %ServerEntitlement{
        entitlement: Bank.entitlement(),
        count: Bank.Slots.client_count(character_id)
      },
      Bank.Slots.packet(character_id)
    ]
  end

  # -- durability -----------------------------------------------------------------------

  @doc """
  A character's items with durability (equipped and bags): item id, location,
  slot, percent and what repairing costs.
  """
  @spec durability_state(integer()) :: map()
  def durability_state(character_id) do
    model = Inventory.load(character_id)

    items =
      model
      |> Inventory.items()
      |> Enum.filter(
        &(&1.location in [@location_equipped, @location_bag] and Durability.durable?(&1.item_id))
      )
      |> Enum.sort_by(&{&1.location, &1.index})
      |> Enum.map(fn item ->
        percent = Durability.percent(item.stored)

        item_row(item)
        |> Map.merge(%{
          percent: percent,
          repair_cost: Durability.repair_cost(Map.put(item.stored, :item_id, item.item_id))
        })
      end)

    %{items: items, repair_all_cost: items |> Enum.map(& &1.repair_cost) |> Enum.sum()}
  end

  @doc "Repair everything for free (an admin action)."
  @spec repair_all(integer()) :: {:ok, map()} | {:error, atom()}
  def repair_all(character_id), do: run(character_id, repair_all_fun(character_id))

  @doc false
  def repair_all_fun(character_id) do
    fn state ->
      model = Inventory.load(character_id)

      with {:ok, model, extra} <- Repair.repair_free(model),
           {:ok, packets} <- Inventory.commit(model) do
        repaired =
          Enum.count(
            packets,
            &match?(%BezgelorProtocol.Packets.World.ServerItemDurabilityUpdate{}, &1)
          )

        Logger.info(
          "[Durability] character #{character_id}: #{repaired} item(s) repaired by an admin"
        )

        refresh_equipment(character_id)
        {{:ok, %{repaired: repaired}}, DurabilityService.encode(packets ++ extra), state}
      else
        {:ignore, reason} -> {{:error, reason}, [], state}
        {:error, reason} -> {{:error, reason}, [], state}
      end
    end
  end

  @doc "Set the durability of every durable equipped item (a GM tool)."
  @spec set_durability(integer(), 0..100) :: {:ok, map()} | {:error, atom()}
  def set_durability(character_id, percent) when percent in 0..100,
    do: run(character_id, set_durability_fun(character_id, percent))

  def set_durability(_character_id, _percent), do: {:error, :out_of_range}

  @doc false
  def set_durability_fun(character_id, percent) do
    fn state ->
      model = Inventory.load(character_id)

      items =
        model
        |> Inventory.items()
        |> Enum.filter(&(&1.location == @location_equipped and Durability.durable?(&1.item_id)))

      model = Enum.reduce(items, model, &Inventory.set_durability(&2, &1, percent))

      case Inventory.commit(model) do
        {:ok, packets} ->
          refresh_equipment(character_id)
          {{:ok, %{items: length(items)}}, DurabilityService.encode(packets), state}

        {:error, reason} ->
          {{:error, reason}, [], state}
      end
    end
  end

  # Broken items give no stats: the zone recomputes the player's properties.
  defp refresh_equipment(character_id) do
    with %{zone_id: zone_id, instance_id: instance_id, entity_guid: guid}
         when not is_nil(zone_id) and not is_nil(guid) <-
           WorldManager.get_session_by_character(character_id) do
      BezgelorWorld.Zone.Instance.refresh_equipment({zone_id, instance_id || 1}, guid)
    end

    :ok
  end

  # -- bind point and recall ---------------------------------------------------------------

  @doc "A character's bind point, the Recall cooldown, and every bind point for a picker."
  @spec bind_state(integer()) :: map()
  def bind_state(character_id) do
    services = CharacterServices.get(character_id) || %{bind_point_id: 0, recall_ready_at: nil}
    bind_point = if services.bind_point_id > 0, do: BindPoint.get(services.bind_point_id)

    %{
      bind_point_id: services.bind_point_id,
      bind_point: bind_point,
      name: if(services.bind_point_id > 0, do: BindPoint.name(services.bind_point_id)),
      recall_remaining_ms: CharacterServices.recall_remaining_ms(services, DateTime.utc_now()),
      recall_ready_at: services.recall_ready_at,
      wake_here_remaining_ms: BezgelorWorld.Death.cooldown_left_ms(Map.get(services, :wake_here_ready_at), DateTime.utc_now()),
      death_mode: BezgelorWorld.Death.mode(),
      bind_points: BindPoint.rows()
    }
  end

  @doc "Bind a character to bind point `id` (0 clears it); the client is told if it is online."
  @spec set_bind_point(integer(), non_neg_integer()) :: {:ok, map()} | {:error, atom()}
  def set_bind_point(character_id, id) when is_integer(id) and id >= 0 do
    if id > 0 and BindPoint.get(id) == nil,
      do: {:error, :unknown_bind_point},
      else: run(character_id, set_bind_point_fun(character_id, id))
  end

  @doc false
  def set_bind_point_fun(character_id, id) do
    fn state ->
      case CharacterServices.set_bind_point(character_id, id) do
        :ok ->
          Logger.info("[Recall] character #{character_id}: bind point set to #{id} by an admin")
          # The bind point, then the spell update that makes the Recall button refresh
          # (BezgelorWorld.Handler.BindHandler); no floater for an admin's change.
          packets =
            DurabilityService.encode(
              [%ServerBindPoint{bind_point_id: id}] ++
                BezgelorWorld.Handler.BindHandler.recall_refresh_packets()
            )

          {{:ok, %{bind_point_id: id}}, packets, update_session_character(state, id)}

        {:error, reason} ->
          {{:error, reason}, [], state}
      end
    end
  end

  @doc "End the Recall cooldown (a GM tool; the client's cooldown ends at relog or recall)."
  @spec reset_recall_cooldown(integer()) :: :ok | {:error, atom()}
  def reset_recall_cooldown(character_id) do
    CharacterServices.set_recall_ready_at(character_id, nil)
  end

  @doc """
  End the death dialog's Wake Here cooldown (a GM tool). A character in a zone
  keeps the cooldown it entered with until its next zone change or login.
  """
  @spec reset_wake_here_cooldown(integer()) :: :ok | {:error, atom()}
  def reset_wake_here_cooldown(character_id) do
    CharacterServices.set_wake_here_ready_at(character_id, nil)
  end

  defp update_session_character(%{session_data: %{character: %{} = character}} = state, id),
    do: put_in(state.session_data[:character], Map.put(character, :bind_point_id, id))

  defp update_session_character(state, _id), do: state

  # -- shared ---------------------------------------------------------------------------------

  defp item_row(item) do
    %{
      id: item.id,
      item_id: item.item_id,
      location: item.location,
      slot: item.index,
      quantity: item.quantity
    }
  end

  @doc "The recall destination of a character (for the portal)."
  defdelegate recall_destination(character_id), to: Recall, as: :destination
end
