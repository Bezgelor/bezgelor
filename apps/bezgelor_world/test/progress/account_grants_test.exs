defmodule BezgelorWorld.Progress.AccountGrantsTest do
  @moduledoc """
  Hook `progress_loaded` at its call site: the achievements a module grants a character as it enters the world,
  and hook `achievement_completed` at the one that completes them.
  """
  use ExUnit.Case, async: false

  @moduletag :capture_log

  alias Bezgelor.Hooks
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Progress.{Achievements, AccountGrants, Engine, MemoryStore, Titles}

  @character_id 7101
  @account_id 91
  # Achievement 1720 is completed by quest 6167 and gives title 71 (tracker_test.exs).
  @achievement 1720
  @title 71
  @at ~U[2026-11-01 12:00:00Z]

  defmodule Granter do
    def filter(:progress_loaded, payload, _ctx) do
      %{
        payload
        | grants: [
            %{
              achievement_id: 1720,
              completed_at: ~U[2026-11-01 12:00:00Z],
              title?: :persistent_term.get(:account_grants_test_title, false)
            }
          ]
      }
    end
  end

  defp character,
    do: %{
      id: @character_id,
      name: "Granted",
      level: 3,
      race: 1,
      class: 1,
      faction_id: 167,
      active_path: 0,
      world_id: 426,
      world_zone_id: 0,
      account_id: @account_id
    }

  defp loaded(rows \\ []),
    do: %{achievements: rows, titles: [], active_title: 0, reputations: %{}}

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(BezgelorDb.Repo, shared: true)
    MemoryStore.reset(@character_id)

    on_exit(fn ->
      Hooks.put_table(%{})
      Progress.stop(@character_id)
      MemoryStore.reset(@character_id)
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end)

    :ok
  end

  defp grant_filter(title? \\ false) do
    :persistent_term.put(:account_grants_test_title, title?)
    Hooks.put_table(%{progress_loaded: [{Granter, :granter, 10}]})
  end

  describe "AccountGrants.apply/2" do
    test "with no module on the hook the rows are left as they are and nothing is saved" do
      assert {%{achievements: []}, []} = AccountGrants.apply(loaded(), character())
      assert {:ok, %{achievements: []}} = {:ok, MemoryStore.load(@character_id)}
    end

    test "a grant becomes a completed row at the time the module gave, and is saved as an account grant" do
      grant_filter()
      {loaded, titles} = AccountGrants.apply(loaded(), character())

      assert [%{achievement_id: @achievement, date_completed: @at}] = loaded.achievements
      assert Achievements.completed?(Achievements.new(loaded.achievements), @achievement)
      assert titles == []

      assert [%{achievement_id: @achievement, date_completed: @at}] =
               MemoryStore.load(@character_id).achievements

      assert MemoryStore.account_granted?(@character_id, @achievement)
    end

    test "an achievement the character completed itself is not granted again" do
      grant_filter()

      own = %{
        achievement_id: @achievement,
        data0: 1,
        data1: 0,
        date_completed: ~U[2026-10-01 00:00:00Z]
      }

      {loaded, _} = AccountGrants.apply(loaded([own]), character())
      assert [^own] = loaded.achievements
      refute MemoryStore.account_granted?(@character_id, @achievement)
    end

    test "title? asks for the achievement's title" do
      grant_filter(true)
      assert {_, [@title]} = AccountGrants.apply(loaded(), character())
    end
  end

  test "a tracker starts with the granted achievement already in the list, the title after it" do
    grant_filter(true)
    {:ok, _} = Progress.start_tracker(self(), character())
    {:ok, state} = Progress.state(@character_id)
    assert Achievements.completed?(state.achievements, @achievement)
    assert Titles.owned?(state.titles, @title)
  end

  test "a granted completion is not announced as an achievement_completed event" do
    grant_filter()
    Process.register(self(), :account_grants_events)

    Hooks.put_table(%{
      :progress_loaded => [{Granter, :granter, 10}],
      {:event, :achievement_completed} => [{:watcher, :account_grants_events}]
    })

    {:ok, _} = Progress.start_tracker(self(), character())
    {:ok, _} = Progress.state(@character_id)
    refute_receive {:bezgelor_event, :achievement_completed, _}, 100
  end

  test "completing an achievement emits achievement_completed with the account and the completion time" do
    Process.register(self(), :account_grants_events)
    Hooks.put_table(%{{:event, :achievement_completed} => [{:watcher, :account_grants_events}]})
    {:ok, _} = Progress.start_tracker(self(), character())
    Progress.publish(@character_id, {:quest_complete, 6167})
    assert {:ok, _} = Progress.state(@character_id)

    assert_receive {:bezgelor_event, :achievement_completed,
                    %Bezgelor.Hooks.AchievementCompleted{
                      character_id: @character_id,
                      account_id: @account_id,
                      achievement_id: @achievement,
                      at: %DateTime{}
                    }}
  end

  test "Engine.handle returns the module event beside the other effects" do
    state =
      Engine.new(
        1,
        "E",
        %{
          level: 3,
          race: 1,
          class: 1,
          faction_id: 167,
          active_path: 0,
          world_id: 426,
          account_id: 5
        },
        loaded()
      )

    {_, effects} = Engine.handle(state, {:quest_complete, 6167}, @at)

    assert [
             {:module_event, :achievement_completed,
              %{account_id: 5, achievement_id: @achievement, at: @at}}
           ] =
             Enum.filter(
               effects,
               &match?(
                 {:module_event, :achievement_completed, %{achievement_id: @achievement}},
                 &1
               )
             )
  end
end
