defmodule BezgelorWorld.LiveEvents.ColdCashTest do
  @moduledoc """
  ColdCash (CurrencyType 9) and the two "To the Lofty Outlet" quests (9829 Dominion, 9830 Exile):
  taken from Papa Phineas, the mall entered, Papa Phineas' hologram visited, and turned in for 50
  ColdCash that stays on the character. Before ColdCash was stored the turn-in rolled back.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.{Characters, Inventory, Quests}
  alias BezgelorDb.Schema.CharacterCurrency
  alias BezgelorProtocol.Packets.World.ServerCombatReward
  alias BezgelorWorld.{LiveEvents}
  alias BezgelorWorld.Quest.{DbStore, Info, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @cold_cash 9
  @mall 3094
  @grand_entrance 4671
  # Papa Phineas' hologram in the mall (WorldLocation2 49321).
  @hologram {464.0, -908.1, 297.8}

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    {_account, character} = account_with_character()
    {:ok, character: character}
  end

  defp info(character, faction) do
    %{
      character: %{
        id: character.id,
        level: 15,
        total_xp: 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: faction
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: 1
    }
  end

  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  defp progress(info, quest_id), do: info.quests.quests[quest_id].objectives

  test "ColdCash is stored, capped at the client's 5000, and sent as Money[8]", %{character: c} do
    assert Inventory.currency_field(@cold_cash) == :cold_cash
    assert CharacterCurrency.currency_info(:cold_cash).max == 5_000
    assert {:ok, 50} = DbStore.add_currency(c.id, @cold_cash, 50)
    assert cold_cash(c.id) == 50
    assert {:ok, 5_000} = DbStore.add_currency(c.id, @cold_cash, 6_000)
    assert %{stat: 8, new_value: 5_000} = ServerCombatReward.currency(@cold_cash, 5_000)
  end

  test "each quest is given and received by its capital's Papa Phineas" do
    for {quest_id, phineas} <- [{9829, 68_648}, {9830, 68_652}] do
      assert quest_id in BezgelorWorld.Why.Target.given_by(phineas)
      assert {:ok, info} = Info.get(quest_id)
      assert Info.repeat_period(info) == 1
    end
  end

  for {quest_id, faction, phineas, side} <- [
        {9829, 166, 68_648, "Dominion"},
        {9830, 167, 68_652, "Exile"}
      ] do
    test "#{side}: #{quest_id} from Papa Phineas through the mall to 50 ColdCash", %{character: c} do
      quest_id = unquote(quest_id)
      ctx = %{visible_creatures: [unquote(phineas)]}
      # Papa Phineas is the SuperMall's unit; Winterfest runs beside it here.
      previous = LiveEvents.active?("winterfest")
      LiveEvents.override("winterfest", :on)
      on_exit(fn -> LiveEvents.override("winterfest", if(previous, do: :on, else: :auto)) end)

      # "To the Lofty Outlet" belongs to the SuperMall, which is off in 1.2.7 unless a test opens it.
      BezgelorWorld.SuperMallOpen.open()

      {info, _} =
        PlayerQuests.accept(info(c, unquote(faction)), quest_id, PlayerQuests.no_item(), ctx)

      assert QuestLog.quest_state(info.quests, quest_id) == QuestLog.state(:accepted)

      # The visit does not count before the mall is entered.
      {info, _} = PlayerQuests.moved(info, @mall, @hologram)
      assert progress(info, quest_id) == [0, 0]

      {info, _} = PlayerQuests.zone_entered(info, @mall, @grand_entrance)
      assert progress(info, quest_id) == [1, 0]

      # At the arrival ship, 200 m from the hologram: not yet.
      {info, _} = PlayerQuests.moved(info, @mall, {594.6, -896.3, 81.2})
      assert progress(info, quest_id) == [1, 0]

      {info, _} = PlayerQuests.moved(info, @mall, @hologram)
      assert progress(info, quest_id) == [1, 1]
      assert QuestLog.quest_state(info.quests, quest_id) == QuestLog.state(:achieved)

      {info, out} = PlayerQuests.complete(info, quest_id, 0, false, ctx)
      assert QuestLog.quest_state(info.quests, quest_id) == QuestLog.state(:completed)
      assert cold_cash(c.id) == 50
      assert Quests.has_completed?(c.id, quest_id)
      # ServerCombatReward: stat 8 (CurrencyType 9 - 1), new total 50.
      assert Enum.any?(
               out,
               &match?({:player, :server_combat_reward, <<72, 6, 0, _::binary>>}, &1)
             )

      # A daily: not again before the reset.
      {again, _} = PlayerQuests.accept(info, quest_id, PlayerQuests.no_item(), ctx)
      assert QuestLog.quest_state(again.quests, quest_id) == QuestLog.state(:completed)
      assert cold_cash(Characters.get_character(c.id).id) == 50
    end
  end
end
