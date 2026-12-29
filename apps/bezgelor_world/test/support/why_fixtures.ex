defmodule BezgelorWorld.WhyFixtures do
  @moduledoc """
  Fixtures for the `!why` tests: a zone snapshot of a player (the shape
  `BezgelorWorld.Zone.CommandHooks.snapshot/3` returns) and finders that pick quests and
  prerequisites out of the client data by the property a test needs, so no test hard-codes an id
  that a data refresh could move.
  """

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{Info, QuestLog}

  @doc "A snapshot of a level 3 Exile Human Warrior in Northern Wilds with an empty quest log."
  def snap(overrides \\ %{}) do
    log = Map.get(overrides, :log, QuestLog.new())
    level = Map.get(overrides, :level, 3)
    character = Map.merge(%{id: 1, level: level, race: 1, class: 1, faction_id: 167}, Map.get(overrides, :character, %{}))

    unit =
      Map.merge(
        %{level: level, race: character.race, class: character.class, faction: character.faction_id, quests: log, abilities: [], action_set: []},
        Map.get(overrides, :unit, %{})
      )

    Map.merge(
      %{
        guid: 1,
        world_id: 426,
        instance_id: 1,
        zone_id: 647,
        position: {0.0, 0.0, 0.0},
        level: level,
        character: character,
        dead?: false,
        in_combat?: false,
        waiting_stuck?: false,
        log: log,
        unit: unit,
        cooldowns: %{},
        visible: [],
        nearby: [],
        hidden: MapSet.new(),
        target: nil,
        encounter_creature_id: nil
      },
      Map.drop(overrides, [:character, :unit])
    )
    |> then(fn snap -> %{snap | unit: Map.put(snap.unit, :quests, snap.log)} end)
  end

  @doc "A log with the given quests: `[{quest_id, state, progress_of_first_objective}]`."
  def log(quests) do
    QuestLog.new(
      for {id, state, progress} <- quests do
        {:ok, info} = Info.get(id)
        %{id: id, state: state, flags: 0, objectives: [progress | List.duplicate(0, max(length(info.objectives) - 1, 0))], reset: nil}
      end
    )
  end

  @doc "The Quest2 rows (as the store keeps them)."
  def quests, do: Store.list(:quests)

  defp field(q, key), do: Map.get(q, key, 0)

  @doc "First quest satisfying `fun.(row, info)`, with a title, that is handed out (`Quest.TaskHandIn`, `Quest.UncountedSteps`)."
  def find_quest(fun) do
    Enum.find_value(quests(), fn q ->
      id = Map.get(q, :id) || Map.get(q, :ID)

      with {:ok, info} <- Info.get(id),
           title when is_binary(title) <- BezgelorWorld.BugReport.Context.quest_title(id),
           true <- BezgelorWorld.Quest.UncountedSteps.offered?(info),
           true <- BezgelorWorld.Quest.TaskHandIn.offered?(info),
           true <- fun.(q, info) do
        {id, title, info}
      else
        _ -> nil
      end
    end)
  end

  @doc "A quest only a level above 3 holds back (nothing else in its way), open to Exile."
  def level_gated_quest(min_level \\ 5) do
    find_quest(fn q, info ->
      field(q, :preq_level) >= min_level and field(q, :preq_level) < 20 and plain?(q, info) and field(q, :questPlayerFactionEnum) in [0, 2]
    end)
  end

  @doc "A quest whose only requirement is one earlier quest (open to Exile)."
  def follow_up_quest do
    find_quest(fn q, info ->
      length(info.prerequisite_quests) == 1 and field(q, :preq_level) <= 3 and field(q, :preq_race) == 0 and field(q, :preq_class) == 0 and
        field(q, :prerequisiteId) == 0 and field(q, :questPlayerFactionEnum) in [0, 2] and exclusions(q) == [] and
        BezgelorWorld.BugReport.Context.quest_title(hd(info.prerequisite_quests)) != nil
    end)
  end

  @doc "A Dominion-only quest."
  def dominion_quest do
    find_quest(fn q, info -> field(q, :questPlayerFactionEnum) == 1 and field(q, :preq_level) <= 3 and plain?(q, info) end)
  end

  defp plain?(q, info) do
    info.prerequisite_quests == [] and field(q, :preq_race) == 0 and field(q, :preq_class) == 0 and field(q, :prerequisiteId) == 0 and exclusions(q) == []
  end

  defp exclusions(q), do: for(k <- ~w(questIdExclusionPreq0 questIdExclusionPreq1 questIdExclusionPreq2)a, field(q, k) != 0, do: field(q, k))

  @doc "A quest open to a level 3 Exile with nothing in its way, and the creature that gives it."
  def open_quest do
    find_quest(fn q, info ->
      field(q, :preq_level) <= 3 and plain?(q, info) and field(q, :questPlayerFactionEnum) in [0, 2] and not Info.take_again?(info) and
        BezgelorWorld.Quest.Relations.givers(Map.get(q, :id) || Map.get(q, :ID)) != []
    end)
  end

  @doc "Prerequisite.tbl rows with exactly one condition, satisfying `fun.(type, comparison, object, value, row)`."
  def single_condition_prerequisite(fun) do
    Enum.find_value(Store.list(:prerequisites), fn row ->
      conditions = for i <- 0..2, type = Map.get(row, :"prerequisiteTypeId#{i}", 0), type != 0, do: {type, Map.get(row, :"prerequisiteComparisonId#{i}", 0), Map.get(row, :"objectId#{i}", 0), Map.get(row, :"value#{i}", 0)}

      case conditions do
        [{type, cmp, object, value}] -> if fun.(type, cmp, object, value, row), do: {Map.get(row, :id) || Map.get(row, :ID), {type, cmp, object, value}}
        _ -> nil
      end
    end)
  end
end
