defmodule BezgelorMod.AccountAchievementsTest do
  use BezgelorDb.DataCase

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias Bezgelor.Hooks.{AchievementCompleted, ProgressLoaded}
  alias BezgelorDb.Achievements
  alias BezgelorMod.AccountAchievements, as: Mod
  alias BezgelorMod.AccountAchievements.{Backfill, Completions}

  @quest_achievement 1720
  @class_achievement 3094
  @realm_first 5084
  @early ~U[2026-10-01 10:00:00Z]
  @late ~U[2026-10-02 10:00:00Z]

  setup do
    :ok = BezgelorDb.Modules.migrate(Mod.migrations_path(), "mod_account_achievements")
    put_settings(%{})
    on_exit(fn -> Hooks.put_settings(:account_achievements, %{}) end)
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  defp put_settings(overrides) do
    defaults = Bezgelor.Module.Settings.defaults(Mod.settings())
    Hooks.put_settings(:account_achievements, Map.merge(defaults, overrides))
  end

  defp completed(character, account, id, at \\ @early),
    do: %AchievementCompleted{
      character_id: character.id,
      account_id: account.id,
      achievement_id: id,
      at: at
    }

  defp event(event), do: Mod.handle_event(:achievement_completed, event, %{})

  defp loaded(character, account, completed_ids \\ []),
    do: %ProgressLoaded{
      character_id: character.id,
      account_id: account.id,
      completed_ids: completed_ids
    }

  defp filter(payload),
    do: Mod.filter(:progress_loaded, payload, %{settings: Hooks.settings(:account_achievements)})

  test "it listens to one event and filters one hook" do
    assert Mod.hooks() == [filter: [progress_loaded: 50], event: [:achievement_completed]]
  end

  describe "a completion" do
    test "is recorded for the account with the character that got there first", %{
      account: account,
      character: first
    } do
      second = create_character!(account.id, %{name: "Alt#{System.unique_integer([:positive])}"})

      assert {:ok, _} = event(completed(first, account, @quest_achievement, @early))
      assert {:ok, _} = event(completed(second, account, @quest_achievement, @late))

      assert [%{achievement_id: @quest_achievement, first_character_id: id, completed_at: @early}] =
               Completions.for_account(account.id)

      assert id == first.id
    end

    test "of an excluded category is not recorded", %{account: account, character: character} do
      for id <- [@class_achievement, @realm_first, 1249, 2475],
          do: event(completed(character, account, id))

      assert Completions.for_account(account.id) == []

      put_settings(%{exclude: ""})
      event(completed(character, account, @class_achievement))
      assert [%{achievement_id: @class_achievement}] = Completions.for_account(account.id)
    end

    test "with no account is ignored" do
      assert {:ok, _} =
               event(%AchievementCompleted{
                 character_id: 1,
                 account_id: nil,
                 achievement_id: @quest_achievement
               })
    end
  end

  describe "progress_loaded" do
    test "grants what another character of the account completed, with the time it was done", %{
      account: account,
      character: first
    } do
      second = create_character!(account.id, %{name: "Alt#{System.unique_integer([:positive])}"})
      event(completed(first, account, @quest_achievement, @early))

      assert %ProgressLoaded{grants: [grant]} = filter(loaded(second, account))
      assert %{achievement_id: @quest_achievement, completed_at: @early, title?: true} = grant
    end

    test "does not grant what the character completed itself, or another account's", %{
      account: account,
      character: character
    } do
      other_account = create_account()

      other =
        create_character!(other_account.id, %{
          name: "Other#{System.unique_integer([:positive])}",
          race: 1,
          faction_id: 167
        })

      event(completed(character, account, @quest_achievement))
      event(completed(other, other_account, @quest_achievement))

      assert %ProgressLoaded{grants: []} =
               filter(loaded(character, account, [@quest_achievement]))

      assert %ProgressLoaded{grants: [%{achievement_id: @quest_achievement}]} =
               filter(loaded(character, account))

      assert %ProgressLoaded{grants: [%{achievement_id: @quest_achievement}]} =
               filter(loaded(other, other_account))
    end

    test "share_titles off grants no titles", %{account: account, character: character} do
      event(completed(character, account, @quest_achievement))
      put_settings(%{share_titles: false})
      assert %ProgressLoaded{grants: [%{title?: false}]} = filter(loaded(character, account))
    end

    test "an exclude setting changed after the recording still holds", %{
      account: account,
      character: character
    } do
      put_settings(%{exclude: ""})
      event(completed(character, account, @class_achievement))
      assert %ProgressLoaded{grants: [_]} = filter(loaded(character, account))

      put_settings(%{exclude: "class"})
      assert %ProgressLoaded{grants: []} = filter(loaded(character, account))
    end

    test "a character with no account is left as it is", %{character: character} do
      payload = %ProgressLoaded{character_id: character.id, account_id: nil, completed_ids: []}
      assert filter(payload) == payload
    end
  end

  describe "backfill on enable" do
    setup %{account: account, character: first} do
      second = create_character!(account.id, %{name: "Alt#{System.unique_integer([:positive])}"})

      Achievements.save_all(first.id, [
        %{achievement_id: @quest_achievement, data0: 1, data1: 0, date_completed: @late}
      ])

      Achievements.save_all(second.id, [
        %{achievement_id: @quest_achievement, data0: 1, data1: 0, date_completed: @early}
      ])

      Achievements.save_all(first.id, [
        %{achievement_id: @class_achievement, data0: 1, data1: 0, date_completed: @early}
      ])

      # a completion another module gave is not a completion by play
      Achievements.save_account_grants(second.id, [
        %{achievement_id: 1721, data0: 1, data1: 0, date_completed: @early}
      ])

      # and an unfinished one is not a completion at all
      Achievements.save_all(first.id, [
        %{achievement_id: 1722, data0: 1, data1: 0, date_completed: nil}
      ])

      {:ok, second: second}
    end

    test "reads every account's completions once, the earliest character first, skipping excluded ones",
         %{account: account, second: second} do
      assert :ok = Backfill.run(batch: 2)

      assert [%{achievement_id: @quest_achievement, first_character_id: id, completed_at: @early}] =
               Completions.for_account(account.id)

      assert id == second.id
    end

    test "runs once: a second run, and a run with the setting off, change nothing", %{
      account: account
    } do
      put_settings(%{backfill_on_enable: false})
      assert :skipped = Backfill.run()
      assert Completions.for_account(account.id) == []

      put_settings(%{backfill_on_enable: true})
      assert :ok = Backfill.run()
      assert length(Completions.for_account(account.id)) == 1
      BezgelorDb.Repo.delete_all(BezgelorMod.AccountAchievements.Completion)
      assert :skipped = Backfill.run()
      assert Completions.for_account(account.id) == []
    end
  end
end
