defmodule BezgelorWorld.Storefront.Limits do
  @moduledoc """
  The entitlements with a maximum that a purchase gives, as `BezgelorDb.AccountLimits` compares them
  with what the receiving account holds.

  A bank slot, a costume slot or a race unlock can be had only so many times (Entitlement.tbl
  `maxCount`). Whose the count is comes from the account item's own row
  (`BezgelorWorld.Account.Entitlements.item_scope/1`), as when the item is taken.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Account.Entitlements
  alias BezgelorWorld.Bank

  # EntitlementFlags
  @disabled 2

  @doc "The limits of all the account items of a purchase, one id for each item."
  @spec of([integer()]) :: [BezgelorDb.AccountLimits.limit()]
  def of(account_item_ids) do
    entries =
      for id <- account_item_ids,
          {:ok, %{entitlementId: entitlement} = entry} when entitlement > 0 <-
            [Store.get_account_item(id)],
          do: entry

    entries
    |> Enum.group_by(& &1.entitlementId)
    |> Enum.sort()
    |> Enum.flat_map(fn {entitlement_id, bought} -> limit(entitlement_id, bought) end)
  end

  defp limit(entitlement_id, bought) do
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
