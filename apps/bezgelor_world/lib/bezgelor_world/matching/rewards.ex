defmodule BezgelorWorld.Matching.Rewards do
  @moduledoc """
  What finishing a matched run pays, besides what its public event pays
  (experience, credits and gear by medal: `BezgelorWorld.PublicEvent.Rewards`).

  The client's MatchingRandomReward table has one row per match type: the
  bonus for completing content through the **random** queue (an item, credits,
  experience; veteran rows for veteran runs). What a character gets is what the
  Content Finder shows it (MatchingGame `GetReward`, client 0x14073b390): at the
  level cap (GameFormula 145, 50) the plain columns; below it only the
  `...LevelScale` columns, their credits and experience times level / cap and
  rounded down (a level 20 is shown 25,000 experience and 5 gold for a dungeon,
  of 62,500 and 12.5). A row without `...LevelScale` values gives nothing below
  the cap, and a run the Content Finder shows no bonus for pays none
  (`Matching.Data.random_reward/2`). The level is the one the character queued at:
  the window shows the bonus on the entry they queue with.

  Designed: the bonus is paid on every completed random run. The client shows it
  always and shows no limit: `GetReward` reads the match type, the difficulty and
  the level, no "received" mark. Whether retail's server limited it is not known.
  The random normal dungeon's once-a-day reward is another one, of the reward
  rotations (`rotation_content/2`, `BezgelorWorld.Rewards.Rotations`).

  Actions are in the format of `BezgelorWorld.Zone.PlayerQuests.reward/2`.
  """

  alias BezgelorWorld.Matching.Data

  @level_cap 50
  # ExpReason: the public event reason (the client's combat floater order).
  @exp_reason_matching 17

  @doc "Reward actions for finishing a run of `match` through the random queue."
  @spec random_bonus(map(), boolean(), pos_integer()) :: [tuple()]
  def random_bonus(match, random?, level) do
    with true <- random?,
         %{} = row <- Data.random_reward(match.match_type, match.difficulty) do
      %{xp: xp, currency: currency, credits: credits, item: item, count: count} =
        shown(row, level)

      if(xp > 0, do: [{:xp, xp, @exp_reason_matching}], else: []) ++
        if(credits > 0 and currency > 0, do: [{:currency, currency, credits}], else: []) ++
        if(item > 0 and count > 0 and item_exists?(item), do: [{:item, item, count}], else: [])
    else
      _ -> []
    end
  end

  @dungeon 1
  # MatchTypeRewardRotationContent's only row: match type 1, its random normal content 46, none for random veteran.
  @random_normal_dungeon 46

  @doc "The RewardRotationContent of finishing `match` through the random queue, or nil: a normal dungeon's alone."
  @spec rotation_content(map(), boolean()) :: pos_integer() | nil
  def rotation_content(%{match_type: @dungeon, difficulty: 0}, true), do: @random_normal_dungeon
  def rotation_content(_match, _random?), do: nil

  # What the Content Finder shows a character of `level` for the row.
  defp shown(row, level) when level < @level_cap do
    %{
      xp: div(Map.get(row, :xpEarnedLevelScale, 0) * level, @level_cap),
      currency: Map.get(row, :currencyTypeIdLevelScale, 0),
      credits: div(Map.get(row, :currencyValueLevelScale, 0) * level, @level_cap),
      item: Map.get(row, :item2IdLevelScale, 0),
      count: Map.get(row, :itemCountLevelScale, 0)
    }
  end

  defp shown(row, _level) do
    %{
      xp: Map.get(row, :xpEarned, 0),
      currency: Map.get(row, :currencyTypeId, 0),
      credits: Map.get(row, :currencyValue, 0),
      item: Map.get(row, :item2Id, 0),
      count: Map.get(row, :itemCount, 0)
    }
  end

  defp item_exists?(item_id) do
    match?({:ok, _}, BezgelorData.Store.get(:items, item_id))
  rescue
    _ -> false
  end
end
