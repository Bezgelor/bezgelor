defmodule BezgelorDb.PendingClaimConcurrencyTest do
  @moduledoc """
  Two concurrent claims of one row: one credit, one row gone.

  Each claimant is a task with its own PostgreSQL connection, so the refusal comes from the
  row lock and the removal it guards, not from a shared sandbox connection running the two
  calls one after the other.
  """
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1]

  alias BezgelorDb.{AccountCurrencies, AccountItems, Repo}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 10_000

  setup do
    # Commit the fixture and give each claim its own PostgreSQL connection.
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("pending_claim_locks")

    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Repo.delete!(account) end) end)

    %{account: account}
  end

  test "two concurrent claims of one pending row credit it once", %{account: account} do
    {:ok, _pending} = AccountItems.add_pending(account.id, 249, transaction_id: "t-race")

    plan = %{
      account_item_id: 249,
      currency_id: 9,
      amount: 30,
      reason: "account_item_claim",
      actor: "claim"
    }

    results =
      concurrently(fn -> AccountItems.claim_pending_currency(account.id, "t-race", plan) end)

    # Exactly one claimant credited it; the other found the row gone.
    assert {:ok, %{currency_id: 9, amount: 30, balance: 30}} =
             Enum.find(results, &match?({:ok, _}, &1))

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :not_found})) == 1

    assert AccountItems.get_pending(account.id, "t-race") == nil
    assert AccountItems.pending(account.id) == []

    # One balance, one ledger row, and the removed row was the pending one.
    assert AccountCurrencies.balances(account.id) == %{9 => 30}
    assert [credit] = AccountCurrencies.transactions(account.id)
    assert credit.delta == 30
    assert credit.reason == "account_item_claim"
    assert credit.details["source"] == "pending_account_item"
    assert credit.details["transaction_id"] == "t-race"
    assert credit.details["account_item_id"] == 249
    # The ledger names the pending row by its transaction id, not as an inventory row.
    refute Map.has_key?(credit.details, "row_id")
  end

  test "two concurrent deliveries of one inventory row credit it once", %{account: account} do
    {:ok, row} = AccountItems.add(account.id, 249)

    plan = %{
      account_item_id: 249,
      currency_id: 9,
      amount: 30,
      reason: "account_item_login",
      actor: "login"
    }

    results = concurrently(fn -> AccountItems.deliver_currency(account.id, row.id, plan) end)

    assert {:ok, %{currency_id: 9, amount: 30, balance: 30}} =
             Enum.find(results, &match?({:ok, _}, &1))

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    # The loser finds the row gone, not a second credit.
    assert Enum.count(results, &(&1 == {:error, :gone})) == 1

    assert AccountItems.get(account.id, row.id) == nil
    assert AccountItems.list(account.id) == []

    assert AccountCurrencies.balances(account.id) == %{9 => 30}
    assert [credit] = AccountCurrencies.transactions(account.id)
    assert credit.delta == 30
    assert credit.reason == "account_item_login"
    assert credit.details["row_id"] == row.id
    assert credit.details["source"] == "account_item"
  end

  # Two claimants, each with its own connection, started together and waited for.
  defp concurrently(fun) do
    tasks = for _ <- 1..2, do: Task.async(fn -> with_own_connection(fun) end)
    Enum.map(tasks, &Task.await(&1, @wait))
  end

  defp with_own_connection(fun) do
    :ok = Sandbox.checkout(Repo, sandbox: false)

    try do
      fun.()
    after
      Sandbox.checkin(Repo)
    end
  end
end
