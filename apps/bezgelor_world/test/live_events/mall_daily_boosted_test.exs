defmodule BezgelorWorld.LiveEvents.MallDailyBoostedTest do
  @moduledoc """
  "To the Lofty Outlet" (9829, Dominion): its steps are in the SuperMall, so a boosted player (below
  50, `BezgelorWorld.LevelScaling`) finishes it there. It gets the same 50 ColdCash as a real level 10,
  and the experience of its real level 10, not of level 50 (the quest's experience reads the character's
  real level, `PlayerQuests.grant_xp/3`). The control is a real, unboosted level 10 doing the same steps.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.Inventory
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{DbStore, QuestLog}
  alias BezgelorWorld.Zone.PlayerQuests

  @cold_cash 9
  @mall 3094
  @grand_entrance 4671
  @hologram {464.0, -908.1, 297.8}
  @quest 9829
  @phineas 68_648
  @dominion 166

  setup do
    previous = Application.fetch_env(:bezgelor_world, :quest_store)
    Application.put_env(:bezgelor_world, :quest_store, DbStore)

    on_exit(fn ->
      case previous do
        {:ok, v} -> Application.put_env(:bezgelor_world, :quest_store, v)
        :error -> Application.delete_env(:bezgelor_world, :quest_store)
      end
    end)

    :ok
  end

  # A character at its real level 10, boosted or not, as the zone keeps it (`:boost` in the info).
  defp info(character, boosted?) do
    %{
      character: %{
        id: character.id,
        level: 10,
        total_xp: 1_000,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: @dominion
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: 1,
      boost: boosted?
    }
  end

  defp cold_cash(character_id), do: Map.get(Inventory.money(character_id), @cold_cash, 0)

  # Finish the daily from its giver through the mall; returns the experience the character has after it.
  defp finish(character, boosted?) do
    # Papa Phineas is the SuperMall's unit: his daily is offered while the mall is open (Winterfest runs too).
    previous = LiveEvents.active?("winterfest")
    LiveEvents.override("winterfest", :on)
    LiveEvents.override("supermall", :on)
    on_exit(fn -> LiveEvents.override("winterfest", if(previous, do: :on, else: :auto)) end)
    on_exit(fn -> LiveEvents.override("supermall", :auto) end)
    ctx = %{visible_creatures: [@phineas]}

    {info, _} =
      PlayerQuests.accept(info(character, boosted?), @quest, PlayerQuests.no_item(), ctx)

    {info, _} = PlayerQuests.zone_entered(info, @mall, @grand_entrance)
    {info, _} = PlayerQuests.moved(info, @mall, @hologram)
    assert QuestLog.quest_state(info.quests, @quest) == QuestLog.state(:achieved)
    {info, _} = PlayerQuests.complete(info, @quest, 0, false, ctx)
    assert QuestLog.quest_state(info.quests, @quest) == QuestLog.state(:completed)
    info.character.total_xp
  end

  test "a boosted level 10 finishes the daily in the mall: 50 ColdCash, and the XP of its real level 10" do
    {_account, boosted} = account_with_character(%{level: 10, total_xp: 1_000})
    {_account, control} = account_with_character(%{level: 10, total_xp: 1_000})

    boosted_xp = finish(boosted, true)
    control_xp = finish(control, false)

    assert cold_cash(boosted.id) == 50
    assert cold_cash(control.id) == 50
    assert boosted_xp > 1_000, "the daily gave no experience to the boosted level 10"

    assert boosted_xp == control_xp,
           "the boosted level 10 has #{boosted_xp} XP after the daily, a real level 10 #{control_xp}"
  end
end
