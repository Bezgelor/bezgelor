defmodule BezgelorWorld.Progress.Achievements do
  @moduledoc """
  A character's achievement progress (pure; NexusForever
  `BaseAchievementManager` / `Achievement`), driven by the criteria in
  `BezgelorData.AchievementIndex`.

  The state is `%{rows: %{achievement_id => row}}` with
  `row = %{data0, data1, completed_at}`: exactly the fields of the client's
  Achievement structure (`BezgelorProtocol.Packets.World.ServerAchievementList`).

    * a **count** achievement adds to `data0` and completes at its `value`
      (NexusForever `Data0 += count`; here it stops at `value`);
    * a **checklist** achievement sets one bit per AchievementChecklist row
      (bit < 32 in `data0`, the rest in `data1`) and completes when enough rows
      are set: all of them, or `value` of them when `value` is between 2 and
      the number of rows ("find and complete 15 quests in Algoroc", 27 rows).
      NexusForever only completes on all rows; that cannot be right for the
      rows of "15 of 27" (designed, see designed-values.md);
    * a **reach** achievement follows a level the event reports (character
      level, path level, titles owned) and completes when it reaches `value`.

  An achievement's `prerequisite_ids` (the faction filter on almost every
  achievement, path filters, ...) must all be met for an event to count; a
  checklist row's own prerequisites too. NexusForever checks the
  achievement-level prerequisites only for non-checklist achievements; here
  every style does (a Dominion player's quest must not tick an Exile
  checklist).

  Nothing here talks to the database or the client: functions return the new
  state and the changes (`t:change/0`) for the tracker to persist and send.
  """

  alias BezgelorData.{AchievementIndex, AchievementTypes, Store}

  import Bitwise

  @type row :: %{data0: non_neg_integer(), data1: non_neg_integer(), completed_at: DateTime.t() | nil}
  @type t :: %{rows: %{non_neg_integer() => row()}}
  @type change :: %{
          id: non_neg_integer(),
          row: row(),
          def: map(),
          completed?: boolean()
        }

  # A probe is what an event is about: `{kind, object_id, alt, amount}`.
  @type probe :: {atom(), non_neg_integer(), non_neg_integer(), non_neg_integer()}

  @doc "A state from stored rows (`%{achievement_id, data0, data1, date_completed}`)."
  @spec new([map()]) :: t()
  def new(rows) do
    %{
      rows:
        Map.new(rows, fn r ->
          {r.achievement_id,
           %{data0: r.data0, data1: r.data1, completed_at: Map.get(r, :date_completed)}}
        end)
    }
  end

  @doc "Rows for the database."
  @spec rows(t()) :: [map()]
  def rows(state) do
    for {id, r} <- Enum.sort(state.rows), do: stored_entry(id, r)
  end

  @doc "The row for the database."
  @spec stored_entry(non_neg_integer(), row()) :: map()
  def stored_entry(id, row),
    do: %{
      achievement_id: id,
      data0: row.data0,
      data1: row.data1,
      date_completed: row.completed_at
    }

  @doc """
  The row for the client (`ServerAchievementList` entry). "You found and completed 15 quests in Celestion" is a number
  to the client, so it gets the number of quests, not their bits (`told`, `BezgelorData.AchievementTypes`).
  """
  @spec client_entry(non_neg_integer(), row()) :: map()
  def client_entry(id, row) do
    case AchievementIndex.definition(id) do
      %{told: :number} = definition ->
        {have, need} = progress_of(row, definition)
        stored_entry(id, %{row | data0: min(have, need), data1: 0})

      _ ->
        stored_entry(id, row)
    end
  end

  @doc """
  The rows the client is told, lower tiers first: all of them, or those of `ids`.

  A chain of tiers (`achievementIdParentTier`: 100, 250, 1000 kills) counts on every tier here, but
  the client expects the current one only. It shows the count of the tier below for a tier without
  one (GetNumCompleted, 0x14048c3d0), and its Achievements window raises a Lua error when the first
  tier is updated after a higher one (#2170). So an unfinished tier waits while the tier below it is
  counting.
  """
  @spec client_entries(t(), [non_neg_integer()] | nil) :: [map()]
  def client_entries(state, ids \\ nil) do
    (ids || Map.keys(state.rows))
    |> Enum.filter(&(completed?(state, &1) or not counting?(state, lower_tier(&1))))
    |> Enum.sort_by(&{tiers_below(&1), &1})
    |> Enum.map(&client_entry(&1, Map.fetch!(state.rows, &1)))
  end

  defp counting?(state, id), do: match?(%{completed_at: nil}, Map.get(state.rows, id))

  # The achievement id of the tier below, 0 for a first tier or an achievement without tiers.
  defp lower_tier(id) do
    case Store.get_achievement(id) do
      {:ok, a} -> Map.get(a, :achievementIdParentTier, 0)
      :error -> 0
    end
  end

  defp tiers_below(id) do
    case lower_tier(id) do
      0 -> 0
      lower -> 1 + tiers_below(lower)
    end
  end

  @doc "Has the achievement been completed?"
  @spec completed?(t(), non_neg_integer()) :: boolean()
  def completed?(state, id), do: match?(%{completed_at: %DateTime{}}, Map.get(state.rows, id))

  @doc "Ids of the completed achievements."
  @spec completed_ids(t()) :: [non_neg_integer()]
  def completed_ids(state) do
    for({id, %{completed_at: %DateTime{}}} <- state.rows, do: id) |> Enum.sort()
  end

  @doc "Achievement points of everything completed (NexusForever `AchievementPoints`)."
  @spec points(t()) :: non_neg_integer()
  def points(state) do
    state |> completed_ids() |> Enum.map(&points_of/1) |> Enum.sum()
  end

  @doc "Points an achievement is worth (Achievement.tbl `achievementPointEnum`)."
  @spec points_of(non_neg_integer()) :: non_neg_integer()
  def points_of(id) do
    case Store.get_achievement(id) do
      {:ok, a} -> AchievementTypes.points_for_enum(Map.get(a, :achievementPointEnum, 0))
      :error -> 0
    end
  end

  @doc """
  Apply the probes of one event. `meets?` answers prerequisite ids. Returns
  the new state and a change per achievement whose row changed, in achievement
  id order.
  """
  @spec apply_probes(t(), [probe()], (non_neg_integer() -> boolean()), DateTime.t(), :player | :guild) ::
          {t(), [change()]}
  def apply_probes(state, probes, meets?, now, scope \\ :player) do
    probes
    |> Enum.flat_map(fn {kind, object_id, alt, amount} ->
      entries =
        if scope == :guild,
          do: AchievementIndex.guild_lookup(kind, object_id),
          else: AchievementIndex.lookup(kind, object_id)

      for entry <- entries, do: {entry, alt, amount}
    end)
    |> Enum.reduce({state, %{}}, fn {entry, alt, amount}, {state, changed} ->
      case advance(state, entry, alt, amount, meets?, now) do
        {state, nil} -> {state, changed}
        {state, change} -> {state, Map.put(changed, change.id, change)}
      end
    end)
    |> then(fn {state, changed} ->
      # the last change per achievement carries its final row
      {state, changed |> Map.values() |> Enum.sort_by(& &1.id) |> Enum.map(&refresh(state, &1))}
    end)
  end

  defp refresh(state, change), do: %{change | row: Map.fetch!(state.rows, change.id)}

  defp advance(state, %{def: definition, row: checklist_row}, alt, amount, meets?, now) do
    row = Map.get(state.rows, definition.id, %{data0: 0, data1: 0, completed_at: nil})

    cond do
      row.completed_at != nil -> {state, nil}
      not alt_matches?(definition, checklist_row, alt) -> {state, nil}
      not Enum.all?(definition.prerequisite_ids, meets?) -> {state, nil}
      checklist_row && not Enum.all?(checklist_row.prerequisite_ids, meets?) -> {state, nil}
      true -> progress(state, definition, checklist_row, row, amount, now)
    end
  end

  defp alt_matches?(definition, checklist_row, alt) do
    required = if checklist_row, do: checklist_row.object_id_alt, else: definition.object_id_alt

    case definition.alt do
      :at_least -> alt >= required
      :equal -> required == 0 or required == alt
    end
  end

  defp progress(state, %{style: :count} = definition, nil, row, amount, now) do
    need = max(definition.value, 1)
    data0 = min(row.data0 + amount, need)
    save(state, definition, row, %{row | data0: data0}, data0 >= need, now)
  end

  # a counter over the objects of the checklist rows
  defp progress(state, %{style: :checklist_count} = definition, _checklist_row, row, amount, now) do
    need = max(definition.value, 1)
    data0 = min(row.data0 + amount, need)
    save(state, definition, row, %{row | data0: data0}, data0 >= need, now)
  end

  defp progress(state, %{style: :reach} = definition, nil, row, amount, now) do
    need = max(definition.value, 1)
    data0 = max(row.data0, min(amount, need))
    save(state, definition, row, %{row | data0: data0}, amount >= need, now)
  end

  # What the row had is replaced: rows of type 137 counted another currency before 1.2.14 (GitHub #3930).
  defp progress(state, %{style: :total} = definition, nil, row, amount, now) do
    need = max(definition.value, 1)
    save(state, definition, row, %{row | data0: min(amount, need)}, amount >= need, now)
  end

  defp progress(state, %{style: :checklist} = definition, checklist_row, row, _amount, now) do
    updated = set_bit(row, checklist_row.bit)
    save(state, definition, row, updated, bits_set(updated, definition) >= needed(definition), now)
  end

  # no change: nothing to report
  defp save(state, _definition, row, row, false, _now), do: {state, nil}

  defp save(state, definition, _row, updated, complete?, now) do
    updated = if complete?, do: %{updated | completed_at: now}, else: updated
    state = put_in(state.rows[definition.id], updated)
    {state, %{id: definition.id, row: updated, def: definition, completed?: complete?}}
  end

  @doc """
  Rows an achievement needs set: all of its checklist rows, or `value` of them
  when `value` is between 2 and the number of rows. In the data `value` 0 or 1
  (or more than there are rows) goes with "complete each ..." / "the whole
  episode" achievements; 2 to N-1 with "find and complete 15 quests" (27 rows).
  """
  @spec needed(map()) :: non_neg_integer()
  def needed(%{checklist: rows, value: value}) do
    count = length(rows)
    if value >= 2 and value <= count, do: value, else: count
  end

  @doc "How many of an achievement's checklist rows are set."
  @spec bits_set(row(), map()) :: non_neg_integer()
  def bits_set(row, %{checklist: rows}) do
    Enum.count(rows, fn r -> bit_set?(row, r.bit) end)
  end

  defp set_bit(row, bit) when bit < 32, do: %{row | data0: row.data0 ||| 1 <<< bit}
  defp set_bit(row, bit), do: %{row | data1: row.data1 ||| 1 <<< (bit - 32)}

  defp bit_set?(row, bit) when bit < 32, do: (row.data0 &&& 1 <<< bit) != 0
  defp bit_set?(row, bit), do: (row.data1 &&& 1 <<< (bit - 32)) != 0

  @doc """
  Progress as `{have, need}` for display: the counter, or rows set.
  """
  @spec progress_of(row() | nil, map()) :: {non_neg_integer(), non_neg_integer()}
  def progress_of(row, %{style: :checklist} = definition),
    do: {if(row, do: bits_set(row, definition), else: 0), needed(definition)}

  def progress_of(row, definition), do: {if(row, do: row.data0, else: 0), max(definition.value, 1)}

  @doc """
  Complete an achievement regardless of its criteria (NexusForever
  `GrantAchievement`; GM and portal grants): the counter at `value`, or every
  checklist bit set. Returns `{state, change}` or `{state, {:error, reason}}`
  (`:unknown` for an id not in Achievement.tbl, `:already_complete`).
  """
  @spec grant(t(), non_neg_integer(), DateTime.t()) :: {t(), change() | {:error, atom()}}
  def grant(state, id, now) do
    with {:ok, a} <- fetch(id),
         false <- completed?(state, id) do
      definition = AchievementIndex.definition(id) || AchievementIndex.definition_for_row(a)
      row = Map.get(state.rows, id, %{data0: 0, data1: 0, completed_at: nil})

      row =
        case definition.checklist do
          _ when definition.style == :checklist_count -> %{row | data0: max(definition.value, 1)}
          [] -> %{row | data0: max(definition.value, 1)}
          rows -> Enum.reduce(rows, row, fn r, acc -> set_bit(acc, r.bit) end)
        end

      row = %{row | completed_at: now}
      {put_in(state.rows[id], row), %{id: id, row: row, def: definition, completed?: true}}
    else
      :error -> {state, {:error, :unknown}}
      true -> {state, {:error, :already_complete}}
    end
  end

  @doc "Forget an achievement (portal revoke). Returns `{state, true | false}` (whether there was a row)."
  @spec revoke(t(), non_neg_integer()) :: {t(), boolean()}
  def revoke(state, id) do
    case Map.pop(state.rows, id) do
      {nil, _} -> {state, false}
      {_row, rows} -> {%{state | rows: rows}, true}
    end
  end

  @doc """
  Set an achievement's stored counter (portal edit); completes it if that
  reaches the target. Returns `{state, change}`.
  """
  @spec set_progress(t(), non_neg_integer(), non_neg_integer(), DateTime.t()) ::
          {t(), change() | {:error, atom()}}
  def set_progress(state, id, data0, now) do
    case fetch(id) do
      :error ->
        {state, {:error, :unknown}}

      {:ok, a} ->
        definition = AchievementIndex.definition(id) || AchievementIndex.definition_for_row(a)
        row = Map.get(state.rows, id, %{data0: 0, data1: 0, completed_at: nil})
        updated = %{row | data0: data0}

        done? =
          row.completed_at == nil and
            if definition.style == :checklist,
              do: bits_set(updated, definition) >= needed(definition),
              else: data0 >= max(definition.value, 1)

        updated = if done?, do: %{updated | completed_at: now}, else: updated
        {put_in(state.rows[id], updated), %{id: id, row: updated, def: definition, completed?: done?}}
    end
  end

  defp fetch(id), do: Store.get_achievement(id)
end
