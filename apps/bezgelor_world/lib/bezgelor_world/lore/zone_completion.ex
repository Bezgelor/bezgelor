defmodule BezgelorWorld.Lore.ZoneCompletion do
  @moduledoc """
  A character's zone completion (pure): how much of each zone is done, as the
  client's ZoneCompletion panel (zone map side panel) shows it.

  ## What the server sends: nothing

  There is no zone-completion message. `GameLib.GetZoneCompletion` is pull-only:
  the client builds the numbers from what it already holds - its quest log and
  history, the challenges (ServerChallengeUpdate), the datacube sets
  (ServerDatacubeUpdate*), taxi nodes and the zone map (ServerZoneMap) - against
  the goals in ZoneCompletion.tbl, and the datacube, challenge and
  world-entry messages each raise the UI event `ZoneCompletionUpdated`. So
  "sending zone completion" is sending those, which the quest, datacube,
  challenge and zone map systems do. This module is the server's own view of
  the same numbers (the portal, GM checks, the title reward below).

  ## The numbers

    * datacubes, tales, journal entries: exact, from the character's datacubes
      against the Datacube table (`BezgelorWorld.Lore.Datacubes.zone_counts/3`;
      the table's counts equal ZoneCompletion's goals for the zones whose
      world zones nest cleanly);
    * exploration: the percent of the zone map's hexes revealed;
    * quests: completed quests whose Quest2 `worldZoneId` is in the zone,
      against `episodeQuestCount + taskQuestCount`. **Approximate**: how the
      client splits episode and task quests is not in a table (Quest2.type is
      not it), so only the total is compared;
    * challenges: challenges completed at least once whose Challenge
      `worldZoneId` is in the zone. **Approximate** like the quests: the table
      has a few more challenges for a zone than the client's goal.

  `ZoneCompletion.characterTitleIdReward` is 0 in all 28 rows, so no title
  comes with completing a zone.
  """

  alias BezgelorData.Lore
  alias BezgelorWorld.Lore.{Datacubes, ZoneMap}

  @type row :: %{
          map_zone_id: non_neg_integer(),
          faction_enum: 0..2,
          goals: map(),
          done: map(),
          percent: non_neg_integer()
        }

  @doc """
  Completion of every ZoneCompletion row that applies to the faction.

  `lore` is `%{datacubes: ..., zone_map: ...}` (a `Progress.Engine` state's
  `lore`); `context` may carry `:completed_quests` (Quest2 ids) and
  `:completed_challenges` (Challenge ids).
  """
  @spec all(map(), 0..2, map()) :: [row()]
  def all(lore, faction_enum, context \\ %{}) do
    for z <- Lore.zone_completions(),
        faction_enum == 0 or z.zoneCompletionFactionEnum in [0, faction_enum] do
      zone(lore, z, context)
    end
  end

  @doc "Completion of one ZoneCompletion row."
  @spec zone(map(), map(), map()) :: row()
  def zone(lore, z, context \\ %{}) do
    faction = z.zoneCompletionFactionEnum
    counts = Datacubes.zone_counts(lore.datacubes, z.mapZoneId, faction)
    quests = quests_done(Map.get(context, :completed_quests, []), z.mapZoneId, faction)
    challenges = challenges_done(Map.get(context, :completed_challenges, []), z.mapZoneId)
    exploration = ZoneMap.percent(lore.zone_map, z.mapZoneId)

    goals = %{
      quests: z.episodeQuestCount + z.taskQuestCount,
      challenges: z.challengeCount,
      datacubes: z.datacubeCount,
      tales: z.taleCount,
      journals: z.journalCount
    }

    done = %{
      quests: min(quests, goals.quests),
      challenges: min(challenges, goals.challenges),
      datacubes: min(counts.datacube, goals.datacubes),
      tales: min(counts.tale, goals.tales),
      journals: min(counts.journal, goals.journals),
      exploration: exploration
    }

    %{map_zone_id: z.mapZoneId, faction_enum: faction, goals: goals, done: done, percent: percent(goals, done)}
  end

  # Every goal counts equally, as a share of its own total; exploration is a goal of 100.
  defp percent(goals, done) do
    parts =
      [
        {done.quests, goals.quests},
        {done.challenges, goals.challenges},
        {done.datacubes, goals.datacubes},
        {done.tales, goals.tales},
        {done.journals, goals.journals},
        {done.exploration, 100}
      ]
      |> Enum.filter(fn {_done, goal} -> goal > 0 end)

    case parts do
      [] -> 0
      _ -> div(Enum.sum(for({d, g} <- parts, do: d * 100 / g)) |> round(), length(parts))
    end
  end

  @doc """
  Completed quests that count towards a map zone: Quest2 rows whose
  `worldZoneId` lies in the map zone and whose player faction is the zone's or none.
  """
  @spec quests_done([non_neg_integer()], non_neg_integer(), 0..2) :: non_neg_integer()
  def quests_done(completed, map_zone_id, faction_enum) do
    Enum.count(completed, fn quest_id ->
      case BezgelorData.Store.get(:quests, quest_id) do
        {:ok, q} ->
          Lore.map_zone_of_world_zone(q.worldZoneId) == map_zone_id and
            (q.questPlayerFactionEnum == 0 or faction_enum == 0 or q.questPlayerFactionEnum == faction_enum)

        :error ->
          false
      end
    end)
  end

  @doc "Completed challenges that count towards a map zone: Challenge rows whose `worldZoneId` lies in it."
  @spec challenges_done([non_neg_integer()], non_neg_integer()) :: non_neg_integer()
  def challenges_done(completed, map_zone_id) do
    Enum.count(completed, fn challenge_id ->
      case BezgelorData.Store.get(:challenges, challenge_id) do
        {:ok, c} -> Lore.map_zone_of_world_zone(c.worldZoneId) == map_zone_id
        :error -> false
      end
    end)
  end
end
