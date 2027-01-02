defmodule BezgelorWorld.Quest.AccountCurrencyFailStore do
  @moduledoc "The database quest store whose account currency grant fails while `:fail_account_currency` is set."
  @behaviour BezgelorWorld.Quest.Store
  alias BezgelorWorld.Quest.DbStore

  def transactional?, do: true

  @impl true
  defdelegate load(id), to: DbStore
  @impl true
  defdelegate save_quest(id, quest), to: DbStore
  @impl true
  defdelegate delete_quest(id, quest_id), to: DbStore
  @impl true
  defdelegate complete_quest(id, quest), to: DbStore
  @impl true
  defdelegate save_experience(id, xp, level, rest), to: DbStore
  @impl true
  defdelegate add_currency(id, type, amount), to: DbStore
  @impl true
  defdelegate add_elder_points(id, amount, week_start, rules), to: DbStore
  @impl true
  defdelegate queue_elder_points(id, amount, week_start, rules, told), to: DbStore

  @impl true
  def add_account_currency(account_id, currency_id, amount, details) do
    if Process.get(:fail_account_currency),
      do: {:error, :injected},
      else: DbStore.add_account_currency(account_id, currency_id, amount, details)
  end
end

defmodule BezgelorWorld.Quest.AccountCurrencyRewardTest do
  @moduledoc """
  Quest2Reward type 7 is the client's Quest2RewardType_AccountCurrency: objectId
  an AccountCurrencyType, objectAmount the amount (issue #384). A Claim to Stake
  (10526, Dominion) gives 1 OmniBit; The Primal Matrix (10604) gives 5000 Violet
  Essence. The balance belongs to the account and the client is told by
  ServerAccountCurrencyGrant (oracle-tested in client_oracle/account_packets_test.exs).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Characters}
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Quest.{AccountCurrencyFailStore, DbStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @omnibits 6
  @violet_essence 18

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, AccountCurrencyFailStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {account, character} = account_with_character()
    {:ok, account: account, character: Characters.get_character(character.id)}
  end

  defp achieve(character, quest_id) do
    DbStore.save_quest(character.id, %{id: quest_id, state: 2, flags: 0, objectives: [], reset: nil})
  end

  defp info(character, account) do
    %{
      character: %{
        id: character.id,
        account_id: account.id,
        level: character.level,
        total_xp: character.total_xp || 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: 166
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: 1
    }
  end

  defp grants({_info, out}), do: for({:player, :server_account_currency_grant, bin} <- out, do: bin)

  defp achieved_log(id), do: QuestLog.new([%{id: id, state: 2, flags: 0, objectives: [], reset: nil}])

  test "the turn-in lists the reward as an account currency of its quest" do
    {:ok, _log, events} = QuestLog.complete(achieved_log(10526), 10526, 0, false, %{scripted: true})
    assert {:account_currency, @omnibits, 1, 10526} in events
    refute Enum.any?(events, &match?({:unhandled_reward, _, _}, &1))
  end

  test "all six quests with type 7 rewards list their currencies" do
    for {quest, expected} <- [
          {10525, [{6, 1}]},
          {10526, [{6, 1}]},
          {10600, [{15, 100}, {16, 100}, {17, 100}]},
          {10601, [{15, 100}, {16, 100}, {17, 100}]},
          {10604, [{18, 5000}]},
          {10605, [{18, 5000}]}
        ] do
      {:ok, _log, events} = QuestLog.complete(achieved_log(quest), quest, 0, false, %{scripted: true})
      got = for {:account_currency, id, amount, ^quest} <- events, do: {id, amount}
      assert Enum.sort(got) == expected, "quest #{quest}"
      refute Enum.any?(events, &match?({:unhandled_reward, _, _}, &1))
    end
  end

  test "A Claim to Stake gives 1 OmniBit to the account, once, and tells the client", %{account: account, character: c} do
    achieve(c, 10526)
    result = PlayerQuests.finish(info(c, account), 10526)

    assert AccountCurrencies.balance(account.id, @omnibits) == 1
    assert [bin] = grants(result)

    # type 5 bits, then the new balance (the client stores it)
    reader = PacketReader.new(bin)
    {:ok, type, reader} = PacketReader.read_bits(reader, 5)
    {:ok, new_amount, _} = PacketReader.read_bits(reader, 64)
    assert {type, new_amount} == {@omnibits, 1}

    # Turning in again changes nothing; the player is told the quest is finished.
    {info, _} = result
    assert {_, [{:player, :server_chat, _}]} = PlayerQuests.finish(info, 10526)
    assert AccountCurrencies.balance(account.id, @omnibits) == 1
  end

  test "The Primal Matrix gives 5000 Violet Essence", %{account: account, character: c} do
    achieve(c, 10604)
    PlayerQuests.finish(info(c, account), 10604)
    assert AccountCurrencies.balance(account.id, @violet_essence) == 5000
  end

  test "a failed grant undoes the turn-in; trying again grants once", %{account: account, character: c} do
    achieve(c, 10526)
    info = info(c, account)

    Process.put(:fail_account_currency, true)
    # (The player is told to try again.)
    assert {^info, [{:player, :server_chat, _}]} = PlayerQuests.finish(info, 10526)
    Process.delete(:fail_account_currency)

    assert AccountCurrencies.balance(account.id, @omnibits) == 0
    assert QuestLog.quest_state(info(Characters.get_character(c.id), account).quests, 10526) == 2

    PlayerQuests.finish(info(Characters.get_character(c.id), account), 10526)
    assert AccountCurrencies.balance(account.id, @omnibits) == 1
  end
end
