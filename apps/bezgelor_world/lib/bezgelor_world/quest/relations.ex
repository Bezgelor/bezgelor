defmodule BezgelorWorld.Quest.Relations do
  @moduledoc """
  Reverse lookups over the client tables, built once and cached in
  `:persistent_term`:

    * quest givers and receivers, from Creature2 questIdGiven00-24 and
      questIdReceive00-24 (NexusForever `GlobalQuestManager.InitialiseQuestRelations`);
    * the target groups a creature belongs to, from TargetGroup entries of type
      CreatureIdGroup (1) (NexusForever `AssetManager.CacheCreatureTargetGroups`)
      and type 9 (creature lists too), and of types 10 (OtherTargetGroup) and
      11, groups of groups (e.g. 3980 = groups 3981, 9109, ...), which
      NexusForever doesn't expand.
  """

  alias BezgelorData.Store

  # TargetGroup types listing creatures: CreatureIdGroup (1) and type 9
  # (NexusForever "Unknown9"), whose members are Creature2 ids too (790 of its
  # 1,223 members are; the rest name deleted creatures). 51 objectives use a
  # type 9 group, e.g. "Rescue Trapped Aurin" (11515: 3665 = Frazzle 30923).
  @creature_id_groups [1, 9]
  # Types listing other groups: OtherTargetGroup (10) and 11.
  @group_id_groups [10, 11]
  # FactionIdGroup: Creature2 factionIds (`faction_groups/1`).
  @faction_id_group 3
  # Creature2 unitRaceIds, and the two types that leave something out: creatures and factions (`in_race_group?/2`).
  @race_id_group 12
  @not_creatures_group 2
  @not_factions_group 4

  @doc "Creature ids that give `quest_id`."
  @spec givers(non_neg_integer()) :: [non_neg_integer()]
  def givers(quest_id), do: Map.get(quest_relations().givers, quest_id, [])

  @doc "Creature ids that receive (turn in) `quest_id`."
  @spec receivers(non_neg_integer()) :: [non_neg_integer()]
  def receivers(quest_id), do: Map.get(quest_relations().receivers, quest_id, [])

  @doc "Does `creature_id` give or receive a quest, or have a vendor?"
  @spec service_creature?(non_neg_integer()) :: boolean()
  def service_creature?(creature_id), do: MapSet.member?(service_creatures(), creature_id)

  @doc "TargetGroup ids (type CreatureIdGroup) that contain `creature_id`."
  @spec target_groups(non_neg_integer()) :: [non_neg_integer()]
  def target_groups(creature_id), do: Map.get(creature_target_groups(), creature_id, [])

  @doc """
  TargetGroup ids of type FactionIdGroup (3), reached directly or through groups of groups, that
  hold the faction of `creature_id` or one of its ancestors (a group of "Exile" holds every Exile
  NPC faction, as `BezgelorWorld.Progress.Targets` reads it for achievements). A kill objective of
  type 8 or 16 may name such a group instead of creatures: "Unfortunate Force" (6577) names group
  3513 = faction 1018, the Stormseeker Pell units. So may the TargetGroup of a
  VirtualCollect (32) step whose units are killed: "Firewalker with Me" (9284) names group 8419 = faction 1115.
  """
  @spec faction_groups(non_neg_integer()) :: [non_neg_integer()]
  def faction_groups(creature_id) do
    index = faction_group_index()

    case Store.get_creature_full(creature_id) do
      {:ok, c} ->
        c
        |> Map.get(:factionId, 0)
        |> faction_ancestors(0)
        |> Enum.flat_map(&Map.get(index, &1, []))
        |> Enum.uniq()
        |> Enum.sort()

      _ ->
        []
    end
  end

  @doc "Does TargetGroup `group_id` name a faction, itself or through groups of groups? Read from a small index."
  @spec faction_group?(non_neg_integer() | nil) :: boolean()
  def faction_group?(group_id) do
    groups =
      cached(:faction_group_ids, fn -> faction_group_index() |> Map.values() |> Enum.concat() |> MapSet.new() end)

    MapSet.member?(groups, group_id)
  end

  @doc "Does TargetGroup `group_id` name a race (Creature2 `unitRaceId`), itself or through groups of groups?"
  @spec race_group?(non_neg_integer()) :: boolean()
  def race_group?(group_id), do: names_race?(group_id, 0)

  @doc """
  Does TargetGroup `group_id` name a race, and is `creature_id` in it? "Kill 30 Dreg anywhere you can find them"
  (9880) names group 12511, which leads to race 170.

  A group of type 10 asks for all of its members here, one of type 11 for any: "Kill 30 Yeti" (10103) names group
  14114, of type 10, whose two members are race 99 and "not of the factions 219 (Friendly To All), 693 and 197". Any
  of the two would be nearly every creature there is.
  """
  @spec in_race_group?(non_neg_integer(), non_neg_integer()) :: boolean()
  def in_race_group?(group_id, creature_id) do
    with true <- race_group?(group_id),
         {:ok, creature} <- Store.get_creature_full(creature_id) do
      holds?(group_id, creature_id, creature, 0)
    else
      _ -> false
    end
  end

  @doc "Creature2 ids whose faction (or an ancestor of it) is in the FactionIdGroup(s) of group `group_id`."
  @spec faction_group_creatures(non_neg_integer()) :: [non_neg_integer()]
  def faction_group_creatures(group_id) do
    case Map.get(faction_group_creature_index(), group_id) do
      nil -> []
      ids -> ids
    end
  end

  @doc "Build the caches (if static data is loaded)."
  def warm do
    quest_relations()
    creature_target_groups()
    service_creatures()
    :ok
  end

  @doc """
  Build the faction group caches (`faction_groups/1`, `faction_group_creatures/1`). Not part of
  `warm/0`: they read the whole creature table once more.
  """
  def warm_faction_groups do
    faction_group_creature_index()
    :ok
  end

  @doc "Drop the caches (after reloading static data)."
  def reset do
    :persistent_term.erase({__MODULE__, :quests})
    :persistent_term.erase({__MODULE__, :target_groups})
    :persistent_term.erase({__MODULE__, :faction_groups})
    :persistent_term.erase({__MODULE__, :faction_group_ids})
    :persistent_term.erase({__MODULE__, :faction_group_creatures})
    :persistent_term.erase({__MODULE__, :service_creatures})
    BezgelorData.UnitNameGroups.reset()
    :ok
  end

  @giver_keys for i <- 0..24,
                  do: :"questIdGiven#{String.pad_leading(Integer.to_string(i), 2, "0")}"
  @receiver_keys for i <- 0..24,
                     do: :"questIdReceive#{String.pad_leading(Integer.to_string(i), 2, "0")}"

  @doc "Quest ids that `creature_id` gives."
  @spec given_by(non_neg_integer()) :: [non_neg_integer()]
  def given_by(creature_id), do: quests_of(creature_id, @giver_keys)

  @doc "Quest ids that `creature_id` receives (takes in)."
  @spec received_by(non_neg_integer()) :: [non_neg_integer()]
  def received_by(creature_id), do: quests_of(creature_id, @receiver_keys)

  defp quests_of(creature_id, keys) do
    case Store.get_creature_full(creature_id) do
      {:ok, creature} ->
        for key <- keys, (id = Map.get(creature, key)) not in [nil, 0], do: id

      _ ->
        []
    end
  end

  defp quest_relations do
    cached(:quests, fn ->
      {givers, receivers} =
        Enum.reduce(Store.list(:creatures_full), {%{}, %{}}, fn creature, {g, r} ->
          {add_quests(g, creature, @giver_keys), add_quests(r, creature, @receiver_keys)}
        end)

      %{givers: sort_values(givers), receivers: sort_values(receivers)}
    end)
  end

  # The quest givers and receivers, and the creatures of the NPC vendors.
  defp service_creatures do
    cached(:service_creatures, fn ->
      relations = quest_relations()

      vendors =
        for vendor <- Store.list(:npc_vendors),
            id = Map.get(vendor, :creature_id),
            id != nil,
            do: id

      [relations.givers, relations.receivers]
      |> Enum.flat_map(&Map.values/1)
      |> Enum.concat()
      |> Enum.concat(vendors)
      |> MapSet.new()
    end)
  end

  # Full Creature2 records keep the client's `ID` key.
  defp add_quests(acc, creature, keys) do
    creature_id = Map.get(creature, :ID) || Map.get(creature, :id)

    Enum.reduce(keys, acc, fn key, acc ->
      case Map.get(creature, key, 0) do
        0 -> acc
        nil -> acc
        quest_id -> Map.update(acc, quest_id, [creature_id], &[creature_id | &1])
      end
    end)
  end

  # A creature's groups: the CreatureIdGroup (1) entries listing it, and the
  # TargetGroupIdGroup (11) entries listing one of those (recursively). Kill
  # objectives such as KillTargetGroups name groups of groups.
  defp creature_target_groups do
    cached(:target_groups, fn ->
      groups = Store.list(:target_groups)
      by_id = Map.new(groups, &{&1.id, &1})

      Enum.reduce(groups, %{}, fn group, acc ->
        group.id
        |> creatures_of(by_id, MapSet.new())
        |> Enum.reduce(acc, fn creature_id, acc ->
          Map.update(acc, creature_id, [group.id], &[group.id | &1])
        end)
      end)
      |> add_text_aliases()
      |> sort_values()
    end)
  end

  # A creature a TalkToTargetGroup objective's text names while its type 9 group lists another
  # id (`BezgelorData.UnitNameGroups.aliases/0`: the chanters 34846 of 8895, group 2787 = 25575)
  # belongs to the groups of that id.
  defp add_text_aliases(index) do
    Enum.reduce(BezgelorData.UnitNameGroups.aliases(), index, fn {creature_id, name_id}, acc ->
      case Map.get(acc, name_id) do
        nil -> acc
        groups -> Map.update(acc, creature_id, groups, &(groups ++ &1))
      end
    end)
  end

  defp creatures_of(id, by_id, seen) do
    case Map.get(by_id, id) do
      nil ->
        []

      group ->
        members = for i <- 0..6, m = Map.get(group, :"data#{i}", 0), m != 0, do: m

        case Map.get(group, :type) do
          9 ->
            BezgelorData.UnitNameGroups.units(group)

          type when type in @creature_id_groups ->
            members

          type when type in @group_id_groups ->
            if MapSet.member?(seen, id),
              do: [],
              else: Enum.flat_map(members, &creatures_of(&1, by_id, MapSet.put(seen, id)))

          _ ->
            []
        end
    end
  end

  # faction id => the FactionIdGroup (3) ids holding it, directly or through groups of groups.
  defp faction_group_index do
    cached(:faction_groups, fn ->
      groups = Store.list(:target_groups)
      by_id = Map.new(groups, &{&1.id, &1})

      Enum.reduce(groups, %{}, fn group, acc ->
        group.id
        |> factions_of(by_id, MapSet.new())
        |> Enum.reduce(acc, fn faction_id, acc ->
          Map.update(acc, faction_id, [group.id], &[group.id | &1])
        end)
      end)
      |> sort_values()
    end)
  end

  # group id => the creatures of the factions it holds (descendant factions included).
  defp faction_group_creature_index do
    cached(:faction_group_creatures, fn ->
      index = faction_group_index()

      Store.list(:creatures_full)
      |> Enum.reduce(%{}, fn creature, acc ->
        id = Map.get(creature, :ID) || Map.get(creature, :id)

        creature
        |> Map.get(:factionId, 0)
        |> faction_ancestors(0)
        |> Enum.flat_map(&Map.get(index, &1, []))
        |> Enum.uniq()
        |> Enum.reduce(acc, fn group_id, acc -> Map.update(acc, group_id, [id], &[id | &1]) end)
      end)
      |> sort_values()
    end)
  end

  defp factions_of(id, by_id, seen) do
    case Map.get(by_id, id) do
      nil ->
        []

      group ->
        members = for i <- 0..6, m = Map.get(group, :"data#{i}", 0), m != 0, do: m

        case Map.get(group, :type) do
          @faction_id_group ->
            members

          type when type in @group_id_groups ->
            if MapSet.member?(seen, id),
              do: [],
              else: Enum.flat_map(members, &factions_of(&1, by_id, MapSet.put(seen, id)))

          _ ->
            []
        end
    end
  end

  defp names_race?(_group_id, depth) when depth > 4, do: false

  defp names_race?(group_id, depth) do
    case Store.get(:target_groups, group_id) do
      {:ok, %{type: @race_id_group}} ->
        true

      {:ok, %{type: type} = group} when type in @group_id_groups ->
        Enum.any?(group_data(group), &names_race?(&1, depth + 1))

      _ ->
        false
    end
  end

  defp holds?(_group_id, _creature_id, _creature, depth) when depth > 4, do: false

  defp holds?(group_id, creature_id, creature, depth) do
    case Store.get(:target_groups, group_id) do
      {:ok, %{type: @race_id_group} = group} ->
        Map.get(creature, :unitRaceId, 0) in group_data(group)

      {:ok, %{type: @faction_id_group} = group} ->
        of_factions?(creature, group)

      {:ok, %{type: @not_factions_group} = group} ->
        not of_factions?(creature, group)

      {:ok, %{type: @not_creatures_group} = group} ->
        creature_id not in group_data(group)

      {:ok, %{type: 10} = group} ->
        Enum.all?(group_data(group), &holds?(&1, creature_id, creature, depth + 1))

      {:ok, %{type: 11} = group} ->
        Enum.any?(group_data(group), &holds?(&1, creature_id, creature, depth + 1))

      _ ->
        group_id in target_groups(creature_id)
    end
  end

  defp of_factions?(creature, group) do
    factions = creature |> Map.get(:factionId, 0) |> faction_ancestors(0)
    Enum.any?(group_data(group), &(&1 in factions))
  end

  defp group_data(group), do: for(i <- 0..6, m = Map.get(group, :"data#{i}", 0), m != 0, do: m)

  defp faction_ancestors(0, _depth), do: []
  defp faction_ancestors(nil, _depth), do: []
  defp faction_ancestors(_faction_id, 16), do: []

  defp faction_ancestors(faction_id, depth) do
    case Store.get_faction2(faction_id) do
      {:ok, f} -> [faction_id | faction_ancestors(Map.get(f, :faction2IdParent, 0), depth + 1)]
      :error -> [faction_id]
    end
  end

  defp sort_values(map), do: Map.new(map, fn {k, v} -> {k, v |> Enum.uniq() |> Enum.sort()} end)

  defp cached(key, build) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil ->
        value = build.()
        # Static data not loaded yet (e.g. a test without the Store): don't cache.
        if value not in [%{}, %{givers: %{}, receivers: %{}}, MapSet.new()],
          do: :persistent_term.put({__MODULE__, key}, value)

        value

      value ->
        value
    end
  end
end
