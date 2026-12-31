defmodule BezgelorWorld.Quest.HolidayDailies do
  @moduledoc """
  The live events' rotating dailies: which of a holiday's repeatable quests a day offers.

  The client says which quests are offered together but not which ones a day draws. Its
  `PeriodicQuestSet` rows are the sets, one per side of a holiday: Winterfest's are set 71
  (Exile) and set 72 (Dominion), each in a `PeriodicQuestSetCategory` that offers one set. A
  set's `PeriodicQuestGroup` rows say how many quests of the group a day offers
  (`periodicQuestsOffered`, and `maxPeriodicQuestsAllowed` the most a player may hold), and a
  quest names its group in Quest2 `periodicQuestGroupId`. Winterfest's sets are two groups each,
  one of two quests offering one a day and one of four offering two: three a day a side.

  `apps/bezgelor_data/priv/data/designed_holiday_dailies.json` holds that, read once
  (`docs/design/provenance.md`: derived from those rows). The days are the dailies' own: the
  quest day starts at the 10:00 UTC reset of `Quest.QuestLog.next_reset/2`, so a quest completed
  today is offered again on the day after that reset.

  A day's draw is the client's own: the client draws the quests of each group from the group's id
  and the DailyRandomSeed the server sent at login (`BezgelorCore.PeriodicDraw`, read from the
  client). The server sends that seed (`Quest.QuestLog.seed/2`), and the server draws the same
  quests from it, so what a giver shows is what the accept takes. The seed is the day's number
  (`Quest.QuestLog.daily_seed/1`) unless the player's client still draws from an earlier one (until
  `Quest.DayReset` gives it the new day's). Every quest of a group comes up over the days, and a daily the client
  shows is never refused.

  A set is offered only while its live event is on (`BezgelorWorld.LiveEvents.active?/1`).
  """

  alias BezgelorCore.PeriodicDraw
  alias BezgelorData.DataDir
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.QuestLog

  @file_name "designed_holiday_dailies.json"
  @completed 3
  @day_s 86_400

  @type set :: %{
          set: non_neg_integer(),
          event: String.t(),
          faction: non_neg_integer(),
          groups: [
            %{
              group: non_neg_integer(),
              offer: non_neg_integer(),
              quests: [non_neg_integer()],
              weights: %{non_neg_integer() => pos_integer()}
            }
          ]
        }

  @doc """
  The day of `now`: the quest day, from the last 10:00 UTC reset to the next
  (`Quest.QuestLog.next_reset/2`), named by the date that reset fell on.
  """
  @spec day(DateTime.t()) :: Date.t()
  def day(%DateTime{} = now) do
    now
    |> then(&QuestLog.next_reset(1, &1))
    |> DateTime.add(-@day_s, :second)
    |> DateTime.to_date()
  end

  @doc """
  The quests `faction` is offered on the day of `now` by the draw of the log's seed (`QuestLog.seed/2`),
  minus those its log holds completed and not reset yet, in id order. `[]` while the set's live event is off.
  """
  @spec offers(non_neg_integer() | nil, DateTime.t(), QuestLog.t()) :: [non_neg_integer()]
  def offers(faction, %DateTime{} = now, %QuestLog{} = log) do
    seed = QuestLog.seed(log, now)

    sets()
    |> Enum.filter(&(&1.faction == faction))
    |> Enum.filter(&on?/1)
    |> Enum.flat_map(&draw(&1, seed))
    |> Enum.reject(&completed?(log, &1, now))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc """
  Whether the rotation offers `quest_id` on the day of `now`, for the set's own side: its event is
  on and the draw of the seed includes it. A quest of no set is not the rotation's business (`true`).

  `source` is the number the draw is made from: a `QuestLog` (its seed, and a quest it holds completed
  today does not count), a seed (the number the player's client got at login), or nil for the day's
  number. A giver's dialog passes the player's seed, which it has without the log.
  """
  @spec offered?(non_neg_integer(), DateTime.t(), QuestLog.t() | non_neg_integer() | nil) ::
          boolean()
  def offered?(quest_id, %DateTime{} = now, source \\ nil) do
    case set_of(quest_id) do
      nil -> true
      set -> on?(set) and offered_now?(set, quest_id, now, source)
    end
  end

  @doc """
  Whether the rotation lets this player take `quest_id` now: false for a quest of a set while its
  event is off, for one of the day's selection the player has completed today, and for one of a
  set of the other faction. A quest of no set is not the rotation's business (`true`).
  """
  @spec available?(non_neg_integer(), non_neg_integer() | nil, DateTime.t(), QuestLog.t()) ::
          boolean()
  def available?(quest_id, faction, %DateTime{} = now, %QuestLog{} = log) do
    case set_of(quest_id) do
      nil -> true
      set -> set.faction == faction and on?(set) and offered_now?(set, quest_id, now, log)
    end
  end

  @doc "Whether `quest_id` is one of the sets' daily quests (of any side)."
  @spec rotation?(non_neg_integer()) :: boolean()
  def rotation?(quest_id), do: set_of(quest_id) != nil

  defp offered_now?(set, quest_id, now, source) do
    quest_id in draw(set, seed_of(source, now)) and not completed_in?(source, quest_id, now)
  end

  defp seed_of(%QuestLog{} = log, now), do: QuestLog.seed(log, now)
  defp seed_of(seed, _now) when is_integer(seed), do: seed
  defp seed_of(nil, now), do: QuestLog.daily_seed(now)

  defp completed_in?(%QuestLog{} = log, quest_id, now), do: completed?(log, quest_id, now)
  defp completed_in?(_source, _quest_id, _now), do: false

  defp on?(set), do: LiveEvents.active?(set.event)

  # Each group's quests, as the client draws them from the seed (BezgelorCore.PeriodicDraw): the
  # group's id, its offer, and each quest with its client weight (periodicQuestWeight) in id order.
  defp draw(set, seed) do
    Enum.flat_map(set.groups, fn group ->
      quests = group.quests |> Enum.sort() |> Enum.map(&{&1, Map.fetch!(group.weights, &1)})
      PeriodicDraw.draw(group.group, group.offer, quests, seed)
    end)
  end

  # A quest completed and not yet reset (QuestLog.next_reset/2).
  defp completed?(%QuestLog{quests: quests}, quest_id, now) do
    case Map.get(quests, quest_id) do
      %{state: @completed, reset: %DateTime{} = reset} -> DateTime.compare(now, reset) == :lt
      _ -> false
    end
  end

  defp set_of(quest_id) do
    Enum.find(sets(), fn set -> Enum.any?(set.groups, &(quest_id in &1.quests)) end)
  end

  defp sets do
    case :persistent_term.get({__MODULE__, :sets}, nil) do
      nil ->
        sets = load()
        :persistent_term.put({__MODULE__, :sets}, sets)
        sets

      sets ->
        sets
    end
  end

  defp load do
    with {:ok, body} <- File.read(DataDir.resolve(@file_name)),
         {:ok, %{"dailies" => rows}} <- Jason.decode(body) do
      for row <- rows do
        %{
          set: row["set"],
          event: row["event"],
          faction: row["faction"],
          groups:
            for group <- row["groups"] do
              quests = group["quests"] || []

              # The client's periodicQuestWeight of each quest, in the order of "quests" (1 for all of them).
              weights = group["weights"] || Enum.map(quests, fn _ -> 1 end)

              %{
                group: group["group"],
                offer: group["offer"],
                quests: quests,
                weights: Map.new(Enum.zip(quests, weights))
              }
            end
        }
      end
    else
      error ->
        require Logger
        Logger.warning("[HolidayDailies] #{@file_name} not read: #{inspect(error)}")
        []
    end
  end

  @doc "Drop the sets read from the file (after changing it)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :sets})
    :ok
  end
end
