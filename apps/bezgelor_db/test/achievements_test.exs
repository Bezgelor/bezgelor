defmodule BezgelorDb.AchievementsTest do
  use BezgelorDb.DataCase

  alias BezgelorDb.{Achievements, Reputations, Titles}

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  describe "achievements" do
    test "save_all upserts counters and completion", %{character: character} do
      assert :ok =
               Achievements.save_all(character.id, [
                 %{achievement_id: 1001, data0: 5, data1: 0, date_completed: nil},
                 %{achievement_id: 1002, data0: 1, data1: 3, date_completed: nil}
               ])

      assert [%{achievement_id: 1001, data0: 5}, %{achievement_id: 1002, data1: 3}] =
               Achievements.list(character.id)

      done = DateTime.utc_now()

      assert :ok =
               Achievements.save_all(character.id, [
                 %{achievement_id: 1001, data0: 10, data1: 0, date_completed: done}
               ])

      row = Achievements.get(character.id, 1001)
      assert row.data0 == 10
      assert row.date_completed
      assert length(Achievements.list(character.id)) == 2
    end

    test "a completion an account granted is stored with its source and is not a realm first",
         %{account: account, character: first} do
      second = create_character!(account.id, %{name: "AchGrant#{System.unique_integer([:positive])}"})
      at = ~U[2026-10-01 10:00:00Z]

      assert :ok =
               Achievements.save_account_grants(second.id, [
                 %{achievement_id: 99_002, data0: 1, data1: 0, date_completed: at}
               ])

      assert %{source: "account", date_completed: ^at} = Achievements.get(second.id, 99_002)
      assert Achievements.get(first.id, 99_002) == nil

      # the character that played it first is not told somebody else got there first, and the
      # earliest-completion list skips rows an account granted
      refute Achievements.completed_by_others?(first.id, 99_002)
      assert Achievements.first_completions(ids: [99_002]) == []

      Achievements.save_all(first.id, [%{achievement_id: 99_002, data0: 1, data1: 0, date_completed: at}])
      assert %{source: "play"} = Achievements.get(first.id, 99_002)
      assert Achievements.completed_by_others?(second.id, 99_002)
      assert [%{character_id: id}] = Achievements.first_completions(ids: [99_002])
      assert id == first.id
    end

    test "saving a granted row again with save_all keeps its source", %{character: character} do
      at = ~U[2026-10-01 10:00:00Z]
      Achievements.save_account_grants(character.id, [%{achievement_id: 99_003, data0: 1, data1: 0, date_completed: at}])
      Achievements.save_all(character.id, [%{achievement_id: 99_003, data0: 2, data1: 0, date_completed: at}])
      assert %{source: "account", data0: 2} = Achievements.get(character.id, 99_003)
    end

    test "delete removes the row", %{character: character} do
      Achievements.save_all(character.id, [
        %{achievement_id: 7, data0: 1, data1: 0, date_completed: nil}
      ])

      assert Achievements.delete(character.id, 7) == 1
      assert Achievements.get(character.id, 7) == nil
    end

    test "first_completions names the earliest completer", %{account: account, character: first} do
      second = create_character!(account.id, %{name: "AchSecond#{System.unique_integer([:positive])}"})

      early = ~U[2026-10-01 10:00:00Z]
      late = ~U[2026-10-02 10:00:00Z]

      Achievements.save_all(second.id, [
        %{achievement_id: 99_001, data0: 1, data1: 0, date_completed: late}
      ])

      Achievements.save_all(first.id, [
        %{achievement_id: 99_001, data0: 1, data1: 0, date_completed: early}
      ])

      assert [%{character_id: id, date_completed: ^early}] =
               Achievements.first_completions(ids: [99_001])

      assert id == first.id
      assert Achievements.completed_by_others?(second.id, 99_001)
      refute Achievements.completed_by_others?(first.id, 99_002)
    end
  end

  describe "titles" do
    test "save, revoke and the active title", %{character: character} do
      Titles.save(character.id, %{title_id: 5, time_remaining: 0, revoked: false})
      Titles.save(character.id, %{title_id: 9, time_remaining: 3600, revoked: false})
      Titles.save(character.id, %{title_id: 9, time_remaining: 3000, revoked: true})

      assert [%{title_id: 5, revoked: false}, %{title_id: 9, revoked: true, time_remaining: 3000}] =
               Titles.list(character.id)

      assert Titles.active(character.id) == 0
      Titles.set_active(character.id, 5)
      assert Titles.active(character.id) == 5
      assert Titles.delete(character.id, 9) == 1
    end
  end

  describe "reputations" do
    test "save stores the absolute amount", %{character: character} do
      Reputations.save(character.id, 260, 150.0)
      Reputations.save(character.id, 260, 175.5)
      Reputations.save(character.id, 927, -20)

      assert %{260 => 175.5, 927 => -20.0} == Reputations.amounts(character.id)
      assert Reputations.delete(character.id, 927) == 1
    end
  end
end
