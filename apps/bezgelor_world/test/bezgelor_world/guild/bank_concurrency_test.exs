defmodule BezgelorWorld.Guild.BankConcurrencyTest do
  @moduledoc """
  Two moves of one member at the same moment, each in a process with a database connection of its own: they are
  counted one after the other, so the day's last withdrawal is used once.
  """
  use ExUnit.Case, async: false

  import BezgelorWorld.MailFixtures, only: [player: 2]

  alias BezgelorDb.{Guilds, Repo}
  alias BezgelorProtocol.Packets.World.Guild.Messages, as: P
  alias BezgelorWorld.Guild.{Bank, Permissions, Result}
  alias BezgelorWorld.TestHelpers
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag :database
  @wait 10_000

  # An item that does not stack (`bank_test.exs`).
  @single 175

  setup do
    :ok = Sandbox.checkout(Repo, sandbox: false)
    leader = player("Leader", faction_id: 166, level: 20)
    delete_after(leader.account)
    member = player("Member", faction_id: 166, level: 20)
    delete_after(member.account)

    {:ok, guild} =
      Guilds.create(%{
        type: 1,
        name: "Bankers #{System.unique_integer([:positive])}",
        leader_id: leader.character.id,
        ranks: Permissions.default_ranks(1, "Boss", "Officer", "Grunt"),
        data: %{}
      })

    delete_after(guild)

    # Two tabs; the member may take one item a day out of the first.
    now = DateTime.utc_now()

    bits =
      0
      |> Permissions.put_tab(0, %{visible: true, deposit: true, limit_id: 2})
      |> Permissions.put_tab(1, %{visible: true, deposit: true, limit_id: 8})

    {:ok, _} =
      Guilds.apply_ops([
        {:perk, guild.id, 36, %{unlocked_at: now}},
        {:perk, guild.id, 3, %{unlocked_at: now}},
        {:member, guild.id, member.character.id, %{rank: 9, joined_at: now}},
        {:rank, guild.id, 9, %{bank_permissions: bits}}
      ])

    for slot <- 0..1 do
      {:ok, _} =
        Guilds.insert_bank_item(%{
          guild_id: guild.id,
          tab: 0,
          slot: slot,
          item_id: @single,
          quantity: 1,
          max_stack: 1,
          random_seed: 4_000 + slot
        })
    end

    ctx = %{character_id: member.character.id, character_name: member.character.name}
    {:ok, gid: guild.id, ctx: ctx}
  end

  test "of two moves with one withdrawal left exactly one goes through", %{gid: gid, ctx: ctx} do
    before = Guilds.all_bank_items(gid)
    test = self()
    tag = make_ref()

    # Each takes another item to another slot: only the count can stand between them.
    [first, second] =
      for slot <- 0..1 do
        Task.async(fn ->
          :ok = Sandbox.checkout(Repo, sandbox: false)
          %{rows: [[backend]]} = Repo.query!("SELECT pg_backend_pid()")
          send(test, {tag, slot, backend})

          receive do
            {^tag, :start} -> :ok
          end

          Bank.move(ctx, gid, %{from: {0, slot}, to: {1, slot}, count: 0})
        end)
      end

    # The first stops when it has read the member's count and not yet written it.
    :ok =
      :telemetry.attach(
        tag,
        [:bezgelor_db, :repo, :query],
        &__MODULE__.pause_after_count/4,
        {test, first.pid, tag}
      )

    on_exit(fn -> :telemetry.detach(tag) end)

    assert_receive {^tag, 0, first_backend}, @wait
    assert_receive {^tag, 1, second_backend}, @wait

    try do
      send(first.pid, {tag, :start})
      assert_receive {^tag, :counted}, @wait
      send(second.pid, {tag, :start})

      # The second really waits for the first, in the database.
      TestHelpers.wait_until(
        fn ->
          Repo.query!("SELECT $1::int = ANY(pg_blocking_pids($2::int))", [
            first_backend,
            second_backend
          ]).rows == [[true]]
        end,
        @wait
      )
    after
      send(first.pid, {tag, :continue})
    end

    assert Task.await(first, @wait) == []
    assert [%P.Result{result: code}] = Task.await(second, @wait)
    assert Result.atom(code) == :bank_tab_withdraws_exceeded

    # One item has moved, the other is where it was, and both are the rows they were.
    [moved, stayed] = before
    assert Guilds.all_bank_items(gid) == [stayed, %{moved | tab: 1}]

    member = Guilds.get_member(gid, ctx.character_id)
    assert hd(member.tab_withdrawals) == 1
  end

  def pause_after_count(_event, _measurements, %{query: query}, {test, pid, tag})
      when self() == pid do
    if query =~ ~s(FROM "guild_members") and query =~ "FOR UPDATE" do
      send(test, {tag, :counted})

      receive do
        {^tag, :continue} -> :ok
      after
        @wait -> :ok
      end
    end
  end

  def pause_after_count(_event, _measurements, _meta, _config), do: :ok

  # These rows are written for real, outside the sandbox.
  defp delete_after(row),
    do: on_exit(fn -> Sandbox.unboxed_run(Repo, fn -> Repo.delete!(row) end) end)
end
