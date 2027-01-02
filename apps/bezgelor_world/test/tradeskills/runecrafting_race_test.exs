defmodule BezgelorWorld.Tradeskills.RunecraftingRaceTest do
  @moduledoc """
  A rune slot paid with service tokens next to another one, and with its database connection cut. Real concurrency:
  every process has its own connection (the sandbox is in auto mode for this module; the rows are committed, then
  deleted). The tests of one connection are in `runecrafting_test.exs`.
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog, only: [with_log: 1]

  alias BezgelorDb.{AccountCurrencies, Repo, WriteBehind}
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.{Account, AccountCurrency, Character, InventoryItem}
  alias BezgelorWorld.{Inventory, MailFixtures, Runecrafting}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag timeout: 120_000

  # Sturdy Titanium Breastplate, blue: a slot of a chosen element costs 20 service tokens (account currency 9).
  @gear 1219
  @tokens 9
  @wait 10_000

  setup do
    Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in BezgelorDb.Schema.Realm, select: r.id))
    p = MailFixtures.player("Engraver")
    alt = MailFixtures.alt(p, "Second")
    ids = [p.character.id, alt.character.id]

    on_exit(fn ->
      Sandbox.mode(Repo, :auto)
      Enum.each(ids, &WriteBehind.flush/1)
      Repo.delete_all(from(c in Character, where: c.id in ^ids))
      Repo.delete_all(from(a in Account, where: a.id == ^p.account.id))
      Repo.delete_all(from(r in BezgelorDb.Schema.Realm, where: r.id not in ^realms_before))
      Sandbox.mode(Repo, :manual)
    end)

    for id <- ids do
      {:ok, model} =
        id
        |> Inventory.load()
        |> Inventory.create(@gear, 1, :admin,
          attrs: %{runes: %{"slots" => [4], "installed" => [0]}}
        )

      {:ok, _} = Inventory.commit(model)
      :ok = WriteBehind.flush(id)
    end

    # Enough for one slot, not for two.
    {:ok, 39} = AccountCurrencies.set(p.account.id, @tokens, 39, "test")
    {:ok, account: p.account.id, id: p.character.id, alt: alt.character.id}
  end

  defp gear(id), do: Enum.find(Db.get_items(id), &(&1.item_id == @gear))
  defp slots(id), do: gear(id).runes["slots"]
  defp tokens(account), do: AccountCurrencies.balance(account, @tokens)

  # The client's request for an Earth slot, on a connection process of its own. `:lost` when the database went away.
  defp add(id, account) do
    guid = gear(id).id

    Task.async(fn ->
      try do
        Runecrafting.add_slot(
          %{character: %{id: id, name: "x"}, session: %{account_id: account}},
          %{
            item_guid: guid,
            not_fusion: true,
            rune_type: 9
          }
        )
      rescue
        _ -> :lost
      end
    end)
  end

  # A transaction that holds the rows of `query` and waits to be let go.
  defp holding(query) do
    test = self()

    task =
      Task.async(fn ->
        Repo.transaction(fn ->
          [_ | _] = Repo.all(from(r in query, lock: "FOR UPDATE"))
          send(test, :held)

          receive do
            :commit -> :ok
          after
            30_000 -> Repo.rollback(:timeout)
          end
        end)
      end)

    assert_receive :held, @wait
    task
  end

  defp let_go(task) do
    send(task.pid, :commit)
    assert {:ok, :ok} = Task.await(task, @wait)
  end

  defp balance_row(account),
    do: from(c in AccountCurrency, where: c.account_id == ^account and c.currency_id == @tokens)

  # The backends of this database that wait for a lock, once there are `count` of them.
  defp waiting(count, deadline \\ System.monotonic_time(:millisecond) + @wait) do
    %{rows: rows} =
      Repo.query!(
        "SELECT pid FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'"
      )

    cond do
      length(rows) >= count ->
        List.flatten(rows)

      System.monotonic_time(:millisecond) > deadline ->
        flunk("#{length(rows)} of #{count} wait for a lock")

      true ->
        Process.sleep(20) && waiting(count, deadline)
    end
  end

  defp one_of_two(tasks) do
    results = tasks |> Task.await_many(@wait) |> Enum.sort_by(&elem(&1, 0))
    assert [{:error, {:cannot_pay, :add, {:tokens, 20}}}, {:ok, _, false}] = results
  end

  test "two clicks at once: the tokens for one are taken and one slot is added", %{
    account: account,
    id: id
  } do
    balance = holding(balance_row(account))
    clicks = [add(id, account), add(id, account)]
    # (one has the character and waits for the balance, the other for the character)
    waiting(2)
    let_go(balance)
    one_of_two(clicks)
    assert {slots(id), tokens(account)} == {[4, 3], 19}
  end

  test "two characters of the account at once: only one can be paid for", %{
    account: account,
    id: id,
    alt: alt
  } do
    balance = holding(balance_row(account))
    clicks = [add(id, account), add(alt, account)]
    waiting(2)
    let_go(balance)
    one_of_two(clicks)
    assert Enum.sort([slots(id), slots(alt)]) == [[4], [4, 3]]
    assert tokens(account) == 19
  end

  # The connection is cut after the tokens were taken and before the slot is written.
  test "with the connection cut in the middle nothing was paid and nothing added", %{
    account: account,
    id: id
  } do
    guid = gear(id).id
    row = holding(from(i in InventoryItem, where: i.id == ^guid))
    click = add(id, account)
    [backend] = waiting(1)

    with_log(fn ->
      Repo.query!("SELECT pg_terminate_backend($1)", [backend])
      refute match?({:ok, _, _}, Task.await(click, @wait))
    end)

    let_go(row)
    assert {slots(id), tokens(account)} == {[4], 39}
    assert Enum.all?(AccountCurrencies.transactions(account), &(&1.reason == "test"))

    # and the next click has it
    assert {:ok, _, false} = id |> add(account) |> Task.await(@wait)
    assert {slots(id), tokens(account)} == {[4, 3], 19}
  end
end
