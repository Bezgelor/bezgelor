defmodule BezgelorWorld.Tradeskills.RuneExchangeRaceTest do
  @moduledoc """
  A purchase paid from the supply satchel, next to something else that uses the same fragments, and with its database
  connection cut. Real concurrency: every process has its own connection (the sandbox is in auto mode for this module;
  the rows are committed, then deleted).
  """
  use ExUnit.Case, async: false

  import Ecto.Query, only: [from: 2]
  import ExUnit.CaptureLog, only: [with_log: 1]

  alias BezgelorDb.Repo
  alias BezgelorDb.Inventory, as: Db
  alias BezgelorDb.Schema.{Account, Character, CharacterSupplySatchel}
  alias BezgelorDb.Tradeskills, as: Satchel
  alias BezgelorDb.WriteBehind
  alias BezgelorProtocol.Packets.World.ServerVendorItemsUpdated
  alias BezgelorWorld.Handler.VendorPurchaseHandler
  alias BezgelorWorld.{SupplySatchel, Vendor}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @moduletag timeout: 120_000

  # Runecrafter Darkbrand: 2 Lesser Rune Fragments for a Normal one
  @darkbrand 72_973
  @lesser 78_096
  @normal 78_097
  @wait 10_000

  setup do
    Sandbox.mode(Repo, :auto)
    realms_before = Repo.all(from(r in BezgelorDb.Schema.Realm, select: r.id))
    p = BezgelorWorld.MailFixtures.player("Trader")
    id = p.character.id

    on_exit(fn ->
      Sandbox.mode(Repo, :auto)
      WriteBehind.flush(id)
      Repo.delete_all(from(c in Character, where: c.id == ^id))
      Repo.delete_all(from(a in Account, where: a.id == ^p.account.id))
      Repo.delete_all(from(r in BezgelorDb.Schema.Realm, where: r.id not in ^realms_before))
      Sandbox.mode(Repo, :manual)
    end)

    Satchel.put_satchel(id, %{SupplySatchel.material_id(@lesser) => 5})
    {:ok, id: id, name: p.character.name}
  end

  defp in_satchel(id), do: Map.get(Satchel.satchel(id), SupplySatchel.material_id(@lesser), 0)
  defp in_bags(id), do: Enum.sum(for(i <- Db.get_items(id), i.item_id == @normal, do: i.quantity))

  # The client's purchase of one Normal Rune Fragment, on a connection process of its own. One that went through answers
  # with packets (`:reply_multi_world_encrypted`), any other with `{:ok, state}`.
  defp purchase(id, name) do
    Task.async(fn ->
      {:ok, %ServerVendorItemsUpdated{items: items}} = Vendor.open(@darkbrand, nil)
      at = Enum.find(items, &(&1.item_id == @normal)).index
      state = %{session_data: %{character_id: id, character_name: name}}
      VendorPurchaseHandler.handle(<<at::little-32, 1::little-32>>, state)
    end)
  end

  # A transaction that did `fun` and waits to be let go.
  defp holding(fun) do
    test = self()

    task =
      Task.async(fn ->
        Repo.transaction(fn ->
          fun.()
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

  # The backends of this database that wait for a lock, once there are `count` of them.
  defp waiting(count, deadline \\ System.monotonic_time(:millisecond) + @wait) do
    %{rows: rows} =
      Repo.query!("SELECT pid FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'")

    cond do
      length(rows) >= count -> List.flatten(rows)
      System.monotonic_time(:millisecond) > deadline -> flunk("#{length(rows)} of #{count} wait for a lock")
      true -> Process.sleep(20) && waiting(count, deadline)
    end
  end

  # As a craft takes its materials (`Crafting.Payment`): the character's lock, then the satchel's new amount.
  defp craft_taking(id, count) do
    holding(fn ->
      Satchel.lock_character!(id)
      satchel = SupplySatchel.load(id)
      {:ok, left} = SupplySatchel.take(satchel, SupplySatchel.material_id(@lesser), count)
      SupplySatchel.save(id, satchel, left)
    end)
  end

  test "a craft and a trade at the same moment take each its own fragments", %{id: id, name: name} do
    craft = craft_taking(id, 3)
    trade = purchase(id, name)
    waiting(1)
    let_go(craft)
    assert {:reply_multi_world_encrypted, _, _} = Task.await(trade, @wait)
    assert {in_satchel(id), in_bags(id)} == {0, 1}
  end

  test "a stack the craft used up is not traded any more", %{id: id, name: name} do
    craft = craft_taking(id, 4)
    trade = purchase(id, name)
    waiting(1)
    let_go(craft)
    assert {:ok, _} = Task.await(trade, @wait)
    assert {in_satchel(id), in_bags(id)} == {1, 0}
  end

  # A write queued after the purchase drained the writer needs the character, which the purchase holds: a purchase
  # that waits for the writer again stands still until the flush gives up (15 s).
  test "a write queued meanwhile does not hold the trade up", %{id: id, name: name} do
    first = holding(fn -> :ok = BezgelorDb.Characters.lock_for_write(id) end)
    trade = purchase(id, name)
    waiting(1)

    WriteBehind.enqueue(id, :satchel, fn ->
      {:ok, :ok} = Repo.transaction(fn -> Satchel.lock_character!(id) end)
      :ok
    end)

    waiting(2)

    {_, log} =
      with_log(fn ->
        let_go(first)
        assert {:reply_multi_world_encrypted, _, _} = Task.await(trade, 8_000)
      end)

    refute log =~ "inside a transaction"
    assert WriteBehind.flush(id) == :ok
    assert {in_satchel(id), in_bags(id)} == {3, 1}
  end

  # The connection is cut after the bags were written and before the satchel is.
  test "with the connection cut in the middle nothing was paid and nothing given", %{id: id, name: name} do
    row =
      holding(fn ->
        Repo.all(from(s in CharacterSupplySatchel, where: s.character_id == ^id, lock: "FOR UPDATE"))
      end)

    trade = purchase(id, name)
    [backend] = waiting(1)

    {_, log} =
      with_log(fn ->
        Repo.query!("SELECT pg_terminate_backend($1)", [backend])
        assert {:ok, _} = Task.await(trade, @wait)
      end)

    assert log =~ "ClientVendorPurchase failed to save"
    let_go(row)
    assert {in_satchel(id), in_bags(id)} == {5, 0}

    # and the next press trades
    assert {:reply_multi_world_encrypted, _, _} = id |> purchase(name) |> Task.await(@wait)
    assert {in_satchel(id), in_bags(id)} == {3, 1}
  end
end
