defmodule BezgelorWorld.Storefront.LearningToShopTest do
  @moduledoc """
  "Learning to Shop" (10510) asks for an OmniBit that only the arkship's "A Claim to Stake" gives;
  a character that started on the planet never had one (production 2026-12-03: 134 of the 245
  accounts holding the quest). The account gets its first OmniBit with the quest, once.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{AccountCurrencies, Quests, Titles}
  alias BezgelorProtocol.Packets.World.ServerAccountCurrencyGrant
  alias BezgelorWorld.Inventory
  alias BezgelorWorld.Quest.{Info, ObjectiveRules, QuestLog}
  alias BezgelorWorld.Rewards.Login
  alias BezgelorWorld.Storefront.LearningToShop
  alias BezgelorWorld.Zone.PlayerQuests

  @omnibits 6
  # Item2 "Title: Smart Shopper" (AccountItem 875); objective 21267 asks for it.
  @smart_shopper 86_245

  setup do
    {account, character} = account_with_character()
    {:ok, account: account, character: character}
  end

  test "an account that never had an OmniBit gets one, once", %{account: a, character: c} do
    assert [%ServerAccountCurrencyGrant{type: @omnibits, new_amount: 1}] =
             LearningToShop.grant(a.id, c.id)

    assert LearningToShop.grant(a.id, c.id) == []
    assert AccountCurrencies.balance(a.id, @omnibits) == 1
  end

  test "an account that earned one (A Claim to Stake) gets none", %{account: a, character: c} do
    {:ok, 1} = AccountCurrencies.add(a.id, @omnibits, 1, "quest")
    {:ok, 0} = AccountCurrencies.subtract(a.id, @omnibits, 1, "spend")

    assert LearningToShop.grant(a.id, c.id) == []
    assert AccountCurrencies.balance(a.id, @omnibits) == 0
  end

  test "world entry gives it to a character holding Learning to Shop", %{account: a, character: c} do
    assert LearningToShop.world_entry(c) == []

    {:ok, _} = Quests.accept_quest(c.id, LearningToShop.quest_id())

    assert [%ServerAccountCurrencyGrant{type: @omnibits, new_amount: 1}] =
             LearningToShop.world_entry(c)

    # The world entry packets carry it, and only the first time.
    assert LearningToShop.world_entry(c) == []
    refute Enum.any?(Login.packets(c), &match?(%ServerAccountCurrencyGrant{}, &1))
    assert AccountCurrencies.balance(a.id, @omnibits) == 1
  end

  test "accepting the quest gives it", %{account: a, character: c} do
    info = %{
      character: %{id: c.id, account_id: a.id, level: 3, race: 1, class: 1, faction_id: 167},
      quests: BezgelorWorld.Quest.QuestLog.new()
    }

    # Accepted as a tester's force-accept does it (QuestLog.force_accept/2): the same state change
    # as a player's accept, without the quest's client prerequisites.
    quest = LearningToShop.quest_id()
    result = BezgelorWorld.Quest.QuestLog.force_accept(info.quests, quest)
    {_info, out} = PlayerQuests.command(info, :gm_add, quest, result)

    assert Enum.any?(out, &match?({:player, :server_account_currency_grant, _}, &1))
    assert AccountCurrencies.balance(a.id, @omnibits) == 1
  end

  describe "a Smart Shopper title the character already has (report 1283)" do
    # The player bought the title, abandoned the quest and took it again: the step never counted and
    # the free OmniBit was spent. Accepting now counts what the character already has.

    defp accept(a, c) do
      info = %{
        character: %{id: c.id, account_id: a.id, level: 3, race: 1, class: 1, faction_id: 167},
        quests: QuestLog.new()
      }

      quest = LearningToShop.quest_id()
      PlayerQuests.command(info, :gm_add, quest, QuestLog.force_accept(info.quests, quest))
    end

    defp title_step_done?(info) do
      {:ok, info_q} = Info.get(LearningToShop.quest_id())
      index = Enum.find_index(info_q.objectives, &(&1.id == 21_267))
      QuestLog.objective_complete?(info.quests, LearningToShop.quest_id(), index)
    end

    test "the step names the store item" do
      {:ok, info_q} = Info.get(LearningToShop.quest_id())
      step = Enum.find(info_q.objectives, &(&1.id == 21_267))
      assert ObjectiveRules.store_items(step) == [@smart_shopper]
    end

    test "the item in the bags counts when the quest is taken", %{account: a, character: c} do
      {:ok, model} = Inventory.create(Inventory.load(c.id), @smart_shopper, 1)
      {:ok, _} = Inventory.commit(model)

      {info, _out} = accept(a, c)
      assert title_step_done?(info)
    end

    test "the title already learned counts too", %{account: a, character: c} do
      :ok =
        Titles.save(c.id, %{title_id: smart_shopper_title(), time_remaining: 0, revoked: false})

      {info, _out} = accept(a, c)
      assert title_step_done?(info)
    end

    test "a character with neither still has to redeem it", %{account: a, character: c} do
      {info, _out} = accept(a, c)
      refute title_step_done?(info)
    end
  end

  describe "a quest taken before the server looked (issue 1263)" do
    # The character holds the quest with its step open and has the title already. Only accepting looked for it, so
    # nothing counted it afterwards. The step is looked at again each time the player enters a world (login or a
    # teleport to another world).

    defp holding(a, c) do
      {info, _out} = accept(a, c)
      refute title_step_done?(info)
      info
    end

    test "the title learned counts when the player enters a world", %{account: a, character: c} do
      info = holding(a, c)

      :ok =
        Titles.save(c.id, %{title_id: smart_shopper_title(), time_remaining: 0, revoked: false})

      {info, out} = PlayerQuests.entered(info)
      assert title_step_done?(info)
      assert Enum.any?(out, &match?({:player, :server_quest_objective_update, _}, &1))

      assert QuestLog.quest_state(info.quests, LearningToShop.quest_id()) ==
               QuestLog.state(:achieved)

      # The next world has nothing left to count.
      {_info, again} = PlayerQuests.entered(info)
      refute Enum.any?(again, &match?({:player, :server_quest_objective_update, _}, &1))
    end

    test "the item in the bags counts too", %{account: a, character: c} do
      info = holding(a, c)
      {:ok, model} = Inventory.create(Inventory.load(c.id), @smart_shopper, 1)
      {:ok, _} = Inventory.commit(model)

      {info, _out} = PlayerQuests.entered(info)
      assert title_step_done?(info)
    end

    test "a revoked title, or none, leaves the step open", %{account: a, character: c} do
      info = holding(a, c)
      {info, _out} = PlayerQuests.entered(info)
      refute title_step_done?(info)

      :ok =
        Titles.save(c.id, %{title_id: smart_shopper_title(), time_remaining: 0, revoked: true})

      {info, _out} = PlayerQuests.entered(info)
      refute title_step_done?(info)
    end
  end

  # The CharacterTitle the item teaches (its use spell's TitleGrant effect).
  defp smart_shopper_title do
    %{spell4IdOnActivate: spell} = BezgelorData.Store.get_item_special(@smart_shopper)

    %{dataBits00: title} =
      Enum.find(BezgelorData.Store.get_spell4_effects(spell), &(Map.get(&1, :effectType) == 0x42))

    title
  end
end
