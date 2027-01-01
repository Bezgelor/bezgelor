defmodule BezgelorWorld.Quest.ContractPointsTest do
  @moduledoc """
  A PvE contract handed in at the board moves the PvE reward track by the points the client shows for it
  (`Contract:GetRewardTrackValue`: GameFormula 1193, by the quality of the contract's group).
  """
  use BezgelorDb.DataCase

  alias BezgelorData.Store
  alias BezgelorDb.RewardTracks
  alias BezgelorWorld.Quest.{Contracts, Info, MemoryStore, QuestLog}
  alias BezgelorWorld.Rewards.TrackRules
  alias BezgelorWorld.Zone.PlayerQuests

  @board 69_721
  @pvp_track 4
  @pve_track 5

  # Down in the Dregs (Good), Troubleshooter (Excellent), Dungeon Delver (Superb).
  @good 9880
  @excellent 9894
  @superb 9929

  setup do
    {account, character} = account_with_character()
    MemoryStore.reset(character.id)
    on_exit(fn -> MemoryStore.reset(character.id) end)
    {:ok, account: account, character: character}
  end

  # The player with `quest_id` Achieved.
  defp player(ctx, quest_id) do
    {:ok, info} = Info.get(quest_id)
    done = for o <- info.objectives, do: Info.max_progress(o)

    %{
      character: %{
        id: ctx.character.id,
        account_id: ctx.account.id,
        level: 50,
        race: ctx.character.race,
        class: ctx.character.class,
        faction_id: ctx.character.faction_id
      },
      quests: QuestLog.new([%{id: quest_id, state: 2, flags: 2, objectives: done, reset: nil}])
    }
  end

  defp hand_in(player, quest_id, near),
    do: PlayerQuests.complete(player, quest_id, 0, false, %{visible_creatures: near})

  defp points(ctx, track) do
    case RewardTracks.get(ctx.account.id, ctx.character.id, track) do
      nil -> 0
      %{points: points} -> points
    end
  end

  test "each quality gives its points, they add up, and the client is told", ctx do
    assert %{type: 1, costs: [1_000, 2_000, 3_000, 4_000, 5_000]} = TrackRules.get(@pve_track)

    for {quest_id, total} <- [{@good, 50}, {@excellent, 200}, {@superb, 650}] do
      {player, out} = ctx |> player(quest_id) |> hand_in(quest_id, [@board])
      assert QuestLog.quest_state(player.quests, quest_id) == QuestLog.state(:completed)
      assert points(ctx, @pve_track) == total
      assert Enum.any?(out, &match?({:player, :server_reward_track_update, _}, &1))
    end

    assert points(ctx, @pvp_track) == 0
  end

  test "away from the board, and for a contract handed in already, there are none", ctx do
    {player, _out} = ctx |> player(@good) |> hand_in(@good, [])
    assert points(ctx, @pve_track) == 0

    {player, _out} = hand_in(player, @good, [@board])
    {_player, _out} = hand_in(player, @good, [@board])
    assert points(ctx, @pve_track) == 50
  end

  test "an ordinary quest and a PvP contract have no points" do
    by_points =
      for(%{type: 13} = row <- Store.list(:quests), do: Map.get(row, :id) || Map.get(row, :ID))
      |> Enum.frequencies_by(&Contracts.track_points/1)

    # 16 PvP contracts, and the 4 of the Halon Ring, which belong to no group.
    assert by_points == %{50 => 11, 150 => 15, 450 => 9, nil => 20}
    # Try the Walatiki!, and Graylight's Golden Touch, a quest of level 50.
    assert Contracts.track_points(9886) == nil
    assert Contracts.track_points(6246) == nil
  end
end
