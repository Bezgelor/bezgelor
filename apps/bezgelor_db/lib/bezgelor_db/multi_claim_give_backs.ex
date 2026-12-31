defmodule BezgelorDb.MultiClaimGiveBacks do
  @moduledoc """
  The one-time give-back of Multi-Claim account items, the database half (`BezgelorWorld.Account.GiveBack`
  says why, and which items). `once/2` does everything in one transaction, and its first step is to insert the
  account's mark, whose primary key is the account:

    * a crash or an error halfway leaves neither the mark nor any item, so the next login does it again;
    * a second login at the same moment waits on that insert until the first is finished, then finds the mark
      (or, when the first was rolled back, does the work itself).
  """

  import Ecto.Query

  alias BezgelorDb.Repo

  alias BezgelorDb.Schema.{
    AccountDailyLogin,
    AccountItem,
    AccountPendingItem,
    MultiClaimGiveBack,
    RewardTrackState,
    StorePurchase
  }

  @typedoc """
  What the database remembers of what an account was given: the login days claimed, the claimed bits of its
  account-wide reward tracks, and the account items of its purchases and of the gifts it received.
  """
  @type records :: %{
          claimed_days: non_neg_integer(),
          claimed_tracks: %{integer() => non_neg_integer()},
          bought: [integer()]
        }

  @doc "Whether the account had its give-back."
  @spec done?(integer()) :: boolean()
  def done?(account_id), do: Repo.exists?(from(g in MultiClaimGiveBack, where: g.account_id == ^account_id))

  @doc """
  Give the account, once, one row of every account item that `given` names from its records and that it holds
  no row of, neither in its account inventory nor waiting among its pending items.
  """
  @spec once(integer(), (records() -> [integer()])) :: {:ok, [integer()]} | :already_done | {:error, term()}
  def once(account_id, given) when is_function(given, 1) do
    if done?(account_id), do: :already_done, else: give(account_id, given)
  end

  defp give(account_id, given) do
    now = DateTime.utc_now() |> DateTime.truncate(:second)

    Repo.transaction(fn ->
      mark = %{account_id: account_id, account_item_ids: [], inserted_at: now}

      case Repo.insert_all(MultiClaimGiveBack, [mark], on_conflict: :nothing) do
        {0, _} -> Repo.rollback(:already_done)
        {1, _} -> :ok
      end

      ids = (account_id |> records() |> given.() |> Enum.uniq()) -- held(account_id)

      Repo.insert_all(AccountItem, for(id <- ids, do: %{account_id: account_id, account_item_id: id, inserted_at: now}))
      Repo.update_all(from(g in MultiClaimGiveBack, where: g.account_id == ^account_id), set: [account_item_ids: ids])
      ids
    end)
    |> case do
      {:error, :already_done} -> :already_done
      result -> result
    end
  end

  defp records(account_id) do
    %{
      claimed_days:
        Repo.one(from(l in AccountDailyLogin, where: l.account_id == ^account_id, select: l.claimed_through)) || 0,
      claimed_tracks:
        from(s in RewardTrackState,
          where: s.account_id == ^account_id and is_nil(s.character_id),
          select: {s.track_id, s.claimed}
        )
        |> Repo.all()
        |> Map.new(),
      bought: account_id |> bought() |> Repo.all() |> Enum.concat()
    }
  end

  # A gift is its receiver's. One whose receiver's account was deleted has no `gift_to_account_id` left,
  # only the character name, and is nobody's: not the buyer's either.
  defp bought(account_id) do
    from(p in StorePurchase,
      where: p.status == "completed",
      where:
        p.gift_to_account_id == ^account_id or
          (p.account_id == ^account_id and is_nil(p.gift_to_account_id) and is_nil(p.gift_to_character)),
      order_by: p.id,
      select: p.account_item_ids
    )
  end

  # In one statement, so an item on its way from the pending items to the inventory is seen in one of them.
  defp held(account_id) do
    pending = from(i in AccountPendingItem, where: i.account_id == ^account_id, select: i.account_item_id)

    from(i in AccountItem, where: i.account_id == ^account_id, select: i.account_item_id, union: ^pending)
    |> Repo.all()
  end
end
