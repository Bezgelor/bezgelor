defmodule BezgelorWorld.Progress.Targets do
  @moduledoc """
  Which TargetGroups a creature belongs to, for the kill achievements of type 2
  ("You killed 100 Pell", "You killed an air-dropped creature") and those of type 68, which count
  its use (text 764631: the Jabbits and Rowsdowers a player made burst).

  TargetGroup.tbl rows have a `type` and up to seven ids in `data0`-`data6`.
  The types achievements use (names after NexusForever's `TargetGroupType`,
  checked against the data):

    * 1 CreatureIdGroup and 9 (the same shape: Creature2 ids)
    * 12 CreatureRaceIdGroup: Creature2 `unitRaceId`s
    * 3 FactionIdGroup: Creature2 `factionId`s (a creature of a descendant
      faction counts too: group 171 "Exile" holds every Exile NPC faction)
    * 10 and 11: other TargetGroup ids (a group of groups)

  Types 2 (an exclusion list, per NexusForever) and 4 (not faction) are not
  membership lists and are ignored. The reverse index is built once, for the
  groups the achievements of players and guilds count, and kept in
  `persistent_term`.
  """

  alias BezgelorData.{AchievementIndex, Store}

  @creature_types [1, 9]
  @race_type 12
  @faction_type 3
  @group_types [10, 11]

  @doc "Ids of the achievement TargetGroups that hold the creature."
  @spec groups(non_neg_integer()) :: [non_neg_integer()]
  def groups(creature_id) do
    index = index()

    {race, faction} =
      case Store.get_creature_full(creature_id) do
        {:ok, c} -> {Map.get(c, :unitRaceId, 0), Map.get(c, :factionId, 0)}
        :error -> {0, 0}
      end

    ((Map.get(index.creatures, creature_id, []) ++
        Map.get(index.races, race, [])) ++
       Enum.flat_map(ancestors_and_self(faction), &Map.get(index.factions, &1, [])))
    |> Enum.uniq()
    |> Enum.sort()
  end

  @doc "Drop the index (after reloading static data)."
  def reset, do: :persistent_term.erase({__MODULE__, :index})

  defp index do
    case :persistent_term.get({__MODULE__, :index}, nil) do
      nil ->
        index = build()
        # Static data not loaded yet (a test without the Store): don't cache.
        if map_size(index.creatures) > 0, do: :persistent_term.put({__MODULE__, :index}, index)
        index

      index ->
        index
    end
  end

  defp build do
    groups = Map.new(Store.list(:target_groups), &{&1.id, &1})

    wanted =
      (AchievementIndex.all() ++ AchievementIndex.guild_all())
      |> Enum.filter(&(&1.kind in [:kill_group, :use_group]))
      |> Enum.map(& &1.object_id)
      |> Enum.uniq()

    Enum.reduce(wanted, %{creatures: %{}, races: %{}, factions: %{}}, fn group_id, acc ->
      {creatures, races, factions} = members(group_id, groups, MapSet.new())

      %{
        creatures: add(acc.creatures, creatures, group_id),
        races: add(acc.races, races, group_id),
        factions: add(acc.factions, factions, group_id)
      }
    end)
  end

  defp add(map, ids, group_id), do: Enum.reduce(ids, map, &Map.update(&2, &1, [group_id], fn l -> [group_id | l] end))

  # {creature ids, race ids, faction ids} of a group, through groups of groups.
  defp members(group_id, groups, seen) do
    with false <- MapSet.member?(seen, group_id),
         %{type: type} = group <- Map.get(groups, group_id) do
      ids = for i <- 0..6, id = Map.get(group, :"data#{i}", 0), id != 0, do: id

      cond do
        type in @creature_types ->
          {ids, [], []}

        type == @race_type ->
          {[], ids, []}

        type == @faction_type ->
          {[], [], ids}

        type in @group_types ->
          seen = MapSet.put(seen, group_id)

          Enum.reduce(ids, {[], [], []}, fn id, {c, r, f} ->
            {c2, r2, f2} = members(id, groups, seen)
            {c ++ c2, r ++ r2, f ++ f2}
          end)

        true ->
          {[], [], []}
      end
    else
      _ -> {[], [], []}
    end
  end

  defp ancestors_and_self(faction_id, depth \\ 0)
  defp ancestors_and_self(0, _), do: []
  defp ancestors_and_self(_, 16), do: []

  defp ancestors_and_self(faction_id, depth) do
    case Store.get_faction2(faction_id) do
      {:ok, f} -> [faction_id | ancestors_and_self(Map.get(f, :faction2IdParent, 0), depth + 1)]
      :error -> [faction_id]
    end
  end
end
