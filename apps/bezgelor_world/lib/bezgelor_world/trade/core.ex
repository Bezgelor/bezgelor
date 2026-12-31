defmodule BezgelorWorld.Trade.Core do
  @moduledoc """
  One player-to-player trade as a pure state machine. `BezgelorWorld.Trade.Server`
  owns the state, does the database work and the timers, and delivers what each
  function returns:

    * `{:send, :a | :b | :both, packet}` - a packet for the initiator (`:a`),
      the target (`:b`) or both
    * `{:event, name, attrs}` - an event for the stream (`Bezgelor.Events`);
      the server adds the ids
    * `:execute` - both players have committed: run the exchange
      (`BezgelorDb.Trades`) and report with `completed/2` or `refused/3`
    * `{:end, reason}` - the trade is over

  ## The protocol, as the client plays it

  The client's window has one button, Commit, that reads "Accept" once the
  partner has committed (`Trading.lua`), and a Cancel button; there is no
  separate lock message. So the lock-and-accept of the design is: the first
  **Commit** locks that player's offer, and the second player's **Commit**
  accepts it and triggers the exchange. Any change to either offer (an item
  added or removed, money set) unlocks both players (the client clears both
  flags itself on every item and money message; the server sends the matching
  `...UnCommitted` results as well). A second Commit from a committed player
  takes the commit back.

  ## Phases

  `:invited` (the target has the prompt) -> `:open` (the window is up, offers
  change) -> `:closed`. Players are `:a` (the initiator) and `:b` (the target).
  """

  alias BezgelorProtocol.Packets.World.{
    ServerItemError,
    ServerP2PTradeInvite,
    ServerP2PTradeItemRemoved,
    ServerP2PTradeResult,
    ServerP2PTradeUpdateItem,
    ServerP2PTradeUpdateMoney
  }

  defstruct id: nil, phase: :invited, a: nil, b: nil, started_ms: 0, opened_ms: nil

  @type who :: :a | :b
  @type effect :: {:send, who | :both, struct()} | {:event, atom(), map()} | :execute | {:end, atom()}
  @type t :: %__MODULE__{}

  @doc "A new trade from `a` to `b`: `%{character_id, guid, name}` each."
  @spec new(integer(), map(), map(), integer()) :: t()
  def new(id, a, b, now_ms) do
    %__MODULE__{id: id, a: party(a), b: party(b), started_ms: now_ms}
  end

  defp party(info), do: Map.merge(info, %{items: [], credits: 0, committed?: false, next_index: 0})

  @doc "The other player."
  def other(:a), do: :b
  def other(:b), do: :a

  @doc "Which player is `character_id`?"
  @spec who(t(), integer()) :: who() | nil
  def who(%{a: %{character_id: id}}, id), do: :a
  def who(%{b: %{character_id: id}}, id), do: :b
  def who(_, _), do: nil

  @doc "The effects of opening the invite: the target's prompt."
  @spec invite(t()) :: [effect()]
  def invite(state) do
    [{:send, :b, %ServerP2PTradeInvite{inviter_unit_id: state.a.guid}}]
  end

  # -- the invite --------------------------------------------------------------------

  @doc "The target accepted: the window opens for both."
  @spec accept_invite(t(), who(), integer()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def accept_invite(%{phase: :invited} = state, :b, now_ms) do
    {:ok, %{state | phase: :open, opened_ms: now_ms},
     [
       {:send, :both, result(:player_accepted_invite, false)},
       {:event, :trade_started, %{}}
     ]}
  end

  def accept_invite(_state, _who, _now), do: {:error, :not_invited}

  @doc "The target declined: the initiator is told and the trade ends."
  @spec decline_invite(t(), who()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def decline_invite(%{phase: :invited} = state, :b) do
    {:ok, %{state | phase: :closed},
     [
       {:send, :a, result(:player_declined_invite, true)},
       {:event, :trade_declined, %{reason: :declined}},
       {:end, :declined}
     ]}
  end

  def decline_invite(_state, _who), do: {:error, :not_invited}

  # -- the offers --------------------------------------------------------------------

  @doc """
  `who` adds an item. `entry` is `%{guid, item_id, quantity, ...}` (validated
  by the caller: owned, in the bags, tradable). `max_items` is the per-player
  limit.
  """
  @spec add_item(t(), who(), map(), pos_integer()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def add_item(%{phase: :open} = state, who, entry, max_items) do
    party = Map.fetch!(state, who)

    cond do
      Enum.any?(state.a.items ++ state.b.items, &(&1.guid == entry.guid)) -> {:error, :duplicate_item}
      length(party.items) >= max_items -> {:error, :too_many_items}
      true -> {:ok, add(state, who, entry), []} |> unlock_and(&item_update(&1, who, entry))
    end
  end

  def add_item(_state, _who, _entry, _max), do: {:error, :not_open}

  defp add(state, who, entry) do
    party = Map.fetch!(state, who)
    entry = Map.put(entry, :index, party.next_index)
    Map.put(state, who, %{party | items: party.items ++ [entry], next_index: party.next_index + 1})
  end

  defp item_update(state, who, entry) do
    index = Enum.find_value(Map.fetch!(state, who).items, fn i -> if i.guid == entry.guid, do: i.index end)

    [
      {:send, :both,
       %ServerP2PTradeUpdateItem{
         trade_index: index,
         owner_unit_id: Map.fetch!(state, who).guid,
         item_id: entry.item_id,
         item_guid: entry.guid,
         quantity: entry.quantity,
         random_circuit_data: Map.get(entry, :random_circuit_data, 0),
         random_glyph_data: Map.get(entry, :random_glyph_data, 0),
         threshold_data: Map.get(entry, :threshold_data, 0),
         core_item_id: Map.get(entry, :core_item_id, 0),
         microchips: Map.get(entry, :microchips, [0, 0, 0, 0, 0])
       }}
    ]
  end

  @doc "`who` takes an item back."
  @spec remove_item(t(), who(), integer()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def remove_item(%{phase: :open} = state, who, guid) do
    party = Map.fetch!(state, who)

    if Enum.any?(party.items, &(&1.guid == guid)) do
      state = Map.put(state, who, %{party | items: Enum.reject(party.items, &(&1.guid == guid))})
      {:ok, state, []} |> unlock_and(fn _ -> [{:send, :both, %ServerP2PTradeItemRemoved{item_guid: guid}}] end)
    else
      {:error, :not_offered}
    end
  end

  def remove_item(_state, _who, _guid), do: {:error, :not_open}

  @doc "`who` sets the credits they offer (already checked against their balance and the limit)."
  @spec set_credits(t(), who(), non_neg_integer()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def set_credits(%{phase: :open} = state, who, credits) do
    party = Map.fetch!(state, who)

    if party.credits == credits do
      {:ok, state, []}
    else
      state = Map.put(state, who, %{party | credits: credits})

      {:ok, state, []}
      |> unlock_and(fn st ->
        [{:send, :both, %ServerP2PTradeUpdateMoney{unit_id: Map.fetch!(st, who).guid, credits: credits}}]
      end)
    end
  end

  def set_credits(_state, _who, _credits), do: {:error, :not_open}

  # Any change to an offer unlocks both players: the commit flags are cleared and the
  # client is told (before the change itself, so its own clearing agrees).
  defp unlock_and({:ok, state, effects}, change) do
    {state, unlocks} = unlock(state)
    {:ok, state, effects ++ unlocks ++ change.(state)}
  end

  defp unlock(state) do
    unlocks =
      for who <- [:a, :b], Map.fetch!(state, who).committed? do
        {:send, :both, result(committed_code(who, false), false)}
      end

    state =
      state
      |> update_in([Access.key!(:a)], &%{&1 | committed?: false})
      |> update_in([Access.key!(:b)], &%{&1 | committed?: false})

    {state, unlocks}
  end

  # -- committing --------------------------------------------------------------------

  @doc """
  `who` presses Commit. The first press locks their offer; when both are locked
  the exchange runs (`:execute`). A second press takes the commit back. An empty
  trade (no items and no credits on either side) can't be committed.
  """
  @spec commit(t(), who()) :: {:ok, t(), [effect()]} | {:error, atom()}
  def commit(%{phase: :open} = state, who) do
    party = Map.fetch!(state, who)

    cond do
      party.committed? ->
        state = Map.put(state, who, %{party | committed?: false})
        {:ok, state, [{:send, :both, result(committed_code(who, false), false)}]}

      empty?(state) ->
        {:ok, state, [{:send, who, result(:nothing_to_trade, false)}]}

      true ->
        state = Map.put(state, who, %{party | committed?: true})
        effects = [{:send, :both, result(committed_code(who, true), false)}]
        both? = state.a.committed? and state.b.committed?
        {:ok, state, if(both?, do: effects ++ [:execute], else: effects)}
    end
  end

  def commit(_state, _who), do: {:error, :not_open}

  defp empty?(state) do
    state.a.items == [] and state.b.items == [] and state.a.credits == 0 and state.b.credits == 0
  end

  defp committed_code(:a, true), do: :initiator_committed
  defp committed_code(:a, false), do: :initiator_uncommitted
  defp committed_code(:b, true), do: :target_committed
  defp committed_code(:b, false), do: :target_uncommitted

  # -- ending ------------------------------------------------------------------------

  @doc """
  Cancel the trade. `reason` is why (`:cancelled`, `:range`, `:zone_change`,
  `:death`, `:combat`, `:logout`, `:timeout`, `:error`); `by` the player who
  caused it, when a player did (the logging-out player gets no packet).
  """
  @spec cancel(t(), atom(), who() | nil) :: {:ok, t(), [effect()]} | {:error, :closed}
  def cancel(%{phase: :closed}, _reason, _by), do: {:error, :closed}

  def cancel(state, reason, by) do
    recipients =
      case {reason, by} do
        {:logout, who} when who in [:a, :b] -> [other(who)]
        _ -> [:a, :b]
      end

    # A target that never accepted has only the prompt; the cancel closes it.
    code = cancel_code(reason)

    sends = for who <- recipients, do: {:send, who, result(code, true)}

    attrs = %{reason: reason, phase: state.phase}
    attrs = if by, do: Map.put(attrs, :by, by), else: attrs
    event = if state.phase == :invited, do: :trade_declined, else: :trade_cancelled

    {:ok, %{state | phase: :closed}, sends ++ [{:event, event, attrs}, {:end, reason}]}
  end

  defp cancel_code(:logout), do: :player_log_out
  defp cancel_code(reason) when reason in [:range, :zone_change], do: :missing_player
  defp cancel_code(:error), do: :db_failed
  defp cancel_code(_), do: :player_canceled

  # -- the exchange ------------------------------------------------------------------

  @doc "What each player offers, for `BezgelorDb.Trades.execute/3`."
  @spec offers(t()) :: {map(), map()}
  def offers(state) do
    {offer(state.a), offer(state.b)}
  end

  defp offer(party),
    do: %{character_id: party.character_id, item_ids: Enum.map(party.items, & &1.guid), credits: party.credits}

  @doc "The exchange happened: `now_ms` closes the trade."
  @spec completed(t(), integer()) :: {:ok, t(), [effect()]}
  def completed(state, now_ms) do
    {:ok, %{state | phase: :closed},
     [
       {:send, :both, result(:finished_success, true)},
       {:event, :trade_completed,
        %{
          items_out: Enum.map(state.a.items, &[&1.item_id, &1.quantity]),
          items_in: Enum.map(state.b.items, &[&1.item_id, &1.quantity]),
          credits_out: state.a.credits,
          credits_in: state.b.credits,
          duration_s: div(now_ms - (state.opened_ms || state.started_ms), 1000)
        }},
       {:end, :completed}
     ]}
  end

  @doc """
  The exchange was refused and nothing moved. The reasons `BezgelorDb.Trades`
  gives that a player can fix keep the trade open with both players unlocked
  (the offending item or money is taken out of the offer; a full bag is the
  player's to empty, and they're told); anything else cancels it.
  """
  @spec refused(t(), term()) :: {:ok, t(), [effect()]}
  def refused(state, reason) do
    base = {:event, :trade_refused, refusal_attrs(state, reason)}

    case reason do
      {:inventory_full, character_id} ->
        keep_open(state, [base], full_bag_note(state, character_id))

      {:insufficient_funds, character_id} ->
        who = who(state, character_id)
        {:ok, state, effects} = set_credits_force(state, who, 0)
        keep_open(state, [base | effects], [])

      {tag, character_id, item_guid} when tag == :item_missing ->
        drop_item(state, character_id, item_guid, [base])

      {:item_refused, character_id, item_guid, _why} ->
        drop_item(state, character_id, item_guid, [base])

      # A write from elsewhere took a slot at the same moment, or earlier changes of a player are still
      # being written: nothing moved; try again.
      reason when reason in [:conflict, :timeout] ->
        keep_open(state, [base], [])

      _ ->
        {:ok, state, effects} = cancel(state, :error, nil)
        {:ok, state, [base | effects]}
    end
  end

  defp keep_open(state, effects, notes) do
    {state, unlocks} = unlock(state)
    {:ok, state, effects ++ unlocks ++ notes}
  end

  defp full_bag_note(state, character_id) do
    case who(state, character_id) do
      nil -> []
      who -> [{:send, who, %ServerItemError{item_guid: 0, error_code: :item_inventory_full}}]
    end
  end

  defp drop_item(state, character_id, item_guid, effects) do
    case who(state, character_id) do
      nil ->
        {:ok, state, effects}

      who ->
        party = Map.fetch!(state, who)
        state = Map.put(state, who, %{party | items: Enum.reject(party.items, &(&1.guid == item_guid))})
        keep_open(state, effects ++ [{:send, :both, %ServerP2PTradeItemRemoved{item_guid: item_guid}}], [])
    end
  end

  defp set_credits_force(state, who, credits) do
    party = Map.fetch!(state, who)
    state = Map.put(state, who, %{party | credits: credits})
    {:ok, state, [{:send, :both, %ServerP2PTradeUpdateMoney{unit_id: party.guid, credits: credits}}]}
  end

  defp refusal_attrs(state, reason) do
    {tag, blame} =
      case reason do
        {tag, character_id} -> {tag, character_id}
        {tag, character_id, _guid} -> {tag, character_id}
        {tag, character_id, _guid, _why} -> {tag, character_id}
        tag -> {tag, nil}
      end

    attrs = %{reason: tag, phase: state.phase}
    if blame, do: Map.put(attrs, :blame_character_id, blame), else: attrs
  end

  defp result(code, cancelled), do: %ServerP2PTradeResult{result: code, cancelled: cancelled}
end
