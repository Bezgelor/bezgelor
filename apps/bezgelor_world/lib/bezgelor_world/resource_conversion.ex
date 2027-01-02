defmodule BezgelorWorld.ResourceConversion do
  @moduledoc """
  The Convert window of a creature (ResourceConversion.lua): items or an account currency for an item or
  reputation, at the rates of the client's table ResourceConversion. A creature offers the conversions of its
  ResourceConversionGroup (Creature2 `resourceConversionGroupId`): the Town Mineralogist of Tremor Ridge takes
  Pure Loftite Fragments for reputation with the Algoroc Accord.

  ## The request

  ClientConvertResource names the conversion and the amount in source units, but no creature. The client opens
  the window by itself when the player uses the creature (interaction 0x28 ConvertItem, 0x29 ConvertRep), so
  the unit is kept as the session's `:convert_unit` (`open/2`), like a banker, and looked at again with every
  request: it must still be in the zone, within reach and offer the conversion. A row with `flags` bit 0 needs
  no creature (the client's `0x1404ab3b0`, the Primal Matrix).

  ## Conversion types (`resourceConversionTypeEnum`)

    * 0 an item for an item, 1 an item for reputation, 3 an account currency for reputation, 4 a character
      currency for another. A surcharge is an account currency, paid once per conversion (`0x1404ab150`).
    * 2 asks for a prerequisite the client's own Prerequisite table does not have, on a creature none is
      placed with: refused.
    * Refused as well: a row whose item is not in Item2, whose currency the server does not keep (the primal
      essences, CurrencyType 11 to 14), or whose target count is not a positive signed number (the Progenitor
      Data Cache, row 60: one Progenitor Access Particle for -1 of itself; its device is not built).

  ## What the server decides (`docs/design/designed-values.md`, "Resource conversion")

  Whole conversions only, as the client rounds. Everything is paid and received in one transaction, or nothing
  is. Where reputation (or a currency) has a ceiling, only as many conversions are done as still count
  towards it, and the player keeps the rest. Reputation goes to the character's tracker once the payment is
  saved, as a quest's does.
  """

  import Bitwise, only: [band: 2]

  alias BezgelorData.Store
  alias BezgelorDb.AccountCurrencies
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.CharacterCurrency
  alias BezgelorProtocol.Packets.World.ServerGenericError
  alias BezgelorWorld.{Interaction, Inventory, Progress}
  alias BezgelorWorld.Progress.Reputation

  require Logger

  # InteractionType ConvertItem and ConvertRep: the client picks one by the type of the group's conversions.
  @interactions [0x28, 0x29]
  # ResourceConversion.flags
  @flag_no_creature 0x1
  # resourceConversionTypeEnum
  @item_to_item 0
  @item_to_reputation 1
  @account_currency_to_reputation 3
  @currency_to_currency 4
  # Counts are unsigned in the table's file and signed in the client.
  @max_count 0x7FFF_FFFF

  @typedoc "What a conversion takes or gives."
  @type resource ::
          {:item | :reputation | :account_currency | :currency, pos_integer(), pos_integer()}

  @typedoc "A row as the server carries it out: what one conversion takes and gives."
  @type rate :: %{
          id: pos_integer(),
          source: resource(),
          target: resource(),
          surcharge: {pos_integer(), pos_integer()} | nil
        }

  @typedoc "A checked request: so many conversions at a rate."
  @type exchange :: %{rate: rate(), count: pos_integer(), account_id: integer() | nil}

  @type refusal ::
          :too_far
          | :bad_conversion
          | :not_enough
          | :not_enough_tokens
          | :bags_full
          | :reputation_full

  # -- the creature -------------------------------------------------------------------

  @doc "Does this interaction type open the Convert window?"
  @spec interaction?(non_neg_integer()) :: boolean()
  def interaction?(type), do: type in @interactions

  @doc "The ResourceConversion ids a creature offers."
  @spec offered(non_neg_integer() | nil) :: [pos_integer()]
  def offered(creature_id) when is_integer(creature_id) do
    case Store.get_creature_full(creature_id) do
      {:ok, %{resourceConversionGroupId: group}} when is_integer(group) and group > 0 ->
        Store.resource_conversion_group(group)

      _ ->
        []
    end
  end

  def offered(_), do: []

  @doc """
  The player opens the Convert window of unit `unit_id`: it must offer a conversion, in the zone and within
  reach. `{:ok, session}` with `:convert_unit`, or `{:error, reason}`.
  """
  @spec open(map(), non_neg_integer()) :: {:ok, map()} | {:error, atom()}
  def open(session, unit_id) do
    with {:ok, unit} <- Interaction.unit(session, unit_id),
         {:offers, [_ | _]} <- {:offers, offered(unit.creature_id)},
         {:near, true} <- {:near, Interaction.in_range?(session, unit.position)} do
      {:ok, Map.put(session, :convert_unit, unit_id)}
    else
      :error -> {:error, :no_unit}
      {:offers, []} -> {:error, :converts_nothing}
      {:near, false} -> {:error, :too_far}
    end
  end

  @doc "The player's interaction ended or moved on."
  @spec close(map()) :: map()
  def close(session), do: Map.delete(session, :convert_unit)

  # -- the request --------------------------------------------------------------------

  @doc """
  Check a request for `amount` source units of a conversion: the row, the creature and what still counts
  towards a ceiling. What the player has is looked at by `exchange/3`, under the character's lock.
  """
  @spec prepare(map(), non_neg_integer(), non_neg_integer()) ::
          {:ok, exchange()} | {:error, refusal()}
  def prepare(session, conversion_id, amount) do
    with {:ok, row} <- conversion(conversion_id),
         :ok <- access(session, row),
         {:ok, rate} <- rate(row),
         {:ok, count} <- count(rate, amount),
         {:ok, count} <- within_room(rate, count, room(session, rate.target)) do
      {:ok, %{rate: rate, count: count, account_id: session[:account_id]}}
    end
  end

  defp conversion(id) do
    with :error <- Store.get_resource_conversion(id), do: {:error, :bad_conversion}
  end

  defp access(session, row) do
    cond do
      band(Map.get(row, :flags) || 0, @flag_no_creature) != 0 -> :ok
      is_nil(session[:convert_unit]) -> {:error, :too_far}
      true -> creature_offers(session, row.id)
    end
  end

  defp creature_offers(session, conversion_id) do
    with {:ok, unit} <- Interaction.unit(session, session[:convert_unit]),
         true <- Interaction.in_range?(session, unit.position) do
      if conversion_id in offered(unit.creature_id), do: :ok, else: {:error, :bad_conversion}
    else
      _ -> {:error, :too_far}
    end
  end

  @doc "A ResourceConversion row as the server carries it out, or `{:error, :bad_conversion}`."
  @spec rate(map()) :: {:ok, rate()} | {:error, :bad_conversion}
  def rate(row) do
    with {source, target} <- kinds(row.resourceConversionTypeEnum),
         {:ok, source} <- resource(source, row.sourceId, row.sourceCount),
         {:ok, target} <- resource(target, row.targetId, row.targetCount) do
      {:ok, %{id: row.id, source: source, target: target, surcharge: surcharge(row)}}
    else
      _ -> {:error, :bad_conversion}
    end
  end

  defp kinds(@item_to_item), do: {:item, :item}
  defp kinds(@item_to_reputation), do: {:item, :reputation}
  defp kinds(@account_currency_to_reputation), do: {:account_currency, :reputation}
  defp kinds(@currency_to_currency), do: {:currency, :currency}
  defp kinds(_), do: :error

  defp resource(kind, id, count) when count in 1..@max_count do
    if known?(kind, id), do: {:ok, {kind, id, count}}, else: :error
  end

  defp resource(_kind, _id, _count), do: :error

  defp known?(:item, id), do: match?({:ok, _}, Store.get(:items, id))
  defp known?(:reputation, id), do: Reputation.tracked?(id)
  defp known?(:account_currency, id), do: match?({:ok, _}, Store.get_account_currency_type(id))
  defp known?(:currency, id), do: Db.currency_field(id) != nil

  # The client asks for none unless both are set (`0x1404ab23e`).
  defp surcharge(row) do
    id = Map.get(row, :surchargeId) || 0
    count = Map.get(row, :surchargeCount) || 0
    if id > 0 and count > 0, do: {id, count}
  end

  defp count(%{source: {_, _, per}}, amount) when amount >= per, do: {:ok, div(amount, per)}
  defp count(_rate, _amount), do: {:error, :bad_conversion}

  @doc """
  How many of `count` conversions still count, with `room` left up to the target's ceiling (`:infinity`
  without one). The last conversion may pass the ceiling of a reputation, where the rest of the gain is cut,
  never that of a currency.
  """
  @spec within_room(rate(), pos_integer(), number() | :infinity | :none) ::
          {:ok, pos_integer()} | {:error, refusal()}
  def within_room(_rate, count, :infinity), do: {:ok, count}
  def within_room(_rate, _count, :none), do: {:error, :bad_conversion}

  def within_room(%{target: {:reputation, _, per}}, count, room) do
    case min(count, ceil(room / per)) do
      n when n > 0 -> {:ok, n}
      _ -> {:error, :reputation_full}
    end
  end

  def within_room(%{target: {_, _, per}}, count, room) do
    case min(count, div(trunc(room), per)) do
      n when n > 0 -> {:ok, n}
      _ -> {:error, :bad_conversion}
    end
  end

  # Room left up to the ceiling of what the player receives; `:none` when the player cannot receive it.
  defp room(session, {:reputation, faction, _}) do
    character_id = session[:character_id]

    with pid when is_pid(pid) <- Progress.whereis(character_id),
         {:ok, progress} <- Progress.state(character_id),
         # The client and the tracker ignore a gain with the player's own base faction.
         true <- progress.character[:faction_id] != faction do
      {_floor, ceiling} = Reputation.range(10)
      ceiling - Map.get(progress.reputation, faction, 0.0)
    else
      _ -> :none
    end
  end

  defp room(session, {:currency, id, _}) do
    field = Db.currency_field(id)

    case CharacterCurrency.currency_info(field)[:max] do
      nil -> :infinity
      max -> max - Map.get(Db.money(session[:character_id]), id, 0)
    end
  end

  # The bags are looked at with what the conversion frees (`exchange/3`).
  defp room(_session, _target), do: :infinity

  # -- the exchange -------------------------------------------------------------------

  @doc """
  The operation of `BezgelorWorld.Handler.InventoryHandler.run_exchange/5`: take the price from the inventory
  model and the character's money, and give what the player receives, or refuse all of it.
  """
  @spec exchange(exchange(), Inventory.t(), map()) ::
          {:ok, Inventory.t(), [tuple()], [struct()]} | {:error, struct()}
  def exchange(%{rate: rate, count: count} = exchange, model, money) do
    with {:ok, model, paid} <- take(rate.source, count, exchange, model, money),
         {:ok, surcharge} <- take_surcharge(rate.surcharge, count, exchange),
         {:ok, model, received} <- give(rate.target, count, model) do
      {:ok, model, paid ++ surcharge ++ received, []}
    else
      {:error, reason} -> {:error, refusal(reason)}
    end
  end

  defp take({:item, id, per}, count, _exchange, model, _money) do
    if Inventory.has_item_count?(model, id, per * count),
      do: {:ok, Inventory.remove_count(model, id, per * count, :conversion), []},
      else: {:error, :not_enough}
  end

  defp take({:account_currency, id, per}, count, exchange, model, _money) do
    with {:ok, deltas} <- account_payment(exchange, id, per * count, :not_enough),
         do: {:ok, model, deltas}
  end

  defp take({:currency, id, per}, count, _exchange, model, money) do
    if Map.get(money, id, 0) >= per * count,
      do: {:ok, model, [{id, -per * count}]},
      else: {:error, :not_enough}
  end

  defp take_surcharge(nil, _count, _exchange), do: {:ok, []}

  defp take_surcharge({id, per}, count, exchange),
    do: account_payment(exchange, id, per * count, :not_enough_tokens)

  # Paid by `run_exchange/5` in the same transaction, which fails when the balance has changed meanwhile.
  defp account_payment(%{account_id: account_id}, currency, cost, refusal) do
    if is_integer(account_id) and AccountCurrencies.balance(account_id, currency) >= cost,
      do: {:ok, [{:account, account_id, currency, -cost}]},
      else: {:error, refusal}
  end

  defp give({:item, id, per}, count, model) do
    case Inventory.create(model, id, per * count, :conversion) do
      {:ok, model} -> {:ok, model, []}
      {:error, :item_inventory_full} -> {:error, :bags_full}
    end
  end

  defp give({:currency, id, per}, count, model), do: {:ok, model, [{id, per * count}]}
  # After the payment is saved: `converted/2`.
  defp give({:reputation, _, _}, _count, model), do: {:ok, model, []}

  @doc "The exchange is saved: the reputation, which the character's tracker keeps."
  @spec converted(map(), exchange()) :: :ok
  def converted(session, %{rate: rate, count: count}) do
    with {:reputation, faction, per} <- rate.target do
      Progress.publish(
        session[:character_id],
        {:reputation_gain, faction, per * count, {:conversion, rate.id}}
      )
    end

    Logger.info(
      "[Conversion] #{session[:character_name]} conversion #{rate.id} x#{count}: " <>
        "#{inspect(rate.source)} for #{inspect(rate.target)}",
      character_id: session[:character_id]
    )
  end

  # -- refusals -----------------------------------------------------------------------

  @doc """
  The client's message for a refusal. GenericError has three codes for conversions (0x49 to 0x4B), but the
  client has no words for them and shows "(Unlocalized) Unhandled EGenericError Code"; these are the
  nearest it has words for.
  """
  @spec refusal(refusal()) :: struct()
  def refusal(reason), do: %ServerGenericError{error: code(reason)}

  defp code(:too_far), do: ServerGenericError.vendor_too_far()
  defp code(:bad_conversion), do: ServerGenericError.params()
  defp code(:not_enough), do: ServerGenericError.vendor_not_enough_to_fill_quantity()
  defp code(:not_enough_tokens), do: ServerGenericError.vendor_not_enough_cash()
  defp code(:bags_full), do: ServerGenericError.item_inventory_full()
  defp code(:reputation_full), do: ServerGenericError.faction_at_max()
end
