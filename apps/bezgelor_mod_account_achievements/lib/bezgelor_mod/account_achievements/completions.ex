defmodule BezgelorMod.AccountAchievements.Completions do
  @moduledoc "The module's table: what each account has completed."

  import Ecto.Query

  alias BezgelorDb.Repo
  alias BezgelorMod.AccountAchievements.Completion

  @doc "Record a completion; the first one for the account and achievement stays (insert, on conflict nothing)."
  @spec record(integer(), integer(), integer(), DateTime.t()) :: :ok
  def record(account_id, achievement_id, character_id, at) do
    insert_all([entry(account_id, achievement_id, character_id, at)])
  end

  @doc "Record many completions of one batch (`{account, achievement, character, at}`); the earliest of a pair wins."
  @spec record_all([{integer(), integer(), integer(), DateTime.t()}]) :: :ok
  def record_all(rows) do
    rows
    |> Enum.sort_by(&elem(&1, 3), DateTime)
    |> Enum.uniq_by(fn {account, achievement, _, _} -> {account, achievement} end)
    |> Enum.map(fn {a, i, c, t} -> entry(a, i, c, t) end)
    |> insert_all()
  end

  @doc "The account's completions, oldest first."
  @spec for_account(integer()) :: [Completion.t()]
  def for_account(account_id) do
    Repo.all(
      from(c in Completion,
        where: c.account_id == ^account_id,
        order_by: [asc: c.completed_at, asc: c.achievement_id]
      )
    )
  end

  defp entry(account_id, achievement_id, character_id, at) do
    %{
      account_id: account_id,
      achievement_id: achievement_id,
      first_character_id: character_id,
      completed_at: DateTime.truncate(at, :second)
    }
  end

  defp insert_all([]), do: :ok

  defp insert_all(entries) do
    Repo.insert_all(Completion, entries,
      on_conflict: :nothing,
      conflict_target: [:account_id, :achievement_id]
    )

    :ok
  end
end
