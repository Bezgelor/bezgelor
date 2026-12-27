defmodule BezgelorWorld.Storefront.Limits do
  @moduledoc """
  The entitlements with a maximum that a purchase gives, as `BezgelorDb.AccountLimits` compares them
  with what the receiving account holds.

  A bank slot, a costume slot or a race unlock can be had only so many times (Entitlement.tbl
  `maxCount`). Whose the count is comes from the account item's own row
  (`BezgelorWorld.Account.Entitlements.item_scope/1`), as when the item is taken.

  An account's tier gives some of them without a stored count: the character slots and the two race
  and class combinations (`CharacterListHandler.tier_entitlements/1`). They count as held when the
  purchase gives nothing else. A pack that gives other things too is sold for those.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Account.Entitlements
  alias BezgelorWorld.Bank

  # EntitlementFlags
  @disabled 2

  @doc """
  The limits of all the account items of a purchase, one id for each item. `tier` is what the
  receiving account's tier gives it, `%{entitlement_id => count}`.
  """
  @spec of([integer()], %{integer() => non_neg_integer()}) :: [BezgelorDb.AccountLimits.limit()]
  def of(account_item_ids, tier \\ %{}) do
    entries =
      for id <- account_item_ids,
          {:ok, %{entitlementId: entitlement} = entry} when entitlement > 0 <-
            [Store.get_account_item(id)],
          do: entry

    only_tier? =
      length(entries) == length(account_item_ids) and
        Enum.all?(entries, &(Map.get(tier, &1.entitlementId, 0) > 0))

    entries
    |> Enum.group_by(& &1.entitlementId)
    |> Enum.sort()
    |> Enum.flat_map(fn {entitlement_id, bought} ->
      limit(entitlement_id, bought, if(only_tier?, do: Map.fetch!(tier, entitlement_id), else: 0))
    end)
  end

  defp limit(entitlement_id, bought, tier) do
    case Store.get_entitlement(entitlement_id) do
      {:ok, %{flags: flags, maxCount: max}} when (flags &&& @disabled) == 0 ->
        units =
          for %{entitlementId: ^entitlement_id} = entry <-
                Store.list_referencing(:account_items, :entitlementId),
              into: %{},
              do: {entry.id, {Entitlements.item_scope(entry), entry.entitlementCount}}

        [
          %{
            entitlement_id: entitlement_id,
            max: max,
            tier: tier,
            account: bought(bought, :account),
            character: bought(bought, :character),
            units: units,
            bank_slots?: entitlement_id == Bank.entitlement()
          }
        ]

      _ ->
        []
    end
  end

  defp bought(entries, scope) do
    entries
    |> Enum.filter(&(Entitlements.item_scope(&1) == scope))
    |> Enum.map(& &1.entitlementCount)
    |> Enum.sum()
  end
end
