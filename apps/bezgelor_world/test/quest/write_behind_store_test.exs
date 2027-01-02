defmodule BezgelorWorld.Quest.WriteBehindStoreTest do
  @moduledoc """
  bez-7pn: quest progress, experience and path progress are written behind
  (`BezgelorWorld.Quest.DbStore`, `BezgelorWorld.Path.DbStore` on
  `BezgelorDb.WriteBehind`): a save returns at once while the character's
  writer is busy, the writes land in order, and a load (a zone change) waits
  for them. Inside a transaction (a turn-in) a save is made at once, after the
  queued ones.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Quests, WriteBehind}
  alias BezgelorWorld.Path.DbStore, as: PathStore
  alias BezgelorWorld.Quest.DbStore

  setup do
    {_account, character} = account_with_character()
    {:ok, cid: character.id}
  end

  # Hold the character's writer, as a slow disk would; returns the function that lets it go.
  defp hold(cid) do
    test = self()

    :ok =
      WriteBehind.enqueue(cid, :quests, fn ->
        send(test, {:held, self()})

        receive do
          :go -> :ok
        end
      end)

    assert_receive {:held, writer}
    fn -> send(writer, :go) end
  end

  test "saves return while the writer is busy; a load waits for them", %{cid: cid} do
    release = hold(cid)
    started = System.monotonic_time(:millisecond)

    :ok = DbStore.save_quest(cid, %{id: 3480, state: 1, flags: 0, objectives: [1], reset: nil})
    :ok = DbStore.save_quest(cid, %{id: 3480, state: 1, flags: 0, objectives: [2], reset: nil})
    :ok = DbStore.save_experience(cid, 500, 3, 0)
    :ok = PathStore.save_entry(cid, %{path: 0, unlocked: true, total_xp: 75, level_rewarded: 0})
    assert System.monotonic_time(:millisecond) - started < 100
    assert WriteBehind.pending(cid) == 5

    loader = Task.async(fn -> DbStore.load(cid) end)
    refute Task.yield(loader, 100)
    release.()

    assert [%{id: 3480, objectives: [2]}] = Task.await(loader) |> Enum.filter(&(&1.id == 3480))
    assert %{entries: %{0 => %{total_xp: 75}}} = PathStore.load(cid, 0)
    :ok = WriteBehind.flush(cid)
    assert %{total_xp: 500, level: 3} = Characters.get_character(cid)
  end

  test "a weekly quest finished on a Tuesday opens again on that Wednesday", %{cid: cid} do
    # No reset is saved: it is worked out from the time the quest was finished (9814, a Weekly Elder Gem bonus).
    BezgelorDb.Repo.insert!(%BezgelorDb.Schema.QuestHistory{
      character_id: cid,
      quest_id: 9814,
      completed_at: ~U[2026-12-29 12:00:00Z],
      last_completion: ~U[2026-12-29 12:00:00Z]
    })

    assert %{state: 3, reset: ~U[2026-12-30 10:00:00Z]} = cid |> DbStore.load() |> Enum.find(&(&1.id == 9814))
  end

  # Issue #3080: a Settler hub's mission keeps its avenues above the client's 32 bits, up to bit 61.
  test "a path mission's state flags keep all 62 bits", %{cid: cid} do
    flags = Bitwise.bsl(1, 62) - 1

    :ok =
      PathStore.save_mission(cid, %{
        mission_id: 334,
        completed: false,
        objective_flags: 60,
        state_flags: 1
      })

    :ok =
      PathStore.save_mission(cid, %{
        mission_id: 334,
        completed: false,
        objective_flags: 82,
        state_flags: flags
      })

    assert %{missions: %{334 => %{objective_flags: 82, state_flags: ^flags}}} =
             PathStore.load(cid, 1)
  end

  test "inside a transaction a save is made at once, after the queued ones", %{cid: cid} do
    :ok = DbStore.save_quest(cid, %{id: 3480, state: 1, flags: 0, objectives: [1], reset: nil})

    {:ok, _} =
      WriteBehind.transaction(cid, fn ->
        Process.put(:quest_tx, true)
        :ok = DbStore.complete_quest(cid, %{id: 3480})
        :ok = DbStore.save_experience(cid, 900, 4, 0)
        assert WriteBehind.pending(cid) == 0
      end)

    Process.delete(:quest_tx)
    assert Quests.get_active_quests(cid) == []
    assert Characters.get_character(cid).total_xp == 900
  end
end
