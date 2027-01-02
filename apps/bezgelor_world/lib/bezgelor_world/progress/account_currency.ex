defmodule BezgelorWorld.Progress.AccountCurrency do
  @moduledoc """
  What the achievements that ask for a collected account currency follow (type 137: OmniBits, the essences of the Primal
  Matrix): all the account ever collected of it (`BezgelorDb.AccountCurrencies.collected/2`), whichever character did, as
  the balance belongs to the account. So each character catches up at its login (`sync/1`), also with what was collected
  before this was counted.
  """

  alias BezgelorData.AchievementIndex
  alias BezgelorDb.AccountCurrencies
  alias BezgelorWorld.WorldManager

  require Logger

  @doc "The event for the character the account plays, after a gain of `currency_id`: `[{character_id, event}]`."
  @spec gained(integer(), integer()) :: [{integer(), tuple()}]
  def gained(account_id, currency_id) do
    with [_ | _] <- AchievementIndex.lookup(:account_currency, currency_id),
         %{character_id: cid} when is_integer(cid) <- WorldManager.get_session(account_id) do
      for event <- events(account_id, [currency_id]), do: {cid, event}
    else
      _ -> []
    end
  end

  @doc "The events of every currency an achievement asks for, as the account has it now."
  @spec sync(integer() | nil) :: [tuple()]
  def sync(account_id) when is_integer(account_id),
    do: events(account_id, AchievementIndex.object_ids(:account_currency))

  def sync(_account_id), do: []

  # The next gain or login counts it again, so a database that does not answer costs nothing.
  defp events(_account_id, []), do: []

  defp events(account_id, currency_ids) do
    collected = AccountCurrencies.collected(account_id, currency_ids)
    # (a currency never collected is told too: its unfinished rows may hold what another currency gave)
    for id <- currency_ids, do: {:account_currency, id, Map.get(collected, id, 0)}
  rescue
    error ->
      Logger.warning("[Progress] Account currencies not read: #{Exception.message(error)}",
        account_id: account_id
      )

      []
  end
end
