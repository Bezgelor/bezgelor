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

  # The statements of the transactions `fun` and the character's writer make, without what opens and ends them.
  defp statements(id, fun) do
    test = self()
    handler = {__MODULE__, make_ref()}

    :telemetry.attach(
      handler,
      [:bezgelor_db, :repo, :query],
      fn _event, _measurements, %{query: query}, _config -> send(test, {handler, query}) end,
      nil
    )

    try do
      fun.()
      :ok = WriteBehind.flush(id)
    after
      :telemetry.detach(handler)
    end

    handler
    |> collected()
    |> Enum.reject(&(&1 =~ ~r/^(begin|commit|rollback|savepoint|release|set )/i or receipt_read?(&1)))
  end

  # A writer that has just started asks once, in a statement of its own, what an earlier one has written.
  defp receipt_read?(query), do: query =~ "write_receipts" and query =~ "RETURNING r.run"

  defp collected(handler) do
    receive do
      {^handler, query} -> [query | collected(handler)]
    after
      0 -> []
    end
  end

  defp character_row?(query), do: query =~ ~s(FROM "characters") and query =~ "FOR NO KEY UPDATE"

  test "a material looted, stored by the writer", %{id: id} do
    assert [first | rest] = statements(id, fn -> SupplySatchel.save(id, %{}, %{3 => 2}, write_behind: true) end)
    assert character_row?(first)
    assert Enum.any?(rest, &(&1 =~ ~s(INSERT INTO "character_supply_satchel")))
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
    write = Enum.find_index(made, &(&1 =~ ~r/^(INSERT|UPDATE|DELETE)|FOR (NO KEY )?UPDATE/))
    assert is_integer(row) and row == write
    assert BezgelorDb.Quests.has_completed?(id, 3480)
  end
end
