defmodule BezgelorDb.AccountLimitsConcurrencyTest do
  @moduledoc """
  Two purchases at once for the last place under a limit: one is sold, the other refused uncharged.

  Each buyer is a task with its own PostgreSQL connection, so the order comes from the lock on the
  account, not from a shared sandbox connection.
  """
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1]

  alias BezgelorDb.{AccountCurrencies, AccountItems, Repo, Storefront}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 10_000

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("account_limit_locks")
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Repo.delete!(account) end) end)
    %{account: account}
  end

  test "two purchases for the last place: one is sold", %{account: account} do
    {:ok, 1_000} = AccountCurrencies.add(account.id, 11, 1_000, "test")

    limit = %{
      entitlement_id: 27,
      max: 1,
      tier: 0,
      account: 0,
      character: 1,
      units: %{93 => {:character, 1}},
      bank_slots?: true
    }

    params = %{
      offer_id: 1547,
      offer_name: "Bank slot",
      quantity: 1,
      currency_id: 11,
      price: 390,
      list_price: 390,
      mode: :paid,
      account_item_ids: [93],
      limits: [limit]
    }

    test = self()

    tasks =
      for _ <- 1..2 do
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo, sandbox: false)
          send(test, {:ready, self()})

          receive do
            :go -> Storefront.purchase(account.id, params)
          after
            @wait -> :never_told
          end
        end)
      end

    for %{pid: pid} <- tasks, do: assert_receive({:ready, ^pid}, @wait)
    for %{pid: pid} <- tasks, do: send(pid, :go)
    results = Task.await_many(tasks, @wait)

    assert Enum.count(results, &match?({:ok, _}, &1)) == 1
    assert Enum.count(results, &(&1 == {:error, :limit_reached})) == 1
    assert AccountCurrencies.balance(account.id, 11) == 610
    assert [%{account_item_id: 93}] = AccountItems.list(account.id)
    assert [_one] = Storefront.purchases(account.id)
  end
end
