defmodule BezgelorWorld.Quest.DbStore do
  @moduledoc """
  `BezgelorWorld.Quest.Store` on the database (`BezgelorDb.Quests`,
  `BezgelorDb.Characters`). Database errors are logged, not raised: they
  must not take down the zone instance that owns the player.

  Quest progress and experience are written behind (`BezgelorDb.WriteBehind`,
  tags `:quests` and `:character`): the zone tells the client at once and the
  character's writer persists in order, retrying a failed write. A quest
  state and the experience are "latest value" writes (keys `{:quest, id}` and
  `:experience`), so a burst of kills writes the last value once. Inside a
  turn-in's transaction (`Zone.PlayerQuests`, `:quest_tx`; it runs on the
  character's writer, `Zone.PendingSaves`) every write is made at once, after
  the queued ones, so the transaction can roll it back.
  `load/1` waits for the queued writes first (a zone change reloads the quest
  log from here).
  """
  @behaviour BezgelorWorld.Quest.Store

  alias BezgelorDb.{Characters, Quests, WriteBehind}
  alias BezgelorWorld.Quest.QuestLog

  require Logger

  @db_states %{1 => :accepted, 2 => :complete, 4 => :failed, 5 => :mentioned, 7 => :ignored}
  @states Map.new(@db_states, fn {k, v} -> {v, k} end)

  @doc "Writes can be undone together: a turn-in runs in one database transaction."
  def transactional?, do: true

  @impl true
  def load(character_id) do
    WriteBehind.flush(character_id, [:quests])

    active =
      for row <- Quests.get_active_quests(character_id) ++ inactive(character_id) do
        progress = row.progress || %{}

        entries = Enum.sort_by(progress["objectives"] || [], & &1["index"])
        objectives = Enum.map(entries, &(&1["current"] || 0))

        %{
          id: row.quest_id,
          state: Map.get(@states, row.state, 1),
          flags: progress["state_flags"] || 0,
          objectives: objectives,
          reset: nil
        }
        |> put_used(progress["used_units"])
        |> put_drawn(progress["drawn"])
        |> put_checklist(entries)
      end

    # Taking a repeatable quest again keeps its history. Don't let the old completion
    # overwrite the new Accepted or Achieved attempt when QuestLog.new/1 indexes by id.
    retaken =
      for %{id: id, state: state} <- active,
          state in [1, 2],
          {:ok, info} <- [BezgelorWorld.Quest.Info.get(id)],
          BezgelorWorld.Quest.Info.take_again?(info),
          into: MapSet.new(),
          do: id

    completed =
      for history <- Quests.get_history(character_id), history.quest_id not in retaken do
        completed_at = history.last_completion || history.completed_at

        reset =
          case BezgelorWorld.Quest.Info.get(history.quest_id) do
            {:ok, info} when not is_nil(completed_at) ->
              QuestLog.next_reset(BezgelorWorld.Quest.Info.repeat_period(info), completed_at)

            _ ->
              nil
          end

        %{id: history.quest_id, state: 3, flags: 0, objectives: [], reset: reset}
      end

    active ++ completed
  rescue
    error ->
      Logger.error(
        "Could not load quests for character #{character_id}: #{Exception.message(error)}"
      )

      []
  end

  # `{objective_id, unit_key}` of the quest log: a unit key is a Creature2 id with the
  # spawn's position (`BezgelorWorld.Zone.Instance`, stable across sessions), a plain unit id
  # (tests), or the home a housing step was done at (`{:residence, id, :visited}`,
  # `BezgelorWorld.Zone.PlayerQuests.residence_acted/3`). The home has a form of its own so
  # that it means the same home after a relog as within a session: the same home must not
  # count again, and its key must not read as a unit with a respawn period
  # (`QuestLog.ref_key/1`).
  # "t" is when the record was made (wall-clock ms: it must mean the same after a
  # relog or a server restart); a record without it counts as long expired.
  defp encode_used({objective_id, {creature_id, [_ | _] = key}, at}),
    do: %{"o" => objective_id, "c" => creature_id, "p" => key, "t" => at}

  defp encode_used({objective_id, {:residence, residence_id, _tag}, at}),
    do: %{"o" => objective_id, "r" => residence_id, "t" => at}

  defp encode_used({objective_id, unit_id, at}), do: %{"o" => objective_id, "u" => unit_id, "t" => at}

  defp put_used(quest, [_ | _] = rows) do
    used =
      for %{"o" => o} = row <- rows do
        at = row["t"] || 0

        case row do
          %{"c" => c, "p" => p} -> {o, {c, p}, at}
          %{"r" => r} -> {o, {:residence, r, :visited}, at}
          %{"u" => u} -> {o, u, at}
        end
      end

    Map.put(quest, :used_units, used)
  end

  defp put_used(quest, _), do: quest

  # The QuestObjective row a work order names (`Tradeskills.WorkOrders`).
  defp put_drawn(quest, row) when is_integer(row), do: Map.put(quest, :drawn, row)
  defp put_drawn(quest, _), do: quest

  # The checklist bits of the units that advanced an objective (`QuestLog.wire_progress/3`).
  defp put_checklist(quest, entries) do
    case for(%{"index" => i, "checklist" => mask} <- entries, is_integer(mask), into: %{}, do: {i, mask}) do
      empty when map_size(empty) == 0 -> quest
      checklist -> Map.put(quest, :checklist, checklist)
    end
  end

  # Botched, Mentioned and Ignored quests.
  defp inactive(character_id) do
    import Ecto.Query

    BezgelorDb.Schema.Quest
    |> where([q], q.character_id == ^character_id and q.state in [:failed, :mentioned, :ignored])
    |> BezgelorDb.Repo.all()
  end

  @impl true
  def save_quest(character_id, quest) do
    case Map.fetch(@db_states, quest.state) do
      {:ok, state} ->
        used = quest |> Map.get(:used_units, []) |> Enum.map(&encode_used/1)
        checklist = Map.get(quest, :checklist, %{})
        drawn = Map.get(quest, :drawn)

        write(character_id, :quests, "save quest #{quest.id}", {:quest, quest.id}, fn ->
          Quests.save_quest_state(
            character_id,
            quest.id,
            state,
            quest.objectives,
            quest.flags,
            used,
            checklist,
            drawn
          )
        end)

      :error ->
        :ok
    end
  end

  @impl true
  def delete_quest(character_id, quest_id),
    do: write(character_id, :quests, "delete quest #{quest_id}", nil, fn -> Quests.delete_quest(character_id, quest_id) end)

  @impl true
  def complete_quest(character_id, quest),
    do: write(character_id, :quests, "complete quest #{quest.id}", nil, fn -> Quests.complete_quest(character_id, quest.id) end)

  @impl true
  def forget_quests(character_id, quest_ids),
    do:
      write(character_id, :quests, "forget quests #{inspect(quest_ids)}", nil, fn ->
        Quests.forget_quests(character_id, quest_ids)
      end)

  @impl true
  def save_experience(character_id, total_xp, level, rest_bonus_xp),
    do:
      write(character_id, :character, "save experience", :experience, fn ->
        Characters.set_experience(character_id, total_xp, level, rest_bonus_xp)
      end)

  # Behind (queued on the character's writer) outside a transaction; inside one
  # (a turn-in), now, after what is queued, so it rolls back with the rest.
  defp write(character_id, tag, what, key, fun) do
    if Process.get(:quest_tx) || BezgelorDb.Repo.in_transaction?() || not is_integer(character_id) do
      if is_integer(character_id), do: WriteBehind.flush(character_id, [tag])
      safely(what, fun)
    else
      WriteBehind.enqueue(character_id, tag, fun, key: key, what: what)
    end
  end

  # Every CurrencyType with a CharacterCurrency column (`BezgelorDb.Inventory.currency_field/1`: 1 Credits,
  # 2 Renown, 3 Elder Gems, 4 Crafting Vouchers, 5 Prestige, 6 Shade's Eve silver, 7 Glory, 9 ColdCash). The
  # work orders pay Crafting Vouchers, which this store once refused, undoing the whole turn-in.
  @impl true
  def add_currency(character_id, currency_type, amount) do
    case BezgelorDb.Inventory.currency_field(currency_type) do
      nil ->
        {:error, {:unsupported_currency, currency_type}}

      field ->
        case Characters.add_currency(character_id, field, amount) do
          {:ok, currency} -> {:ok, Map.fetch!(currency, field)}
          error -> error
        end
    end
  rescue
    error -> {:error, Exception.message(error)}
  end

  # Account currencies (quest reward type 7) go through the account layer, which
  # writes the balance and a transaction row and builds ServerAccountCurrencyGrant.
  @impl true
  def add_account_currency(account_id, currency_id, amount, details) do
    {reason, details} = Map.pop(details, :reason, "quest")

    BezgelorWorld.Account.Currencies.grant(account_id, currency_id, amount, reason,
      details: details
    )
  rescue
    error -> {:error, Exception.message(error)}
  end

  # Errors are logged, not raised, so a failed write doesn't take the zone down;
  # inside a turn-in (`Zone.PlayerQuests.complete/5` sets :quest_tx) they are
  # raised instead, which rolls the turn-in's transaction back.
  defp safely(what, fun) do
    case fun.() do
      {:error, reason} ->
        Logger.error("Quest store: could not #{what}: #{inspect(reason)}")
        if Process.get(:quest_tx), do: raise("could not #{what}: #{inspect(reason)}")

      _ ->
        :ok
    end

    :ok
  rescue
    error ->
      Logger.error("Quest store: could not #{what}: #{Exception.message(error)}")
      if Process.get(:quest_tx), do: reraise(error, __STACKTRACE__)
      :ok
  end
end
