defmodule BezgelorWorld.WriteBehind.CharacterFirstTest do
  @moduledoc """
  What writes a character's items, materials or wallet beside the player's own requests takes the character's row first,
  as those do (`BezgelorDb.Characters.lock_for_write/1`): two of them then never wait for each other in a circle.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, WriteBehind}
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.{MailFixtures, SupplySatchel}
  alias BezgelorWorld.Zone.PlayerQuests

  setup do
    {:ok, id: MailFixtures.player("First", level: 10, credits: 1_000).character.id}
  end

  # What locks or writes a row, and what of it is a character's: its own row, its items, materials and wallet.
  @write ~r/^(INSERT|UPDATE|DELETE)|FOR (NO KEY )?UPDATE/
  @holdings ~r/(INTO|UPDATE|FROM) "(inventory_items|character_supply_satchel|character_currencies)"/

  # The statements that `fun` and the character's writer make, in order, each with the process that made it, without what
  # opens and ends their transactions. Every one of those transactions takes the character's row before its holdings.
  #
  # The recorder hears every process of the server, and in the shared sandbox others write too: `Social.Friends` stamps a
  # character that logged out (`last_online`). They are no part of the order asked for here, but one that takes this
  # character's holdings before its row is a fault of its own and fails the test.
  defp statements(id, fun) do
    test = self()
    handler = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _event, _measurements, %{query: query} = meta, _config ->
        send(test, {handler, %{pid: self(), who: who(test, id), query: query, of_id?: id in List.flatten([meta[:params] || []])}})
      end,
      nil
    )

    try do
      fun.()
      :ok = WriteBehind.flush(id)
    after
      :telemetry.detach(handler)
    end

    {ours, others} = handler |> collected() |> Enum.split_with(&(&1.who in [:test, :started_by_test, :writer]))

    for group <- transactions(ours), do: assert(row_first?(group), "holdings before the character's row:\n" <> told(group))

    for group <- transactions(others), Enum.any?(group, &of_character?/1) do
      assert row_first?(group), "another process takes the character's holdings before its row:\n" <> told(group)
    end

    Enum.reject(ours, &(&1.query =~ ~r/^(begin|commit|rollback|savepoint|release|set )/i or receipt_read?(&1.query)))
  end

  # The handler runs in the process that made the query.
  defp who(test, id) do
    cond do
      self() == test -> :test
      match?([{pid, _}] when pid == self(), Registry.lookup(WriteBehind.registry(), id)) -> :writer
      test in Process.get(:"$callers", []) or test in Process.get(:"$ancestors", []) -> :started_by_test
      true -> with({:registered_name, []} <- Process.info(self(), :registered_name), do: Process.get(:"$initial_call", self()))
    end
  end

  # The statements of each process, cut into its transactions; one outside a transaction is a group of its own.
  defp transactions(made) do
    for {_pid, own} <- Enum.group_by(made, & &1.pid), group <- cut(own, [], nil), do: group
  end

  defp cut([], groups, open), do: Enum.reverse(if open, do: [Enum.reverse(open) | groups], else: groups)

  defp cut([statement | rest], groups, open) do
    cond do
      statement.query =~ ~r/^begin/i -> cut(rest, groups, open || [])
      open && statement.query =~ ~r/^(commit|rollback)/i -> cut(rest, [Enum.reverse(open) | groups], nil)
      open -> cut(rest, groups, [statement | open])
      true -> cut(rest, [[statement] | groups], nil)
    end
  end

  defp of_character?(%{of_id?: of_id?, query: query}), do: of_id? and query =~ @write and query =~ ~r/"character_id"|"characters"/

  # A lock on the character's row, or a write to it, which takes the same lock.
  defp row?(%{query: query}), do: query =~ @write and query =~ ~r/(UPDATE|FROM) "characters"/
  defp holdings?(%{query: query}), do: query =~ @write and query =~ @holdings

  defp row_first?(group) do
    case Enum.find(group, &(row?(&1) or holdings?(&1))) do
      nil -> true
      first -> row?(first)
    end
  end

  defp told(made), do: Enum.map_join(made, "\n", &"  #{inspect(&1.who)}: #{String.slice(&1.query, 0, 160)}")

  # A writer that has just started asks once, in a statement of its own, what an earlier one has written.
  defp receipt_read?(query), do: query =~ "write_receipts" and query =~ "RETURNING r.run"

  defp collected(handler) do
    receive do
      {^handler, statement} -> [statement | collected(handler)]
    after
      0 -> []
    end
  end

  defp character_row?(%{query: query}), do: query =~ ~s(FROM "characters") and query =~ "FOR NO KEY UPDATE"

  test "a material looted, stored by the writer", %{id: id} do
    assert [first | rest] = made = statements(id, fn -> SupplySatchel.save(id, %{}, %{3 => 2}, write_behind: true) end)
    assert character_row?(first), "the character's row isn't first:\n" <> told(made)
    assert Enum.any?(rest, &(&1.query =~ ~s(INSERT INTO "character_supply_satchel")))
    assert SupplySatchel.load(id) == %{3 => 2}
  end

  # "Reporting for Duty" (3480), handed in at Deadeye Brightland (11063).
  test "a quest hand-in", %{id: id} do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, store} -> Application.put_env(:bezgelor_world, :quest_store, store)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    DbStore.save_quest(id, %{id: 3480, state: 2, flags: 2, objectives: [3, 1000], reset: nil})
    c = Characters.get_character(id)

    character = %{id: id, level: c.level, total_xp: 0, rest_bonus_xp: 0, race: c.race, class: c.class, faction_id: 167}
    info = %{character: character, quests: QuestLog.new(DbStore.load(id)), guid: 1}

    made =
      statements(id, fn -> PlayerQuests.complete(info, 3480, 0, false, %{visible_creatures: [11_063]}) end)

    row = Enum.find_index(made, &character_row?/1)
    write = Enum.find_index(made, &(&1.query =~ @write))
    assert is_integer(row) and row == write, "the character's row isn't the first one taken:\n" <> told(made)
    assert BezgelorDb.Quests.has_completed?(id, 3480)
  end
end
