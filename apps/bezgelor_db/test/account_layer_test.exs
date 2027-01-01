defmodule BezgelorDb.AccountLayerTest do
  @moduledoc "Account currencies, entitlements, generic unlocks and account items (F6 persistence)."
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, AccountItems, Entitlements, GenericUnlocks}

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  describe "account currencies" do
    test "a currency never granted has a zero balance", %{account: account} do
      assert AccountCurrencies.balance(account.id, 9) == 0
      assert AccountCurrencies.balances(account.id) == %{}
    end

    test "add and subtract keep the balance and a trail", %{account: account} do
      assert {:ok, 10} = AccountCurrencies.add(account.id, 9, 10, "gm", actor: "tester")
      assert {:ok, 7} = AccountCurrencies.subtract(account.id, 9, 3, "spend")
      assert AccountCurrencies.balances(account.id) == %{9 => 7}

      [spend, grant] = AccountCurrencies.transactions(account.id)
      assert %{delta: -3, balance: 7, reason: "spend"} = spend
      assert %{delta: 10, balance: 10, reason: "gm", actor: "tester"} = grant
    end

    test "add_first adds only for an account that never had the currency", %{account: account} do
      assert {:ok, 1} = AccountCurrencies.add_first(account.id, 6, 1, "first")
      assert {:error, :not_first} = AccountCurrencies.add_first(account.id, 6, 1, "first")
      assert AccountCurrencies.balance(account.id, 6) == 1

      # Spent to zero, it is still not the first.
      {:ok, 0} = AccountCurrencies.subtract(account.id, 6, 1, "spend")
      assert {:error, :not_first} = AccountCurrencies.add_first(account.id, 6, 1, "first")
      assert AccountCurrencies.balance(account.id, 6) == 0
      assert length(AccountCurrencies.transactions(account.id)) == 2
    end

    test "add_first refuses an account that had the currency another way", %{account: account} do
      {:ok, 1} = AccountCurrencies.add(account.id, 6, 1, "quest")
      assert {:error, :not_first} = AccountCurrencies.add_first(account.id, 6, 1, "first")
      assert AccountCurrencies.balance(account.id, 6) == 1
    end

    test "a spend can't take the balance below zero", %{account: account} do
      {:ok, 5} = AccountCurrencies.add(account.id, 9, 5, "gm")
      assert {:error, :insufficient_funds} = AccountCurrencies.subtract(account.id, 9, 6, "spend")
      assert AccountCurrencies.balance(account.id, 9) == 5
      # the refused spend left no row
      assert length(AccountCurrencies.transactions(account.id)) == 1
    end

    test "amounts must be positive", %{account: account} do
      assert {:error, :invalid_amount} = AccountCurrencies.add(account.id, 9, 0, "gm")
      assert {:error, :invalid_amount} = AccountCurrencies.add(account.id, 9, -5, "gm")
      assert {:error, :invalid_amount} = AccountCurrencies.subtract(account.id, 9, 0, "gm")
    end

    test "a balance can't overflow the column", %{account: account} do
      {:ok, _} = AccountCurrencies.set(account.id, 6, 9_223_372_036_854_775_800, "gm")
      assert {:error, :overflow} = AccountCurrencies.add(account.id, 6, 100, "gm")
    end

    test "set records the difference", %{account: account} do
      {:ok, 40} = AccountCurrencies.set(account.id, 7, 40, "admin")
      {:ok, 15} = AccountCurrencies.set(account.id, 7, 15, "admin")

      assert [%{delta: -25, balance: 15}, %{delta: 40}] = AccountCurrencies.transactions(account.id)
    end

    test "currencies are independent", %{account: account} do
      {:ok, _} = AccountCurrencies.add(account.id, 9, 1, "gm")
      {:ok, _} = AccountCurrencies.add(account.id, 6, 2, "gm")
      assert AccountCurrencies.balances(account.id) == %{9 => 1, 6 => 2}
    end

    test "concurrent grants all count", %{account: account} do
      parent = self()

      tasks =
        for _ <- 1..10 do
          Task.async(fn ->
            Ecto.Adapters.SQL.Sandbox.allow(BezgelorDb.Repo, parent, self())
            AccountCurrencies.add(account.id, 9, 1, "gm")
          end)
        end

      Enum.each(tasks, &Task.await/1)
      assert AccountCurrencies.balance(account.id, 9) == 10
    end
  end

  describe "entitlements" do
    test "account and character counts are stored separately", %{account: account, character: character} do
      :ok = Entitlements.set_account(account.id, 36, 100)
      :ok = Entitlements.set_character(character.id, 3, 4)
      assert Entitlements.list_account(account.id) == %{36 => 100}
      assert Entitlements.list_character(character.id) == %{3 => 4}
    end

    test "setting again replaces the count", %{account: account} do
      :ok = Entitlements.set_account(account.id, 36, 100)
      :ok = Entitlements.set_account(account.id, 36, 250)
      assert Entitlements.list_account(account.id) == %{36 => 250}
      assert Entitlements.delete_account(account.id, 36) == 1
      assert Entitlements.list_account(account.id) == %{}
    end
  end

  describe "generic unlocks" do
    test "unlock returns only the new entries", %{account: account} do
      assert GenericUnlocks.unlock(account.id, [5, 3, 5]) == [3, 5]
      assert GenericUnlocks.unlock(account.id, [3, 9]) == [9]
      assert GenericUnlocks.list(account.id) == [3, 5, 9]
    end

    test "remove takes one away", %{account: account} do
      GenericUnlocks.unlock(account.id, [3, 5])
      assert GenericUnlocks.remove(account.id, 3) == 1
      assert GenericUnlocks.list(account.id) == [5]
    end
  end

  describe "account items" do
    test "add, list and take", %{account: account} do
      {:ok, a} = AccountItems.add(account.id, 100)
      {:ok, b} = AccountItems.add(account.id, 200)
      assert Enum.map(AccountItems.list(account.id), & &1.id) == [a.id, b.id]

      assert %{account_item_id: 100} = AccountItems.take(account.id, a.id)
      assert AccountItems.take(account.id, a.id) == nil
      assert Enum.map(AccountItems.list(account.id), & &1.account_item_id) == [200]
    end

    test "an item of another account can't be taken", %{account: account} do
      other = create_account("other")
      {:ok, item} = AccountItems.add(other.id, 100)
      assert AccountItems.take(account.id, item.id) == nil
      assert AccountItems.get(other.id, item.id)
    end

    test "claiming a pending item moves it to the inventory", %{account: account} do
      {:ok, pending} = AccountItems.add_pending(account.id, 300, transaction_id: "t-1")
      assert [%{transaction_id: "t-1"}] = AccountItems.pending(account.id)

      assert {:ok, item} = AccountItems.claim_pending(account.id, pending.transaction_id)
      assert item.account_item_id == 300
      assert AccountItems.pending(account.id) == []
      assert [%{account_item_id: 300}] = AccountItems.list(account.id)
    end

    test "a pending item can only be claimed once", %{account: account} do
      {:ok, _} = AccountItems.add_pending(account.id, 300, transaction_id: "t-1")
      assert {:ok, _} = AccountItems.claim_pending(account.id, "t-1")
      assert {:error, :not_found} = AccountItems.claim_pending(account.id, "t-1")
      assert length(AccountItems.list(account.id)) == 1
    end

    test "a plan for another definition rolls the whole delivery back", %{account: account} do
      {:ok, row} = AccountItems.add(account.id, 249)

      assert {:error, :mismatch} =
               AccountItems.deliver_currency(account.id, row.id, %{
                 account_item_id: 250,
                 currency_id: 9,
                 amount: 140,
                 reason: "account_item_claim",
                 actor: "claim"
               })

      # The locked row was not removed and nothing was credited: the plan is checked before the
      # removal, so the database can never keep one half of the step.
      assert %{id: id, account_item_id: 249} = AccountItems.get(account.id, row.id)
      assert id == row.id
      assert AccountCurrencies.balance(account.id, 9) == 0
      assert AccountCurrencies.transactions(account.id) == []
    end

    test "pending reads the oldest items first, and only as many as asked", %{account: account} do
      ids =
        for n <- 1..3 do
          {:ok, row} = AccountItems.add_pending(account.id, 300, transaction_id: "t-#{n}")
          row.id
        end

      assert Enum.map(AccountItems.pending(account.id), & &1.id) == ids
      assert Enum.map(AccountItems.pending(account.id, limit: 2), & &1.id) == Enum.take(ids, 2)
      assert Enum.map(AccountItems.pending(account.id, limit: 9), & &1.id) == ids
    end

    test "get_pending finds one row by its transaction id", %{account: account} do
      {:ok, pending} = AccountItems.add_pending(account.id, 300, transaction_id: "t-1")

      assert %{id: id, account_item_id: 300} = AccountItems.get_pending(account.id, "t-1")
      assert id == pending.id
      assert AccountItems.get_pending(account.id, "t-2") == nil
    end

    test "claim_pending_currency removes the pending row and credits its currency",
         %{account: account} do
      {:ok, pending} = AccountItems.add_pending(account.id, 249, transaction_id: "t-1")

      assert {:ok, %{row: row, currency_id: 9, amount: 30, balance: 30}} =
               AccountItems.claim_pending_currency(account.id, "t-1", %{
                 account_item_id: 249,
                 currency_id: 9,
                 amount: 30,
                 reason: "account_item_claim",
                 actor: "claim"
               })

      # The row it removed, and the balance it made.
      assert row.id == pending.id
      assert AccountItems.pending(account.id) == []
      assert AccountCurrencies.balance(account.id, 9) == 30
      # Nothing became an inventory row the client would have to take.
      assert AccountItems.list(account.id) == []

      assert [credit] = AccountCurrencies.transactions(account.id)
      assert credit.delta == 30
      assert credit.balance == 30
      assert credit.reason == "account_item_claim"
      assert credit.actor == "claim"

      assert credit.details == %{
               "source" => "pending_account_item",
               "transaction_id" => "t-1",
               "account_item_id" => 249
             }
    end

    test "claim_pending_currency refuses an unknown and another account's transaction",
         %{account: account} do
      other = create_account("other")
      {:ok, theirs} = AccountItems.add_pending(other.id, 249, transaction_id: "t-theirs")

      assert {:error, :not_found} =
               AccountItems.claim_pending_currency(account.id, "t-unknown", %{
                 account_item_id: 249,
                 currency_id: 9,
                 amount: 30,
                 reason: "account_item_claim"
               })

      assert {:error, :not_found} =
               AccountItems.claim_pending_currency(account.id, "t-theirs", %{
                 account_item_id: 249,
                 currency_id: 9,
                 amount: 30,
                 reason: "account_item_claim"
               })

      # The other account's row is still its own, and neither ledger was written.
      assert %{id: id, account_id: other_id} = AccountItems.get_pending(other.id, "t-theirs")
      assert id == theirs.id
      assert other_id == other.id
      assert AccountItems.pending(account.id) == []
      assert AccountCurrencies.transactions(account.id) == []
      assert AccountCurrencies.transactions(other.id) == []
    end

    test "claim_pending_currency rolls a mismatched plan back, row and ledger untouched",
         %{account: account} do
      {:ok, pending} = AccountItems.add_pending(account.id, 249, transaction_id: "t-1")

      assert {:error, :mismatch} =
               AccountItems.claim_pending_currency(account.id, "t-1", %{
                 account_item_id: 31,
                 currency_id: 3,
                 amount: 1,
                 reason: "account_item_claim"
               })

      assert %{id: id, account_item_id: 249} = AccountItems.get_pending(account.id, "t-1")
      assert id == pending.id

      assert AccountCurrencies.balances(account.id) == %{}
      assert AccountCurrencies.transactions(account.id) == []
    end

    test "claim_pending_currency refused at the maximum balance keeps the pending row",
         %{account: account} do
      max_balance = 9_223_372_036_854_775_807
      {:ok, ^max_balance} = AccountCurrencies.set(account.id, 6, max_balance, "test")
      {:ok, pending} = AccountItems.add_pending(account.id, 432, transaction_id: "t-max")
      before_ids = for t <- AccountCurrencies.transactions(account.id), do: t.id

      assert {:error, :overflow} =
               AccountItems.claim_pending_currency(account.id, "t-max", %{
                 account_item_id: 432,
                 currency_id: 6,
                 amount: 1,
                 reason: "account_item_claim"
               })

      # The removal rolled back with the credit: the same row, its id, and no ledger row.
      assert %{id: id, account_item_id: 432} = AccountItems.get_pending(account.id, "t-max")
      assert id == pending.id
      assert AccountCurrencies.balance(account.id, 6) == max_balance

      assert for(t <- AccountCurrencies.transactions(account.id), t.id not in before_ids, do: t) ==
               []
    end
  end
end
