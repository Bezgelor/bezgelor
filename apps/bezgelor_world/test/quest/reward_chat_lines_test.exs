defmodule BezgelorWorld.Quest.RewardChatLinesTest do
  @moduledoc """
  What the chat says at a hand-in. Seven hand-ins in recordings of the retail servers
  (https://www.youtube.com/watch?v=cnv2cPwj3ow&t=2951 and https://www.youtube.com/watch?v=FZv9IY_ZUGE&t=538) have
  "Quest Completed", then the experience (for example "You receive 9232 XP"), then the money (for example
  "You receive 74 Silver, 84 Copper"). The client writes the first on ServerQuestStateChange, the second on
  ServerExperienceGained and the third on ServerChannelUpdateLoot.
  """
  use BezgelorDb.DataCase

  alias BezgelorDb.Characters
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Challenge
  alias BezgelorWorld.PublicEvent.Rewards
  alias BezgelorWorld.Quest.{DbStore, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  # "Reporting for Duty": 152 XP and 83 copper.
  @quest 3480
  @brightland 11_063
  @xp 152
  @copper 83
  # "The Icing on the Cake", with an item chosen among its rewards.
  @choice_quest 5907
  @choice_giver 26_199
  @claws_choice 3742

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
    Characters.set_experience(character.id, 1710, 3)
    {:ok, character: Characters.get_character(character.id)}
  end

  test "the client hears of the completion, then the experience, then the money", %{character: c} do
    {_info, out} = hand_in(c, @quest, [3, 1000], 0, @brightland)

    assert [
             :server_quest_state_change,
             :server_experience_gained,
             :server_channel_update_loot,
             :server_combat_reward
           ] ==
             chat_and_total(out)

    assert {@quest, 3} = state_change(payload(out, :server_quest_state_change))
    assert <<@xp::little-32, _::binary>> = payload(out, :server_experience_gained)
  end

  test "the money is told once, with the amount paid", %{character: c} do
    {:ok, before} = Characters.get_or_create_currency(c.id)
    {_info, out} = hand_in(c, @quest, [3, 1000], 0, @brightland)
    {:ok, paid} = Characters.get_or_create_currency(c.id)

    assert paid.gold == before.gold + @copper
    assert [line] = for({:player, :server_channel_update_loot, data} <- out, do: data)
    reader = PacketReader.new(line)
    assert {:ok, 1, reader} = PacketReader.read_bits(reader, 4)
    assert {:ok, @copper, reader} = PacketReader.read_uint64(reader)
    assert {:ok, 0, _} = PacketReader.read_uint64(reader)
  end

  # Lifeglade Kills (520) and Licking Lolli-Lopps (531): "You receive 1 Silver, 5 Copper", then "You receive 60 XP"
  # (https://www.youtube.com/watch?v=ZPpJ3bG75ac&t=1789, https://www.youtube.com/watch?v=DmPXlaJapXs&t=1749).
  test "a challenge's medal tells the money, then the experience", %{character: c} do
    for id <- [531, 47] do
      actions = Rewards.for_medal(Challenge.info(id), 1, 20, 167)
      assert [{:medal_currency, 1, credits}, {:reputation, _, 150}, {:reputation, 903, 12}, {:xp, _, _}] = actions
      {:ok, before} = Characters.get_or_create_currency(c.id)
      {_info, out} = PlayerQuests.reward(info(c), actions)
      {:ok, paid} = Characters.get_or_create_currency(c.id)

      assert paid.gold == before.gold + credits
      assert [:server_channel_update_loot, :server_combat_reward, :server_experience_gained | _] = opcodes(out)
      assert [_] = for({:player, :server_channel_update_loot, data} <- out, do: data)
    end
  end

  test "an item reward comes after the completion too", %{character: c} do
    {_info, out} = hand_in(c, @choice_quest, [1], @claws_choice, @choice_giver)
    told = opcodes(out)
    item = Enum.find_index(told, &(&1 == :server_item_add))
    assert is_integer(item)
    assert Enum.find_index(told, &(&1 == :server_quest_state_change)) < item
  end

  test "an auto-complete quest is told accepted, achieved and completed before its rewards", %{
    character: c
  } do
    # "Wreckage Refuge", handed in without being taken: the packets of its acceptance come first, the completion after them.
    {_info, out} = PlayerQuests.complete(info(c), 8961, 0, false, %{visible_creatures: [50_974]})

    assert [{8961, 1}, {8961, 2}, {8961, 3}] ==
             for({_, :server_quest_state_change, data} <- out, do: state_change(data))

    assert [
             :server_quest_state_change,
             :server_experience_gained,
             :server_channel_update_loot,
             :server_combat_reward
           ] ==
             Enum.drop(chat_and_total(out), 2)
  end

  test "money from a public event or a match has no line", %{character: c} do
    {_info, out} = PlayerQuests.reward(info(c), [{:xp, 100, 3}, {:currency, 1, 500}])
    assert :server_combat_reward in opcodes(out)
    refute :server_channel_update_loot in opcodes(out)
  end

  test "another currency a quest pays has no money line", %{character: c} do
    # 9438 pays 250 Crafting Vouchers (CurrencyType 4), no experience and no credits.
    Characters.set_experience(c.id, 50_000, 18)
    c = Characters.get_character(c.id)
    [giver | _] = Relations.receivers(9438)
    {_info, out} = hand_in(c, 9438, [], 0, giver)

    assert [:server_quest_state_change, :server_combat_reward] == chat_and_total(out)
  end

  # -- helpers -------------------------------------------------------------------------------------

  defp hand_in(c, quest, objectives, choice, giver) do
    DbStore.save_quest(c.id, %{id: quest, state: 2, flags: 2, objectives: objectives, reset: nil})
    PlayerQuests.complete(info(c), quest, choice, false, %{visible_creatures: [giver]})
  end

  defp info(c) do
    %{
      character: %{
        id: c.id,
        level: c.level,
        total_xp: c.total_xp || 0,
        rest_bonus_xp: 0,
        race: c.race,
        class: c.class,
        faction_id: 167
      },
      quests: QuestLog.new(DbStore.load(c.id)),
      guid: 1
    }
  end

  # The packets the chat's lines come from, and the new total of a currency.
  defp chat_and_total(out) do
    Enum.filter(
      opcodes(out),
      &(&1 in [
          :server_quest_state_change,
          :server_experience_gained,
          :server_channel_update_loot,
          :server_combat_reward
        ])
    )
  end

  defp opcodes(out), do: for({:player, opcode, _} <- out, do: opcode)

  defp payload(out, opcode),
    do: Enum.find_value(out, fn {_, op, data} -> if op == opcode, do: data end)

  # ServerQuestStateChange: the quest (15 bits), its state (32 bits).
  defp state_change(data) do
    reader = PacketReader.new(data)
    {:ok, quest, reader} = PacketReader.read_bits(reader, 15)
    {:ok, state, _} = PacketReader.read_uint32(reader)
    {quest, state}
  end
end
