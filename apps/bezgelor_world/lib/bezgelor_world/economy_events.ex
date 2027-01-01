defmodule BezgelorWorld.EconomyEvents do
  @moduledoc """
  Economy events on the stream (F12): every currency and item change with its
  source (a gain) or sink (a cost).

  There is no single database function every currency change goes through
  (`BezgelorDb.Inventory.modify_currency/3`, `Characters.add_currency/3`,
  `Mail.adjust_credits/2`, account currencies), and the database layer does
  not know *why* the change happened, so the callers that do know emit
  through these helpers right after the write succeeds. Items are emitted by
  `BezgelorWorld.Inventory.commit/2` from the difference between the loaded
  and the saved inventory.

  `reason` names the source or sink; a positive amount stores it as
  `source`, a negative one as `sink`. The reasons in use:

  | Reason | Where |
  |---|---|
  | `:loot` | loot pickups and rolls (`Zone.Loot`) |
  | `:group_kill` | renown paid to a group for a kill (`Zone.GroupRenown`) |
  | `:kill` | Elder Gems paid by a kill's Elder Points (`ElderPoints`) |
  | `:quest`, `:reward` | quest rewards; script rewards (public events, challenges) |
  | `:vendor_buy`, `:vendor_sell`, `:vendor_buyback`, `:vendor` | vendor (currency; items) |
  | `:repair` | vendor repairs |
  | `:conversion` | a creature's Convert window (`ResourceConversion`); account currencies as `resource_conversion` |
  | `:taxi` | taxi flights |
  | `:respec`, `:ability` | AMP / ability tier costs (`Ability.Wallet`) |
  | `:bank_slot` | bank bag slots |
  | `:costume`, `:dye` | costume unlocks and dyes |
  | `:stylist` | appearance changes at a stylist (`Appearance.Stylist`) |
  | `:mail_postage`, `:mail_send`, `:mail`, `:cod` | mail postage, attached credits sent, taken, cash on delivery |
  | `:guild_register` | a guild's (or circle's, community's) registration fee (`Guild.Manager`) |
  | `:trade` | player-to-player trade (items and credits, both directions; `trade_id`, `counterparty_character_id`) |
  | `:admin`, `:gm` | portal grants, GM chat commands |
  | `:destroy`, `:path_reward`, `:account_item` | items |
  """

  alias Bezgelor.Events

  @field_types %{
    gold: 1,
    renown: 2,
    elder_gems: 3,
    crafting_vouchers: 4,
    prestige: 5,
    shade_silver: 6,
    glory: 7,
    cold_cash: 9
  }

  @doc """
  A character currency change. `currency` is a CurrencyType id or a
  `CharacterCurrency` field atom (`:gold`); `balance` the new total if known.
  """
  @spec currency(integer() | nil, integer() | atom(), integer(), integer() | nil, atom(), map()) :: :ok
  def currency(character_id, currency, amount, balance, reason, extra \\ %{})

  def currency(_character_id, _currency, 0, _balance, _reason, _extra), do: :ok

  def currency(character_id, currency, amount, balance, reason, extra) when is_integer(character_id) do
    Events.emit(
      :currency_changed,
      extra
      |> Map.merge(%{character_id: character_id, currency_id: currency_id(currency), amount: amount, balance: balance})
      |> Map.put(direction(amount), reason)
    )
  end

  def currency(_, _, _, _, _, _), do: :ok

  @doc "An account currency change (`BezgelorWorld.Account.Currencies`)."
  @spec account_currency(integer(), integer(), integer(), integer() | nil, term()) :: :ok
  def account_currency(_account_id, _currency_id, 0, _balance, _reason), do: :ok

  def account_currency(account_id, currency_id, amount, balance, reason) do
    Events.emit(
      :currency_changed,
      %{account_id: account_id, character_id: nil, currency_id: currency_id, amount: amount, balance: balance, account: true}
      |> Map.put(direction(amount), reason)
    )
  end

  @doc """
  Item count changes for a character: `deltas` is `[{item_id, delta}]`
  (`BezgelorWorld.Inventory.item_deltas/1`). Gains are `item.acquired` with
  `source: reason`, losses `item.removed` with `sink: reason`.
  """
  @spec items(integer() | nil, [{integer(), integer()}], atom(), map()) :: :ok
  def items(character_id, deltas, reason, extra \\ %{})

  def items(character_id, deltas, reason, extra) when is_integer(character_id) do
    for {item_id, delta} <- deltas, delta != 0 do
      {name, key} = if delta > 0, do: {:item_acquired, :source}, else: {:item_removed, :sink}

      Events.emit(
        name,
        extra
        |> Map.merge(%{character_id: character_id, item_id: item_id, amount: abs(delta), quality: quality(item_id)})
        |> Map.put(key, reason)
      )
    end

    :ok
  end

  def items(_, _, _, _), do: :ok

  defp direction(amount) when amount > 0, do: :source
  defp direction(_), do: :sink

  defp currency_id(id) when is_integer(id), do: id
  defp currency_id(field) when is_atom(field), do: Map.get(@field_types, field, Atom.to_string(field))

  defp quality(item_id) do
    case BezgelorData.Store.get(:items, item_id) do
      {:ok, item} -> Map.get(item, :quality_id)
      _ -> nil
    end
  end
end
