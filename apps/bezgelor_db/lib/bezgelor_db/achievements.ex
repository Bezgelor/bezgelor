defmodule BezgelorDb.Achievements do
  @moduledoc """
  Persistence for character achievements (NexusForever
  `CharacterAchievementModel`: Data0, Data1, DateCompleted).

  The rules (what advances an achievement, what completes it, points,
  rewards) are in `BezgelorWorld.Progress`; this module only stores rows.
  Writes are upserts keyed on `{character_id, achievement_id}`, so a retried
  write is harmless.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.{Achievement, Character}

  @type row :: %{
          required(:achievement_id) => non_neg_integer(),
          required(:data0) => non_neg_integer(),
          required(:data1) => non_neg_integer(),
          required(:date_completed) => DateTime.t() | nil
        }

  @doc "All of a character's achievement rows, by achievement id."
  @spec list(integer()) :: [Achievement.t()]
  def list(character_id) do
    Achievement
    |> where([a], a.character_id == ^character_id)
    |> order_by([a], a.achievement_id)
    |> Repo.all()
  end

  @doc "One achievement row, or nil."
  @spec get(integer(), integer()) :: Achievement.t() | nil
  def get(character_id, achievement_id),
    do: Repo.get_by(Achievement, character_id: character_id, achievement_id: achievement_id)

  @doc "Has the character completed any achievement in this group?"
  @spec completed_any?(integer(), [integer()]) :: boolean()
  def completed_any?(character_id, ids) do
    Repo.exists?(
      from(a in Achievement,
        where:
          a.character_id == ^character_id and a.achievement_id in ^ids and
            not is_nil(a.date_completed)
      )
    )
  end

  @doc """
  Save achievement rows (`row()` maps) in one statement: inserts new ones,
  updates the counters and completion of existing ones.
  """
  @spec save_all(integer(), [row()]) :: :ok
  def save_all(_character_id, []), do: :ok

  def save_all(character_id, rows) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    entries =
      for row <- rows do
        %{
          character_id: character_id,
          achievement_id: row.achievement_id,
          data0: row.data0,
          data1: row.data1,
          date_completed: row[:date_completed] && DateTime.truncate(row.date_completed, :second),
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(Achievement, entries,
      on_conflict: {:replace, [:data0, :data1, :date_completed, :updated_at]},
      conflict_target: [:character_id, :achievement_id]
    )

    :ok
  end

  @doc """
  Save achievements a server module gave the character from another character of its account: the same rows as
  `save_all/2`, marked `source: "account"`. Later `save_all/2` writes keep the mark.
  """
  @spec save_account_grants(integer(), [row()]) :: :ok
  def save_account_grants(_character_id, []), do: :ok

  def save_account_grants(character_id, rows) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    entries =
      for row <- rows do
        %{
          character_id: character_id,
          achievement_id: row.achievement_id,
          data0: row.data0,
          data1: row.data1,
          date_completed: row[:date_completed] && DateTime.truncate(row.date_completed, :second),
          source: "account",
          inserted_at: now,
          updated_at: now
        }
      end

    Repo.insert_all(Achievement, entries,
      on_conflict: {:replace, [:data0, :data1, :date_completed, :source, :updated_at]},
      conflict_target: [:character_id, :achievement_id]
    )

    :ok
  end

  @doc "Forget a character's progress on an achievement (admin revoke). Returns the rows removed."
  @spec delete(integer(), integer()) :: non_neg_integer()
  def delete(character_id, achievement_id) do
    {count, _} =
      Achievement
      |> where([a], a.character_id == ^character_id and a.achievement_id == ^achievement_id)
      |> Repo.delete_all()

    count
  end

  @doc """
  Who completed each achievement first: the earliest completion per
  achievement, oldest first - `%{achievement_id, character_id,
  character_name, date_completed}`. `ids` limits it to those achievements.
  """
  @spec first_completions(keyword()) :: [map()]
  def first_completions(opts \\ []) do
    ids = Keyword.get(opts, :ids)
    limit = Keyword.get(opts, :limit, 100)

    first =
      Achievement
      |> where([a], not is_nil(a.date_completed) and a.source != "account")
      |> then(fn q -> if ids, do: where(q, [a], a.achievement_id in ^ids), else: q end)
      |> distinct([a], a.achievement_id)
      |> order_by([a], asc: a.achievement_id, asc: a.date_completed, asc: a.id)

    from(f in subquery(first),
      join: c in Character,
      on: c.id == f.character_id,
      order_by: [asc: f.date_completed, asc: f.achievement_id],
      limit: ^limit,
      select: %{
        achievement_id: f.achievement_id,
        character_id: f.character_id,
        character_name: c.name,
        date_completed: f.date_completed
      }
    )
    |> Repo.all()
  end

  @doc "Has anyone but `character_id` completed the achievement already (by play: rows an account granted do not count)?"
  @spec completed_by_others?(integer(), integer()) :: boolean()
  def completed_by_others?(character_id, achievement_id) do
    Achievement
    |> where(
      [a],
      a.achievement_id == ^achievement_id and a.character_id != ^character_id and
        not is_nil(a.date_completed) and a.source != "account"
    )
    |> Repo.exists?()
  end

  @doc """
  Completed achievements of every character with their account, by row id, `limit` rows after `after_id`:
  `%{id, account_id, character_id, achievement_id, date_completed}`. Rows an account grant made are left out.
  Read in batches by a module that fills its own table from what is already there.
  """
  @spec completions_after(integer(), pos_integer()) :: [map()]
  def completions_after(after_id, limit) do
    from(a in Achievement,
      join: c in Character,
      on: c.id == a.character_id,
      where: a.id > ^after_id and not is_nil(a.date_completed) and a.source != "account",
      order_by: [asc: a.id],
      limit: ^limit,
      select: %{
        id: a.id,
        account_id: c.account_id,
        character_id: a.character_id,
        achievement_id: a.achievement_id,
        date_completed: a.date_completed
      }
    )
    |> Repo.all()
  end
end
