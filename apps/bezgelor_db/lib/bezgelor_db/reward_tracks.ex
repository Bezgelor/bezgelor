defmodule BezgelorDb.RewardTracks do
  @moduledoc """
  Reward track progress. Every change is one atomic statement, so two point grants
  at once (a kill and a quest) add up and a reward point can only be claimed once.
  Rules (which tracks exist, costs, prerequisites) are in `BezgelorWorld.Rewards`.
  """

  import Ecto.Query
  import Bitwise

  alias BezgelorDb.Repo
  alias BezgelorDb.Schema.RewardTrackState

  @doc "The rows a character has: its own plus the account-wide ones (without a character, the account-wide ones)."
  @spec list(integer(), integer() | nil) :: [RewardTrackState.t()]
  def list(account_id, nil) do
    RewardTrackState
    |> where([s], s.account_id == ^account_id and is_nil(s.character_id))
    |> order_by([s], s.track_id)
    |> Repo.all()
  end

  def list(account_id, character_id) do
    RewardTrackState
    |> where([s], s.account_id == ^account_id and (is_nil(s.character_id) or s.character_id == ^character_id))
    |> order_by([s], s.track_id)
    |> Repo.all()
  end

  @doc "One row, or nil. `character_id` nil is the account-wide row."
  @spec get(integer(), integer() | nil, integer()) :: RewardTrackState.t() | nil
  def get(account_id, character_id, track_id) do
    RewardTrackState
    |> scope(account_id, character_id)
    |> where([s], s.track_id == ^track_id)
    |> Repo.one()
  end

  @doc "Add points (creating the row), return the new row."
  @spec add_points(integer(), integer() | nil, integer(), pos_integer()) :: RewardTrackState.t()
  def add_points(account_id, character_id, track_id, points) when points > 0 do
    now = now()

    Repo.insert!(
      %RewardTrackState{
        account_id: account_id,
        character_id: character_id,
        track_id: track_id,
        points: points,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [inc: [points: points], set: [updated_at: now]],
      conflict_target: conflict_target(character_id),
      returning: true
    )
  end

  @doc "Make a track active (or not), creating the row."
  @spec set_active(integer(), integer() | nil, integer(), boolean()) :: RewardTrackState.t()
  def set_active(account_id, character_id, track_id, active) do
    now = now()

    Repo.insert!(
      %RewardTrackState{
        account_id: account_id,
        character_id: character_id,
        track_id: track_id,
        active: active,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [set: [active: active, updated_at: now]],
      conflict_target: conflict_target(character_id),
      returning: true
    )
  end

  @doc """
  Claim reward point `index` (0-based): sets the bit only if it is clear (creating the row
  when the track has no stored progress yet, as the Loyalty tiers don't). Returns
  `{:ok, row}` or `{:error, :already_claimed}`. One statement: two claims at once can't
  both succeed.

  `cost` is what the point costs, for a track whose points stand in the row: the statement asks for them too, so a
  claim that was let through before the track started over (`start_over/4`) does not succeed after it.
  """
  @spec claim(integer(), integer() | nil, integer(), non_neg_integer(), non_neg_integer()) ::
          {:ok, RewardTrackState.t()} | {:error, :already_claimed}
  def claim(account_id, character_id, track_id, index, cost \\ 0)

  def claim(account_id, character_id, track_id, index, cost) when cost > 0 do
    bit = 1 <<< index

    {_count, rows} =
      RewardTrackState
      |> scope(account_id, character_id)
      |> where(
        [s],
        s.track_id == ^track_id and s.points >= ^cost and fragment("(? & ?) = 0", s.claimed, ^bit)
      )
      |> select([s], s)
      |> Repo.update_all(inc: [claimed: bit], set: [updated_at: now()])

    case rows do
      [row] -> {:ok, row}
      _ -> {:error, :already_claimed}
    end
  end

  def claim(account_id, character_id, track_id, index, _cost) do
    bit = 1 <<< index
    now = now()

    only_if_clear =
      from(s in RewardTrackState,
        where: fragment("(? & ?) = 0", s.claimed, ^bit),
        update: [inc: [claimed: ^bit], set: [updated_at: ^now]]
      )

    {count, rows} =
      Repo.insert_all(
        RewardTrackState,
        [
          %{
            account_id: account_id,
            character_id: character_id,
            track_id: track_id,
            points: 0,
            claimed: bit,
            active: false,
            inserted_at: now,
            updated_at: now
          }
        ],
        on_conflict: only_if_clear,
        conflict_target: conflict_target(character_id),
        returning: true
      )

    case {count, rows} do
      {1, [row]} -> {:ok, row}
      _ -> {:error, :already_claimed}
    end
  end

  @doc """
  Begin a track again: its points and claims go back to 0, if every bit of `all` is claimed. One statement, so it
  happens once. Returns the new row, or `:unfinished`.
  """
  @spec start_over(integer(), integer() | nil, integer(), pos_integer()) ::
          {:ok, RewardTrackState.t()} | :unfinished
  def start_over(account_id, character_id, track_id, all) when all > 0 do
    {_count, rows} =
      RewardTrackState
      |> scope(account_id, character_id)
      |> where([s], s.track_id == ^track_id and fragment("(? & ?) = ?", s.claimed, ^all, ^all))
      |> select([s], s)
      |> Repo.update_all(set: [points: 0, claimed: 0, updated_at: now()])

    case rows do
      [row] -> {:ok, row}
      _ -> :unfinished
    end
  end

  @doc "Set points directly (admin)."
  @spec set_points(integer(), integer() | nil, integer(), non_neg_integer()) :: RewardTrackState.t()
  def set_points(account_id, character_id, track_id, points) do
    now = now()

    Repo.insert!(
      %RewardTrackState{
        account_id: account_id,
        character_id: character_id,
        track_id: track_id,
        points: points,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [set: [points: points, updated_at: now]],
      conflict_target: conflict_target(character_id),
      returning: true
    )
  end

  @doc "Forget a track's progress (admin)."
  @spec reset(integer(), integer() | nil, integer()) :: :ok
  def reset(account_id, character_id, track_id) do
    RewardTrackState |> scope(account_id, character_id) |> where([s], s.track_id == ^track_id) |> Repo.delete_all()
    :ok
  end

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)

  defp scope(query, account_id, nil), do: where(query, [s], s.account_id == ^account_id and is_nil(s.character_id))

  defp scope(query, account_id, character_id),
    do: where(query, [s], s.account_id == ^account_id and s.character_id == ^character_id)

  defp conflict_target(nil), do: {:unsafe_fragment, "(account_id, track_id) WHERE character_id IS NULL"}
  defp conflict_target(_), do: {:unsafe_fragment, "(character_id, track_id) WHERE character_id IS NOT NULL"}
end
