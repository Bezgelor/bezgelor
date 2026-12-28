defmodule BezgelorWorld.Quest.PublicEventPayCompareTest do
  @moduledoc """
  What a public event other than the SuperMall's pays, and what it writes to the ledger, checked against literal
  values so that the same file can run on any branch: a plain reward through the shared reward function, and the
  Quest2Reward type 7 OmniBit through the quest hand-in.

  The zone's pay of a public event reaches the same function: `Zone.Instance` applies `{:reward, guid, actions}` with
  `PlayerQuests.reward/2`, and a non-run event's end reward (`Rewards.for_event/2`) is a list of these actions. The
  OmniBit of a quest reward is written by `PlayerQuests.finish/2` (the quest hand-in), the call a turn-in makes.

  Values written out: ColdCash (currency 9) balance, the item in the bags, the OmniBit (account currency 6) balance
  and its ledger row (`account_currency_transactions`: currency, delta, balance, reason, details).
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Characters, Inventory}
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Zone.PlayerQuests

  @cold_cash 9
  @omnibit 6
  @pack 85_133
  # A quest id of a quest reward that is not the SuperMall's, and an event id of a plain event.
  @turn_in_quest 10_526
  @event 4_242

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {account, character} = account_with_character()
    {:ok, account: account, character: Characters.get_character(character.id)}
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

  defp ledger(account) do
    for t <- AccountCurrencies.transactions(account.id), t.currency_id == @omnibit do
      {t.currency_id, t.delta, t.balance, t.reason, t.details}
    end
  end

  defp bag_items(character),
    do: Inventory.get_items(character.id, :bag) |> Enum.count(&(&1.item_id == @pack))

  test "a plain reward of a non-mall event pays its ColdCash, its item and its account currency, as before",
       %{account: account, character: character} do
    assert Inventory.money(character.id)[@cold_cash] in [nil, 0]

    actions = [
      {:currency, @cold_cash, 50},
      {:item, @pack, 1},
      {:account_currency, @omnibit, 2, @event}
    ]

    {_info, _out} = PlayerQuests.reward(info(character, account), actions)

    assert Inventory.money(character.id)[@cold_cash] == 50
    assert bag_items(character) == 1
    assert AccountCurrencies.balance(account.id, @omnibit) == 2

    # One ledger row: the grant of 2 with the reason "quest" and the event's id as its quest_id.
    assert ledger(account) == [{@omnibit, 2, 2, "quest", %{"quest_id" => @event}}]
  end

  test "the Quest2Reward type 7 OmniBit of a quest hand-in is granted once, with its own ledger row",
       %{account: account, character: character} do
    _ =
      DbStore.save_quest(character.id, %{
        id: @turn_in_quest,
        state: 2,
        flags: 0,
        objectives: [],
        reset: nil
      })

    _ = PlayerQuests.finish(info(character, account), @turn_in_quest)

    assert AccountCurrencies.balance(account.id, @omnibit) == 1

    assert ledger(account) == [{@omnibit, 1, 1, "quest", %{"quest_id" => @turn_in_quest}}]
  end

  # A public event other than the SuperMall's, at its gold tier, for a level 20 member. Its reward is the designed
  # one of `PublicEvent.Rewards` (`for_event/2`): experience and credits (currency 1), and nothing else. No
  # ordinary public event pays OmniBits, a Promotional Pack or ColdCash; the table has no such row.
  @credits 1

  test "a non-mall public event's gold reward pays its credits and nothing to OmniBits, items or the ledger",
       %{account: account, character: character} do
    # The gold reward of a non-mall event at level 20, as the table gives it: difficulty 5 (xp x2.0, cash x25),
    # xp 2.0 x 3283 (XpPerLevel 20) = 6566 with ExpReason 17 (PublicEvent), and credits 20 ^ 1.93 x 25 = 8108.
    actions = Rewards.for_event(3, 20)
    assert actions == [{:xp, 6_566, 17}, {:currency, @credits, 8_108}]

    credits = for {:currency, @credits, n} <- actions, reduce: 0, do: (sum -> sum + n)

    {_info, _out} = PlayerQuests.reward(info(character, account), actions)

    assert Map.get(Inventory.money(character.id), @credits, 0) == credits
    assert Inventory.get_items(character.id, :bag) == []
    assert AccountCurrencies.balance(account.id, @omnibit) == 0
    assert ledger(account) == []
  end
end
