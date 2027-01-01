defmodule BezgelorDb.DailyLogins do
  @moduledoc """
  The daily login reward's counters (`account_daily_logins`). A calendar day (UTC) is
  counted once per account, however many times it logs in that day: `record/2` is one
  atomic upsert guarded by the stored date, so two characters entering the world at
  the same moment can't count the day twice.
  """

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.AccountDailyLogin

  @doc "The row, or nil for an account that never logged in since the feature."
  @spec get(integer()) :: AccountDailyLogin.t() | nil
  def get(account_id), do: Repo.get(AccountDailyLogin, account_id)

  @doc """
  Count `today` for the account if it hasn't been counted. Returns `{:new_day, row}`
  or `{:same_day, row}`.
  """
  @spec record(integer(), Date.t()) :: {:new_day | :same_day, AccountDailyLogin.t()}
  def record(account_id, %Date{} = today) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.insert_all(
      AccountDailyLogin,
      [%{account_id: account_id, total_days: 0, streak_days: 0, claimed_through: 0, inserted_at: now, updated_at: now}],
      on_conflict: :nothing,
      conflict_target: :account_id
    )

    yesterday = Date.add(today, -1)

    {n, rows} =
      from(l in AccountDailyLogin,
        where: l.account_id == ^account_id and (is_nil(l.last_login_on) or l.last_login_on < ^today),
        select: l,
        update: [
          set: [
            total_days: fragment("? + 1", l.total_days),
            streak_days: fragment("CASE WHEN ? = ? THEN ? + 1 ELSE 1 END", l.last_login_on, ^yesterday, l.streak_days),
            last_login_on: ^today,
            updated_at: ^now
          ]
        ]
      )
      |> Repo.update_all([])

    case {n, rows} do
      {1, [row]} -> {:new_day, row}
      _ -> {:same_day, get(account_id)}
    end
  end

  @doc """
  Claim every unclaimed day up to `max_day`: sets `claimed_through` only if it is
  still what was read, and returns `{:ok, from_day, to_day}` (days `from_day..to_day`
  are now claimed) or `{:error, :nothing_to_claim}`. The caller stores the days' rewards in
  the same transaction, so rewards that can't be stored leave the days unclaimed
  (`BezgelorWorld.Rewards.DailyLogin.claim/1`).
  """
  @spec claim(integer(), pos_integer()) :: {:ok, pos_integer(), pos_integer()} | {:error, :nothing_to_claim}
  def claim(account_id, max_day) do
    with %AccountDailyLogin{} = row <- get(account_id),
         target = min(row.total_days, max_day),
         true <- target > row.claimed_through,
         {1, _} <-
           from(l in AccountDailyLogin, where: l.account_id == ^account_id and l.claimed_through == ^row.claimed_through)
           |> Repo.update_all(set: [claimed_through: target, updated_at: DateTime.utc_now() |> DateTime.truncate(:second)]) do
      {:ok, row.claimed_through + 1, target}
    else
      _ -> {:error, :nothing_to_claim}
    end
  end

  @doc "Set the counters (admin and GM tools): total_days, streak_days, claimed_through, last_login_on."
  @spec set(integer(), map()) :: AccountDailyLogin.t()
  def set(account_id, attrs) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)
    row = get(account_id) || Repo.insert!(%AccountDailyLogin{account_id: account_id, inserted_at: now, updated_at: now})

    row
    |> Ecto.Changeset.cast(attrs, [:total_days, :streak_days, :claimed_through, :last_login_on])
    |> Repo.update!()
  end
end
