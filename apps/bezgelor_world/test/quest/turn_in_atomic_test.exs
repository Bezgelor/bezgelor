defmodule BezgelorWorld.Quest.FlakyStore do
  @moduledoc """
  The database quest store with a failure injected: set `Process.put(:flaky_fail, name)`
  and the next call of that store function raises (a crash half way through a turn-in).
  """
  @behaviour BezgelorWorld.Quest.Store

  alias BezgelorWorld.Quest.DbStore

  def transactional?, do: true

  defp maybe_fail(name) do
    if Process.get(:flaky_fail) == name, do: raise("injected failure in #{name}")
  end

  @impl true
  def load(id), do: DbStore.load(id)
  @impl true
  def save_quest(id, quest), do: (maybe_fail(:save_quest) || DbStore.save_quest(id, quest))
  @impl true
  def delete_quest(id, quest_id), do: (maybe_fail(:delete_quest) || DbStore.delete_quest(id, quest_id))
  @impl true
  def complete_quest(id, quest), do: (maybe_fail(:complete_quest) || DbStore.complete_quest(id, quest))
  @impl true
  def save_experience(id, xp, level, rest), do: (maybe_fail(:save_experience) || DbStore.save_experience(id, xp, level, rest))
  @impl true
  def add_currency(id, type, amount), do: (maybe_fail(:add_currency) || DbStore.add_currency(id, type, amount))
  @impl true
  defdelegate queue_elder_points(id, amount, week_start, rules, told), to: DbStore
  @impl true
  def add_elder_points(id, amount, week_start, rules),
    do: (maybe_fail(:add_elder_points) || DbStore.add_elder_points(id, amount, week_start, rules))
  @impl true
  def add_account_currency(account_id, currency_id, amount, details),
    do: (maybe_fail(:add_account_currency) || DbStore.add_account_currency(account_id, currency_id, amount, details))
end

defmodule BezgelorWorld.Quest.TurnInAtomicTest do
  @moduledoc """
  A quest turn-in is one unit (`BezgelorWorld.Zone.PlayerQuests.complete/5`): the
  completion record, the experience, the credits and the items are written in one
  database transaction, so rewards are granted exactly once, also when a write
  fails half way (a crash) and when the player logs out and in again.

  "Reporting for Duty" (3480) turned in at Deadeye Brightland: 152 XP and 83 copper.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Quests}
  alias BezgelorWorld.Quest.{DbStore, FlakyStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @quest 3480
  @brightland 11063
  @xp 152
  @credits 83

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, FlakyStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {_account, character} = account_with_character()
    {:ok, _} = Characters.set_experience(character.id, 1710, 3) |> then(&{:ok, &1})

    # Achieved: every objective done, waiting for the turn-in.
    DbStore.save_quest(character.id, %{id: @quest, state: 2, flags: 2, objectives: [3, 1000], reset: nil})
    {:ok, character: Characters.get_character(character.id)}
  end

  defp info(character) do
    %{
      character: %{
        id: character.id,
        level: character.level,
        total_xp: character.total_xp || 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: 167
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: 1
    }
  end

  defp turn_in(info), do: PlayerQuests.complete(info, @quest, 0, false, %{visible_creatures: [@brightland]})

  defp snapshot(character_id) do
    character = Characters.get_character(character_id)
    {:ok, currency} = Characters.get_or_create_currency(character_id)

    %{
      xp: character.total_xp,
      gold: currency.gold,
      history: Quests.has_completed?(character_id, @quest),
      active_rows: length(Quests.get_active_quests(character_id))
    }
  end

  test "a clean turn-in grants the experience and the credits once", %{character: c} do
    before = snapshot(c.id)
    {info, out} = turn_in(info(c))

    assert out != []
    after_once = snapshot(c.id)
    assert after_once.xp == before.xp + @xp
    assert after_once.gold == before.gold + @credits
    assert after_once.history and after_once.active_rows == 0
    assert info.character.total_xp == before.xp + @xp
  end

  test "a second turn-in grants nothing, and neither does one after logging out and in", %{character: c} do
    {info, _} = turn_in(info(c))
    done = snapshot(c.id)

    # The same session again: refused, and the player is told so in one chat line.
    assert {_info, [{:player, :server_chat, _}]} = turn_in(info)
    assert snapshot(c.id) == done

    # A fresh session: the log is read back from the database.
    relogged = info(Characters.get_character(c.id))
    assert QuestLog.quest_state(relogged.quests, @quest) == 3
    assert {_info, [{:player, :server_chat, _}]} = turn_in(relogged)
    assert snapshot(c.id) == done
  end

  test "Mining Opportunity can be turned in after taking it again and logging back in", %{
    character: c
  } do
    pike = %{visible_creatures: [21_146]}
    Characters.set_experience(c.id, BezgelorWorld.Quest.Experience.min_xp_for_level(9), 9)
    {done, _} = PlayerQuests.complete(info(Characters.get_character(c.id)), 5284, 0, false, pike)
    assert Quests.completion_count(c.id, 5284) == 1

    {retaken, _} = PlayerQuests.accept(done, 5284, PlayerQuests.no_item(), pike)
    assert QuestLog.quest_state(retaken.quests, 5284) == 2

    relogged = info(Characters.get_character(c.id))
    assert QuestLog.quest_state(relogged.quests, 5284) == 2
    {done, _} = PlayerQuests.complete(relogged, 5284, 0, false, pike)
    assert Quests.completion_count(c.id, 5284) == 2

    assert {_, [{:player, :server_chat, _}]} = PlayerQuests.complete(done, 5284, 0, false, pike)
    assert Quests.completion_count(c.id, 5284) == 2
  end

  for point <- [:save_experience, :add_currency, :complete_quest] do
    test "a failure at #{point} undoes the whole turn-in; trying again grants everything once", %{character: c} do
      before = snapshot(c.id)
      info = info(c)

      Process.put(:flaky_fail, unquote(point))
      # The player is told that nothing was saved, and nothing else.
      assert {^info, [{:player, :server_chat, _}]} = turn_in(info)
      Process.delete(:flaky_fail)

      # Nothing was granted, the quest is still waiting to be turned in.
      assert snapshot(c.id) == before
      assert QuestLog.quest_state(info(Characters.get_character(c.id)).quests, @quest) == 2

      {_info, out} = turn_in(info(Characters.get_character(c.id)))
      assert out != []
      after_retry = snapshot(c.id)
      assert after_retry.xp == before.xp + @xp
      assert after_retry.gold == before.gold + @credits

      # And once more changes nothing.
      assert {_, [{:player, :server_chat, _}]} = turn_in(info(Characters.get_character(c.id)))
      assert snapshot(c.id) == after_retry
    end
  end
end
