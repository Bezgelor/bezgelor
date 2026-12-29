defmodule BezgelorWorld.Account.GiveBack do
  @moduledoc """
  Gives an account back, once, the Multi-Claim account items it was given and no longer holds. Our own repair,
  nothing retail did (`docs/design/designed-values.md`): until these items stayed when taken
  (`BezgelorWorld.Account.Items`), the first character to take one deleted it for every other.

  It runs when the character list is asked for, before anything is sent, and does an account only once
  (`BezgelorDb.MultiClaimGiveBacks`). At that moment the version that deleted the items is gone. A migration
  would run beside it, and going over all accounts at the start would hold the server up for those who never
  come back.

  What an account was given, by what the server still knows:

    * **the daily login:** every day up to `claimed_through`, by DailyLoginRewards.tbl;
    * **the store:** the account items of the completed purchases it made for itself and of the gifts it got;
    * **the Cosmic Rewards:** every claimed point of the account's reward tracks. A point where the table
      leaves more than one possible reward is skipped, as only the claimed point is remembered.

  An item from a decor chest or from staff left no record and can't be told. One row per item is given, however
  often it was given before, for the whole account.

  A failure never costs the player the character list: it is logged, nothing is saved, and the next character
  list tries again. The same goes when the game's tables are not loaded, as then nothing would be found and the
  account would still count as done.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorDb.MultiClaimGiveBacks
  alias BezgelorWorld.Account.Items
  alias BezgelorWorld.Rewards.{DailyLogin, TrackRules}

  require Logger

  @doc "Give the account its lost Multi-Claim items back if that wasn't done: the ids given now."
  @spec once(integer()) :: [integer()]
  def once(account_id) do
    case MultiClaimGiveBacks.once(account_id, &given/1) do
      {:ok, []} ->
        []

      {:ok, ids} ->
        Logger.info("[AccountItem] gave back #{length(ids)} lost Multi-Claim items: #{inspect(ids, limit: :infinity)}",
          account_id: account_id
        )

        ids

      :already_done ->
        []

      {:error, reason} ->
        failed(account_id, inspect(reason))
    end
  rescue
    error -> failed(account_id, Exception.message(error))
  catch
    :exit, reason -> failed(account_id, "exit " <> inspect(reason))
  end

  defp failed(account_id, detail) do
    Logger.error("[AccountItem] giving back the lost Multi-Claim items failed, the next login tries again: #{detail}",
      account_id: account_id
    )

    []
  end

  @doc "The Multi-Claim account items that `records` say an account was given."
  @spec given(MultiClaimGiveBacks.records()) :: [integer()]
  def given(records) do
    days = DailyLogin.rewards()
    tracks = TrackRules.tracks()

    if days == %{} or tracks == %{}, do: raise("the reward tables are not loaded")

    from_days = for {day, reward} <- days, day <= records.claimed_days, do: reward.account_item_id
    from_tracks = Enum.flat_map(records.claimed_tracks, fn {id, claimed} -> claimed_rewards(tracks[id], claimed) end)

    (from_days ++ records.bought ++ from_tracks)
    |> Enum.sort()
    |> Enum.filter(&multi_claim?/1)
  end

  defp claimed_rewards(nil, _claimed), do: []

  defp claimed_rewards(track, claimed) do
    for {index, [%{choices: [%{type: 1, id: id}]}]} <- track.rows, (claimed &&& 1 <<< index) != 0, do: id
  end

  defp multi_claim?(account_item_id) do
    case Store.get_account_item(account_item_id) do
      {:ok, entry} -> Items.multi_claim?(entry)
      :error -> false
    end
  end
end
