defmodule BezgelorWorld.RepairConcurrencyTest do
  use ExUnit.Case, async: false

  import BezgelorDb.DataCase, only: [create_account: 1, create_character!: 2, delete_account!: 1]

  alias BezgelorDb.{Characters, Inventory, Repo, WriteBehind}
  alias BezgelorDb.Schema.InventoryItem
  alias BezgelorWorld.Handler.InventoryHandler
  alias BezgelorWorld.Quest.DbStore
  alias BezgelorWorld.{Repair, TestHelpers}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 10_000
  @credits 500
  @sword 81_346
  @stackable 987

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    account = create_account("paid_repair")
    on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> delete_account!(account.id) end) end)

    character = create_character!(account.id, %{level: 15})
    assert {:ok, %{gold: @credits}} = Inventory.modify_currency(character.id, :gold, @credits)

    sword =
      Repo.insert!(%InventoryItem{
        character_id: character.id,
        item_id: @sword,
        slot: 0,
        durability: 50
      })

    stack =
      Repo.insert!(%InventoryItem{
        character_id: character.id,
        item_id: @stackable,
        slot: 1,
        max_stack: 99
      })

    %{character: character, sword: sword, stack: stack}
  end

  test "a paid repair does not wait for loot queued behind a character save",
       %{character: %{id: id, level: level}, sword: sword, stack: stack} do
    assert WriteBehind.enabled?()
    test = self()
    tag = make_ref()
    xp = 100

    repair =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
        send(test, {tag, :backend, backend})

        receive do
          {^tag, :start} -> :ok
        end

        result =
          InventoryHandler.run(
            %{session_data: %{character_id: id}},
            "ClientRepairItems",
            fn model, money ->
              Repair.repair(model, money, sword.id)
            end
          )

        send(test, {tag, :completed})
        result
      end)

    pid = repair.pid

    :ok =
      :telemetry.attach(
        tag,
        [:bezgelor_db, :repo, :query],
        &__MODULE__.pause_after_debit/4,
        {test, pid, tag}
      )

    on_exit(fn -> :telemetry.detach(tag) end)
    assert_receive {^tag, :backend, backend}, @wait
    send(pid, {tag, :start})
    assert_receive {^tag, :debited}, @wait

    writer_owner =
      Task.async(fn ->
        :ok = Sandbox.checkout(Repo, sandbox: false)
        :ok = DbStore.save_experience(id, xp, level, nil)

        :ok =
          WriteBehind.enqueue(id, :inventory, fn ->
            Inventory.apply_changes([{:quantity, stack, 2}])
          end)

        send(test, {tag, :queued})
        WriteBehind.flush(id, :all, @wait)
      end)

    try do
      assert_receive {^tag, :queued}, @wait

      # Confirm that XP really is waiting on the repair from another backend.
      TestHelpers.wait_until(
        fn ->
          Repo.query!(
            "SELECT EXISTS (SELECT FROM pg_stat_activity WHERE $1::int = ANY(pg_blocking_pids(pid)))",
            [backend]
          ).rows == [[true]]
        end,
        @wait
      )

      assert :erlang.trace(pid, true, [:send]) == 1
      send(pid, {tag, :continue})

      receive do
        {^tag, :completed} ->
          :ok

        {:trace, ^pid, :send, {:"$gen_call", _, {:flush, [:inventory]}}, _writer} ->
          flunk("paid repair waited for inventory while holding the character lock")
      after
        @wait -> flunk("paid repair did not complete")
      end
    after
      send(pid, {tag, :continue})
    end

    assert {:reply_multi_world_encrypted, packets, _state} = Task.await(repair, @wait)
    assert List.keymember?(packets, :server_repair_completed, 0)
    assert Task.await(writer_owner, @wait) == :ok
    assert Inventory.get_currency(id, :gold) == @credits - 11
    assert Repo.get!(InventoryItem, sword.id).durability == 100
    assert Repo.get!(InventoryItem, stack.id).quantity == 2
    assert Characters.get_character(id).total_xp == xp
  end

  def pause_after_debit(
        _event,
        _measurements,
        %{query: "UPDATE \"character_currencies\"" <> _},
        {test, pid, tag}
      )
      when self() == pid do
    send(test, {tag, :debited})

    receive do
      {^tag, :continue} -> :ok
    after
      @wait -> :ok
    end
  end

  def pause_after_debit(_event, _measurements, _meta, _config), do: :ok
end
