defmodule BezgelorMod.Rulesets.Milestones do
  @moduledoc """
  Lunatic's milestones, which take the place of levels: different quests completed, open-world zones explored to the last
  piece of their map, and the highest standing with one faction. They count from the day the run starts.
  """

  alias BezgelorMod.Rulesets
  alias BezgelorMod.Rulesets.{Rewards, Runs, Store}

  # MapZone ids of the open world. Each side can explore eleven: three of its own and the eight both share. The starting
  # areas are left out.
  @exile [5, 17, 16]
  @dominion [15, 7, 6]
  @shared [2, 28, 26, 42, 53, 70, 155, 71]
  @zones @exile ++ @dominion ++ @shared

  # The highest of the client's eleven standings, 0 to 10.
  @highest_standing 10

  @doc "The map zones that count."
  @spec zones() :: [pos_integer()]
  def zones, do: @zones

  @spec quest(integer(), pos_integer()) :: :ok
  def quest(character_id, quest_id), do: count(character_id, "quests", quest_id)

  @spec zone(integer(), pos_integer()) :: :ok
  def zone(character_id, map_zone_id) when map_zone_id in @zones,
    do: count(character_id, "zones", map_zone_id)

  def zone(_character_id, _map_zone_id), do: :ok

  @spec reputation(integer(), pos_integer(), non_neg_integer()) :: :ok
  def reputation(character_id, faction_id, standing) when standing >= @highest_standing,
    do: count(character_id, "reputation", faction_id)

  def reputation(_character_id, _faction_id, _standing), do: :ok

  @doc "Each milestone with what it takes, in the settings now."
  @spec goals() :: [{String.t(), pos_integer()}]
  def goals do
    settings = Rulesets.settings_now()
    [{"quests", settings.lunatic_quests}, {"zones", settings.lunatic_zones}, {"reputation", 1}]
  end

  defp count(character_id, milestone, ref) do
    with true <- :lunatic in Store.active(character_id),
         run when run != nil <- Runs.get(character_id, :lunatic) do
      {_milestone, goal} = List.keyfind(goals(), milestone, 0)
      if Runs.step(run.id, milestone, ref) >= goal, do: Rewards.milestone(run, milestone)
    end

    :ok
  end
end
