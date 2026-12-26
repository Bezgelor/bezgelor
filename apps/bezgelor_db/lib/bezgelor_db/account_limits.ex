defmodule BezgelorDb.AccountLimits do
  @moduledoc """
  Whether an account can still take a set of account items whose entitlements have a maximum.

  Which account item gives how much of which entitlement, and to whom, is the world data's business;
  this module is given it as plain data and compares it with what the account's rows already hold:

      %{
        entitlement_id: 27,
        max: 8,
        # What the account has of it without a stored count.
        tier: 0,
        # What the items asked about give, by whom they give it to.
        account: 0,
        character: 1,
        # Every account item that gives this entitlement: whose, and how much.
        units: %{93 => {:character, 1}, 92 => {:account, 3}},
        # The bank's slots bought with credits count with the character's.
        bank_slots?: true
      }

  Items that wait in the account inventory or among the pending items count as taken.
  """

  import Ecto.Query

  alias BezgelorDb.{Entitlements, Repo}

  alias BezgelorDb.Schema.{
    Account,
    AccountItem,
    AccountPendingItem,
    Character,
    CharacterEntitlement
  }

  @type limit :: %{
          entitlement_id: integer(),
          max: non_neg_integer(),
          tier: non_neg_integer(),
          account: non_neg_integer(),
          character: non_neg_integer(),
          units: %{integer() => {:account | :character, non_neg_integer()}},
          bank_slots?: boolean()
        }

  @doc """
  Is there room for all of `limits`? What goes to the account has to fit there; what goes to a
  character has to fit, all of it, with one character of the account, or with the character
  `bound_character_id` alone when it is given. An account without a character has room for what a
  new one could take.

  Call it in a transaction: the account's row stays locked until it ends, so two purchases for one
  account are checked one after the other.
  """
  @spec room?(integer(), [limit()], integer() | nil) :: boolean()
  def room?(account_id, limits, bound_character_id \\ nil)
  def room?(_account_id, [], _bound_character_id), do: true

  def room?(account_id, limits, bound_character_id) do
    lock_account(account_id)

    # What waits is read before what is held, and the pending items before the inventory: an item
    # claimed in between is counted twice at worst.
    waiting = waiting(account_id, limits)
    held = Entitlements.list_account(account_id)

    account_side =
      Map.new(limits, fn limit ->
        id = limit.entitlement_id
        has = max(Map.get(held, id, 0), limit.tier)
        {id, has + units(limit, waiting, :account) + limit.account}
      end)

    Enum.all?(limits, &(&1.account == 0 or account_side[&1.entitlement_id] <= &1.max)) and
      character_room?(
        account_id,
        Enum.filter(limits, &(&1.character > 0)),
        account_side,
        waiting,
        bound_character_id
      )
  end

  defp character_room?(_account_id, [], _account_side, _waiting, _bound), do: true

  defp character_room?(account_id, limits, account_side, waiting, bound) do
    ids = Enum.map(limits, & &1.entitlement_id)

    account_id
    |> characters(bound)
    |> Enum.any?(fn character ->
      counts = character_counts(character.id, ids)
      # A row bound to another character is that one's.
      own = Enum.filter(waiting, &(&1.character_id in [nil, character.id]))

      Enum.all?(limits, fn limit ->
        bought = if limit.bank_slots?, do: character.bank_slots_bought, else: 0

        account_side[limit.entitlement_id] + Map.get(counts, limit.entitlement_id, 0) + bought +
          units(limit, own, :character) + limit.character <= limit.max
      end)
    end)
  end

  # FOR NO KEY UPDATE: it holds back another purchase, not the rows that only refer to the account.
  defp lock_account(account_id) do
    Account
    |> where([a], a.id == ^account_id)
    |> select([a], a.id)
    |> lock("FOR NO KEY UPDATE")
    |> Repo.one()
  end

  # The account items not taken yet that give one of the entitlements: in the account inventory
  # (perhaps bound to a character) and among the pending items. Nobody can take one that is bound to
  # a deleted character.
  defp waiting(account_id, limits) do
    ids = limits |> Enum.flat_map(&Map.keys(&1.units)) |> Enum.uniq()

    pending =
      AccountPendingItem
      |> where([i], i.account_id == ^account_id and i.account_item_id in ^ids)
      |> select([i], %{account_item_id: i.account_item_id, character_id: nil})
      |> Repo.all()

    inventory =
      AccountItem
      |> join(:left, [i], c in Character, on: c.id == i.character_id)
      |> where([i], i.account_id == ^account_id and i.account_item_id in ^ids)
      |> where([_i, c], is_nil(c.deleted_at))
      |> select([i], %{account_item_id: i.account_item_id, character_id: i.character_id})
      |> Repo.all()

    pending ++ inventory
  end

  defp units(limit, rows, scope) do
    rows
    |> Enum.map(fn row ->
      case Map.get(limit.units, row.account_item_id) do
        {^scope, count} -> count
        _ -> 0
      end
    end)
    |> Enum.sum()
  end

  defp characters(account_id, bound) do
    query =
      Character
      |> where([c], c.account_id == ^account_id and is_nil(c.deleted_at))
      |> select([c], %{id: c.id, bank_slots_bought: c.bank_slots_bought})

    case bound && Repo.all(where(query, [c], c.id == ^bound)) do
      nil -> with [] <- Repo.all(query), do: [%{id: nil, bank_slots_bought: 0}]
      bound_only -> bound_only
    end
  end

  defp character_counts(nil, _ids), do: %{}

  defp character_counts(character_id, ids) do
    CharacterEntitlement
    |> where([e], e.character_id == ^character_id and e.entitlement_id in ^ids)
    |> select([e], {e.entitlement_id, e.amount})
    |> Repo.all()
    |> Map.new()
  end
end
