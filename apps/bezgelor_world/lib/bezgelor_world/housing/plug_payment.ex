defmodule BezgelorWorld.Housing.PlugPayment do
  @moduledoc """
  Paying for a plug (placement or repair) in one transaction with the write it
  buys: credits and renown from the character's currency row, items from the
  supply satchel (tradeskill materials live there) and the bags
  (`Crafting.Payment`), and the plot write itself. Any failure rolls the whole thing back.

  `charge/4` takes what `Housing.Plugs.charges/2` computed. It returns the
  packets to send (currency totals, item changes, satchel updates) and emits
  the economy events (`currency.changed` with the sink `:housing`,
  `item.removed` with the sink `:housing`) after the commit.

  The item changes carry the ItemUpdateReason of what was paid for:
  HousingContribution for a placement (a FABkit is a plug's price, an Item row
  of its HousingContributionInfo) and HousingUpkeep for a repair. Sent as
  PlayerRequested, the client told the player "You destroy" the FABkit.
  """

  alias BezgelorDb.Repo
  alias BezgelorDb.Tradeskills, as: TradeskillsDb
  alias BezgelorWorld.Crafting.Payment
  alias BezgelorWorld.{EconomyEvents, Vendor}

  require Logger

  @type charges :: %{money: %{pos_integer() => non_neg_integer()}, items: %{non_neg_integer() => pos_integer()}}

  @doc """
  Take `charges` from `character_id` and run `write` (a function returning
  `:ok`, `{:ok, value}` or `{:error, reason}`) in one transaction:
  `{:ok, value, packets}`, `{:error, :cannot_afford}` or `{:error, reason}`
  from the write. `what` is `:place` or `:repair`.
  """
  @spec charge(integer(), charges(), (-> :ok | {:ok, term()} | {:error, term()}), :place | :repair) ::
          {:ok, term(), [struct()]} | {:error, term()}
  def charge(character_id, %{money: money, items: items}, write, what \\ :place) do
    result =
      BezgelorDb.WriteBehind.transaction(character_id, fn ->
        if money != %{} or items != %{}, do: TradeskillsDb.lock_character!(character_id)

        with :ok <- enough_money(character_id, money),
             {:ok, item_packets, deltas} <- take_items(character_id, items, item_reason(what)) do
          currency_packets =
            Vendor.apply_currency(
              character_id,
              Enum.map(money, fn {type, amount} -> {type, -amount} end),
              :housing
            )

          case write.() do
            {:ok, value} -> {value, currency_packets ++ item_packets, deltas}
            :ok -> {:ok, currency_packets ++ item_packets, deltas}
            {:error, reason} -> Repo.rollback(reason)
          end
        else
          {:error, reason} -> Repo.rollback(reason)
        end
      end)

    case result do
      {:ok, {value, packets, deltas}} ->
        EconomyEvents.items(character_id, deltas, :housing)
        {:ok, if(value == :ok, do: :ok, else: value), packets}

      {:error, reason} ->
        {:error, reason}
    end
  rescue
    error ->
      Logger.warning("[Housing] plug payment failed: #{Exception.message(error)}")
      {:error, :failed}
  end

  defp enough_money(_cid, money) when map_size(money) == 0, do: :ok

  defp enough_money(cid, money) do
    have = BezgelorDb.Inventory.money(cid)

    if Enum.all?(money, fn {type, amount} -> Map.get(have, type, 0) >= amount end),
      do: :ok,
      else: {:error, :cannot_afford}
  end

  # NexusForever ItemUpdateReason HousingContribution (0x1F) and HousingUpkeep (0x20).
  defp item_reason(:repair), do: :housing_upkeep
  defp item_reason(_place), do: :housing_contribution

  defp take_items(cid, items, reason) do
    case Payment.take(cid, Map.to_list(items), reason) do
      {:error, {:missing, _item, _short}} -> {:error, :cannot_afford}
      {:error, :not_enough} -> {:error, :cannot_afford}
      result -> result
    end
  end
end
