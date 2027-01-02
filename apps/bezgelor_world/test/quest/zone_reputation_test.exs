defmodule BezgelorWorld.Quest.ZoneReputationTest do
  @moduledoc """
  The level 50 dailies of the Crimson Badlands (issue 2464, reports 2946, 2948, 2968, 2951, 2944)
  and the Northern Wastes (issue 2538, reports 3047, 3048, 3050; issue 2460, report 2940) pay the
  zone's reputation: Quest2's faction column (1284 "MISSION: Crimson Badlands", 1283 "MISSION:
  Northern Wastes") at Quest2Difficulty.repRewardMultiplier x level 50's 100, and 8 % of it to the
  player's main faction (`Progress.Reputation.with_main_share/2`). The turn-in runs in
  the database's transaction, through the player's tracker, to the packet on the connection.
  """
  use BezgelorDb.DataCase, async: false

  alias BezgelorDb.Reputations
  alias BezgelorProtocol.PacketReader
  alias BezgelorWorld.Progress
  alias BezgelorWorld.Quest.{DbStore, Info, QuestLog, Relations}
  alias BezgelorWorld.Zone.PlayerQuests

  @crimson_badlands 1284
  @northern_wastes 1283
  # The Dominion in the reputation window: the main faction of the test's character
  @dominion 914

  @quests [
    {7442, @crimson_badlands, 100},
    {7444, @crimson_badlands, 150},
    {7457, @crimson_badlands, 150},
    {7458, @crimson_badlands, 100},
    {7481, @crimson_badlands, 100},
    {7068, @northern_wastes, 100},
    {7070, @northern_wastes, 100},
    {7083, @northern_wastes, 150},
    {7089, @northern_wastes, 100}
  ]

  setup do
    previous =
      for {key, store} <- [quest_store: DbStore, progress_store: BezgelorWorld.Progress.DbStore] do
        old = Application.fetch_env(:bezgelor_world, key)
        Application.put_env(:bezgelor_world, key, store)
        {key, old}
      end

    {account, character} = account_with_character(%{race: 5, faction_id: 166})
    {:ok, _} = Progress.start_tracker(fake_connection(), %{character | level: 50})

    on_exit(fn ->
      Progress.stop(character.id)

      for {key, old} <- previous do
        case old do
          {:ok, value} -> Application.put_env(:bezgelor_world, key, value)
          :error -> Application.delete_env(:bezgelor_world, key)
        end
      end
    end)

    {:ok, account: account, character: character}
  end

  defp fake_connection do
    test = self()

    spawn_link(fn ->
      loop = fn loop ->
        receive do
          {:"$gen_cast", {:send_packet, opcode, data}} -> send(test, {:sent, opcode, data})
        end

        loop.(loop)
      end

      loop.(loop)
    end)
  end

  # Achieved, then handed in to its receiver.
  defp turn_in(account, character, quest_id) do
    achieved = %{id: quest_id, state: 2, flags: 0, objectives: [], reset: nil}
    DbStore.save_quest(character.id, achieved)

    info = %{
      character: %{
        id: character.id,
        account_id: account.id,
        level: 50,
        total_xp: 0,
        rest_bonus_xp: 0,
        race: character.race,
        class: character.class,
        faction_id: 166
      },
      quests: QuestLog.new(DbStore.load(character.id)),
      guid: 1
    }

    receivers = Relations.receivers(quest_id)
    assert receivers != [], "quest #{quest_id} has no receiver"
    PlayerQuests.complete(info, quest_id, 0, false, %{visible_creatures: receivers})
  end

  defp reputation(data) do
    {:ok, faction, reader} = PacketReader.read_bits(PacketReader.new(data), 14)
    {:ok, bits, _} = PacketReader.read_bits(reader, 32)
    <<value::float-32>> = <<bits::32>>
    {faction, value}
  end

  for {quest_id, faction, amount} <- @quests do
    test "quest #{quest_id} pays #{amount} with faction #{faction}, told and saved", ctx do
      quest_id = unquote(quest_id)
      faction = unquote(faction)
      amount = unquote(amount) * 1.0

      {:ok, quest} = Info.get(quest_id)
      assert Info.reward_reputations(quest) == [{faction, unquote(amount)}]

      {info, _out} = turn_in(ctx.account, ctx.character, quest_id)
      assert QuestLog.quest_state(info.quests, quest_id) == QuestLog.state(:completed)

      assert_receive {:sent, :server_reputation_update, data}, 5_000
      assert reputation(data) == {faction, amount}

      # The tracker has handled the gain (it answers after it): the row a login reads.
      assert {:ok, %{reputation: %{^faction => ^amount}}} = Progress.state(ctx.character.id)

      assert Reputations.amounts(ctx.character.id) == %{
               faction => amount,
               @dominion => amount * 0.08
             }
    end
  end
end
