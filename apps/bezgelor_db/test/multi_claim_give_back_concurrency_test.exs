defmodule BezgelorDb.MultiClaimGiveBackConcurrencyTest do
  @moduledoc """
  The one-time give-back with two logins at the same moment, and with a crash halfway. Each login is a process
  with its own PostgreSQL connection, so it is the database that keeps them apart, not a shared sandbox.
  """
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1]

  alias BezgelorDb.{AccountItems, DailyLogins, MultiClaimGiveBacks, Repo}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag :capture_log
  @ids [187, 219]
  @wait 10_000

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("give_back")
    DailyLogins.set(account.id, %{total_days: 20, claimed_through: 20})
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Repo.delete!(account) end) end)
    {:ok, id: account.id}
  end

  defp items(id), do: id |> AccountItems.list() |> Enum.map(& &1.account_item_id)

  defp own_connection(fun) do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    fun.()
  after
    Sandbox.checkin(Repo)
  end

  # A login that stops inside its transaction, its mark written, until it is told to go on.
  defp login_that_waits(id) do
    test = self()

    pid =
      spawn(fn ->
        result =
          own_connection(fn ->
            MultiClaimGiveBacks.once(id, fn %{claimed_days: 20} ->
              send(test, {:inside, self()})
              receive do: (:go_on -> @ids)
            end)
          end)

        send(test, {:first, result})
      end)

    assert_receive {:inside, ^pid}, @wait
    pid
  end

  defp second_login(id), do: Task.async(fn -> own_connection(fn -> MultiClaimGiveBacks.once(id, fn _ -> @ids end) end) end)

  test "two logins at once: the second waits for the first and gives nothing", %{id: id} do
    first = login_that_waits(id)
    second = second_login(id)
    # It is waiting on the first one's mark, not finished
    assert Task.yield(second, 300) == nil
    assert items(id) == []

    send(first, :go_on)
    assert_receive {:first, {:ok, @ids}}, @wait
    assert Task.await(second, @wait) == :already_done
    assert items(id) == @ids
  end

  test "ten logins at once: one gives", %{id: id} do
    results = for(_ <- 1..10, do: second_login(id)) |> Task.await_many(@wait)
    assert Enum.sort(results) == Enum.sort([{:ok, @ids} | List.duplicate(:already_done, 9)])
    assert items(id) == @ids
  end

  test "a crash halfway leaves nothing, and the login waiting behind it does the work", %{id: id} do
    first = login_that_waits(id)
    second = second_login(id)
    assert Task.yield(second, 300) == nil

    Process.exit(first, :kill)
    assert Task.await(second, @wait) == {:ok, @ids}
    assert items(id) == @ids
    refute_received {:first, _}
  end

  test "a crash halfway with nobody waiting: the next login does it, a third nothing", %{id: id} do
    first = login_that_waits(id)
    ref = Process.monitor(first)
    Process.exit(first, :kill)
    assert_receive {:DOWN, ^ref, _, _, :killed}, @wait
    refute MultiClaimGiveBacks.done?(id)
    assert items(id) == []

    assert MultiClaimGiveBacks.once(id, fn _ -> @ids end) == {:ok, @ids}
    assert MultiClaimGiveBacks.once(id, fn _ -> @ids end) == :already_done
    assert items(id) == @ids
  end

  test "an error while the items are saved takes the mark back too", %{id: id} do
    # The second id doesn't fit the column
    assert_raise DBConnection.EncodeError, fn -> MultiClaimGiveBacks.once(id, fn _ -> [187, 2 ** 40] end) end
    refute MultiClaimGiveBacks.done?(id)
    assert items(id) == []
  end
end
