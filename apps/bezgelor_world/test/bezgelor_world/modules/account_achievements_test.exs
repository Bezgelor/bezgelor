defmodule BezgelorWorld.Modules.AccountAchievementsTest do
  @moduledoc """
  Account-wide achievements (apps/bezgelor_mod_account_achievements) enabled through the registry, at the two
  call sites in the progress tracker: a character that completes an achievement, and a second character of the
  account that enters the world afterwards.
  """
  use BezgelorDb.DataCase

  @moduletag :capture_log

  import BezgelorWorld.TestHelpers, only: [wait_until: 1]

  alias Bezgelor.Modules
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, MemoryStore, Titles}

  # Achievement 1720 is completed by quest 6167 and gives title 71 (progress/tracker_test.exs).
  @achievement 1720
  @title 71

  setup do
    on_exit(fn ->
      Bezgelor.Hooks.put_table(%{})

      for id <- Process.get(:characters, []),
          do:
            (
              Progress.stop(id)
              MemoryStore.reset(id)
            )
    end)

    :ok = Modules.reload()
    {account, first} = account_with_character()
    second = create_character!(account.id, %{name: "Second#{System.unique_integer([:positive])}"})
    for c <- [first, second], do: MemoryStore.reset(c.id)
    Process.put(:characters, [first.id, second.id])
    {:ok, account: account, first: first, second: second}
  end

  defp start(character, account),
    do:
      Progress.start_tracker(
        self(),
        Map.merge(
          Map.take(character, [
            :id,
            :name,
            :level,
            :race,
            :class,
            :faction_id,
            :active_path,
            :world_id,
            :world_zone_id
          ]),
          %{account_id: account.id, level: 3}
        )
      )

  defp state(character) do
    {:ok, state} = Progress.state(character.id)
    state
  end

  # the module's process handles the event after the tracker sent it: wait for its row
  defp await_completion(account) do
    wait_until(fn ->
      BezgelorMod.AccountAchievements.Completions.for_account(account.id) != []
    end)
  end

  test "with the module off, a second character does not get the achievement", ctx do
    {:ok, _} = start(ctx.first, ctx.account)
    Progress.publish(ctx.first.id, {:quest_complete, 6167})
    assert Achievements.completed?(state(ctx.first).achievements, @achievement)
    Progress.stop(ctx.first.id)

    {:ok, _} = start(ctx.second, ctx.account)
    refute Achievements.completed?(state(ctx.second).achievements, @achievement)
  end

  test "with the module on, what one character completes the account's other characters have at login",
       ctx do
    :ok = Modules.enable(:account_achievements)

    {:ok, _} = start(ctx.first, ctx.account)
    Progress.publish(ctx.first.id, {:quest_complete, 6167})
    assert Achievements.completed?(state(ctx.first).achievements, @achievement)
    await_completion(ctx.account)

    {:ok, _} = start(ctx.second, ctx.account)
    assert Achievements.completed?(state(ctx.second).achievements, @achievement)
    assert Titles.owned?(state(ctx.second).titles, @title)
    assert MemoryStore.account_granted?(ctx.second.id, @achievement)
  end

  test "share_titles off shares the achievement but not its title", ctx do
    :ok = Modules.enable(:account_achievements)
    :ok = Modules.put_setting(:account_achievements, :share_titles, false)

    {:ok, _} = start(ctx.first, ctx.account)
    Progress.publish(ctx.first.id, {:quest_complete, 6167})
    assert {:ok, _} = Progress.state(ctx.first.id)
    await_completion(ctx.account)

    {:ok, _} = start(ctx.second, ctx.account)
    assert Achievements.completed?(state(ctx.second).achievements, @achievement)
    refute Titles.owned?(state(ctx.second).titles, @title)
  end

  test "disabling the module stops the sharing at once", ctx do
    :ok = Modules.enable(:account_achievements)
    {:ok, _} = start(ctx.first, ctx.account)
    Progress.publish(ctx.first.id, {:quest_complete, 6167})
    assert {:ok, _} = Progress.state(ctx.first.id)
    await_completion(ctx.account)

    :ok = Modules.disable(:account_achievements)
    {:ok, _} = start(ctx.second, ctx.account)
    refute Achievements.completed?(state(ctx.second).achievements, @achievement)
  end
end
