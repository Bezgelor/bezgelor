defmodule BezgelorWorld.Quest.KillClusters do
  @moduledoc """
  The kill clusters of quest steps: QuestObjectiveType 15, "kill a cluster" (pure, from the client's tables).

  Such a step asks for the death of a group of units that stand together: "Kill Agent Lazilo and Agent Zero at the
  Secret Meeting Location" (Kill the Double Agent 5080, objective 7409, count 1). One cluster dead counts one, so the
  step is done with the last of its units and not with the first. A recording of the retail quest shows it: Zero falls,
  the step stays open, Lazilo falls 1.7 s later and it is done; both are back at the same moment, 40 s after that
  (docs/design/designed-values.md, Quests, "Kill clusters").

  `data` is no creature: it is the number of a cluster of the retail server (19959 of 7409 is no Creature2, 17173
  of "Double Trouble" is by chance a Creature2 of another zone). So the units are read from the rest of the row
  (`units/1`): the members of the reward pane's TargetGroup, of these only the ones the text names when it names one
  of them ("Bring Lord Venator to justice", 8908, whose group has his thugs as well); without a TargetGroup the
  creatures the text names. The designed spawns read a row the same way (`tools/designed_spawns/generate.py`, `cluster_units`).
  """

  alias BezgelorData.{Paths, Store}
  alias BezgelorWorld.Quest.ObjectiveRules

  @kill_cluster 15
  # Steps whose units the text names in plain words only: "Kill Gorash and Borash atop the tower at Zogg's Slip"
  # (Bringing Down the Hammer 8181), the two Creature2 rows of those names (the client has no others).
  @in_words %{15_167 => [41_565, 41_572]}
  @named ~r/\$[mp]?\(?creature=(\d+)/

  @doc "Is `objective` a kill cluster step?"
  @spec step?(map()) :: boolean()
  def step?(objective), do: Map.get(objective, :type) == @kill_cluster

  @doc "The units (Creature2 ids) a kill cluster step asks for; `[]` for any other step, or when the row names none."
  @spec units(map()) :: [non_neg_integer()]
  def units(%{type: @kill_cluster} = objective) do
    named = ObjectiveRules.text_units(objective, @named)

    case Paths.target_group_creatures(Map.get(objective, :target_group, 0) || 0) do
      [] when named == [] ->
        Map.get(@in_words, Map.get(objective, :id), [])

      [] ->
        named

      group ->
        case Enum.filter(group, &(&1 in named)) do
          [] -> Enum.uniq(group)
          both -> Enum.uniq(both)
        end
    end
  end

  def units(_objective), do: []

  @doc """
  The other units of the clusters `creature_id` is in: those that have to be dead too, and that come back with it.
  `[]` for nearly every creature (one lookup).
  """
  @spec mates(non_neg_integer() | nil) :: [non_neg_integer()]
  def mates(creature_id), do: Map.get(index(), creature_id, [])

  @doc """
  Does the death of `creature_id` leave `objective` open: another unit of its cluster is alive (`standing`, the
  creature ids of `mates/1` that live)?
  """
  @spec unfinished?(map(), non_neg_integer(), [non_neg_integer()]) :: boolean()
  def unfinished?(_objective, _creature_id, []), do: false

  def unfinished?(objective, creature_id, standing) do
    step?(objective) and Enum.any?(units(objective), &(&1 != creature_id and &1 in standing))
  end

  @doc "Build the index `mates/1` reads, which every kill asks (`BezgelorWorld.Warmup`)."
  @spec warm() :: :ok
  def warm do
    _ = index()
    :ok
  end

  @doc "The units of every kill cluster step, those of one unit included."
  @spec all_units() :: MapSet.t(non_neg_integer())
  def all_units do
    for {_id, units} <- steps(Store.list(:quest_objectives)),
        unit <- units,
        into: MapSet.new(),
        do: unit
  end

  # Every kill cluster step: `{objective id, units}`.
  defp steps(objectives) do
    for o <- objectives,
        Map.get(o, :type) == @kill_cluster,
        id = Map.get(o, :id) || Map.get(o, :ID),
        do:
          {id,
           units(%{
             id: id,
             type: @kill_cluster,
             target_group: Map.get(o, :targetGroupIdRewardPane, 0)
           })}
  end

  # creature id => the other units of its clusters. Built once; not kept while the tables are not loaded.
  defp index do
    case :persistent_term.get({__MODULE__, :mates}, nil) do
      nil ->
        objectives = Store.list(:quest_objectives)

        index =
          for {_id, [_, _ | _] = units} <- steps(objectives), unit <- units, reduce: %{} do
            acc -> Map.update(acc, unit, units -- [unit], &Enum.uniq(&1 ++ (units -- [unit])))
          end

        if objectives != [], do: :persistent_term.put({__MODULE__, :mates}, index)
        index

      index ->
        index
    end
  end
end
