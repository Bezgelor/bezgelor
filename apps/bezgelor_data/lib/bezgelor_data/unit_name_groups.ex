defmodule BezgelorData.UnitNameGroups do
  @moduledoc """
  The creatures a TargetGroup of type 9 lists.

  The client matches a type 9 group against `unit+0x140`, not against the unit's Creature2 id
  (the check at 0x1403b4960, vtable slot 3 of the quest target checker 0x140b66440; type 1 groups
  use slot 2, `0x1403b4940`, which reads the Creature2 row). The unit's field `+0x140` is set from
  the entity-create packet and from nothing else (0x140456960: `+0x140` is the 18-bit value of the
  packet's third unknown structure when that structure is of type 1, else 0). So for a creature
  named in such a group the client finds no match unless the server sends that structure
  (`BezgelorProtocol.Packets.World.ServerEntityCreate`, `unit_name_id`). A TalkToTargetGroup
  objective of a type 9 group ("Rescue Trapped Aurin", 11515: group 3665 = Frazzle 30923) then
  never offers its talk.

  Which value retail sent is not recorded in any table or capture we have. The value is read as the
  creature's own id: 790 of the 1,223 members of the type 9 groups are Creature2 ids (the rest name
  deleted creatures) and the 51 objectives that use them name those creatures. A designed reading
  (docs/design/designed-values.md, Quests).

  The reading does not hold for every group: 790 members being Creature2 ids is about what chance
  gives (69 % of the ids below the largest member, 68,917, are Creature2 rows), and some groups list
  creatures that have nothing to do with their objective. Where the objective's own text and an archived
  page both name the units the client marked for it, those units count for the group in the place of its
  members (`@stated_units`). `units/1` gives the creatures a group stands for.

  The reading fails where the group lists a unit name id that is not the creature's id. "The
  Calmwater Ritual" (5853), objective 8895 (TalkToTargetGroup, group 2787), lists 25575, a
  Graveyard wheelbarrow, while its text names the Calmwater Lightningchanter, Creature2 34846.
  Where a TalkToTargetGroup objective's type 9 group lists one id and its text names one other
  creature, that creature carries the id (`alias_of/1`, `name_id/1`). Designed.

  A type 9 group can decide the mark of a quest step (the "!" beside a creature's name) too: Unit:GetRewardInfo
  (0x140655100) asks 0x140550c50, which looks for the unit in the group of the step's `targetGroupIdRewardPane`,
  and for the objective types 8, 16 and 23 in the group of its `data`. So a creature that `stand_ins/0` names for a
  group sends one of the ids the group lists, in the order of the list; without it its kill counts and the client
  does not mark it for that step. A recording of "Neurotoxin Samples" (5348) shows the mark on the Toxic Fraz and
  the Toxic Frizlet (https://www.youtube.com/watch?v=JaUbqyEfnLE&t=744). A creature whose id the units of
  `@stated_units` send does not send it.
  """

  alias BezgelorData.Store

  @type_9 9

  # Type 9 group => the creatures that take the place of its members, because the objective's text and
  # its archived Jabbithole page both name them and the members are units of something else. Only for
  # type 9, where reading the members as creature ids is our own choice: a type 1 group that disagrees
  # with a text is kept. Each group is used by the objectives named here and by no other.
  @stated_units %{
    # "Toxin Feeders" (5347 objective 7898) and "Neurotoxin Samples" (5348 objective 7911): Toxic Fraz
    # and Toxic Frizlet, at the markers, not Blackfrost Security 22680 and Blackfrost Analyst 22681,
    # units of other quests some 700 m away.
    2351 => [23_301, 23_302],
    6209 => [23_301, 23_302],
    # "Yeti Extermination" (4536 objective 6176): Icemaw Alpha, Mauler and Frostclaw, not the three
    # "Cave Entrance" discovery units 16040-16042.
    1584 => [16_630, 16_631, 16_632],
    # "Xenophobia" (8040 objective 14538, 7896 objective 14171), "Spineridge Agents and their minions": the
    # five "NPCs involved" of the Jabbithole page xenophobia-8040 (snapshot 2016-04-11T16:12:33Z), each with
    # the target frame's active-quest icon, all spawned in the Corrupted Installation and Spineridge Nest:
    # Ridgepaw Sniffer, Spineridge Agent, Spineridge Operative, Ridgepaw Hunter and Spineridge Watcher. Not
    # a Dominion Scientist of the Illium instances 50243, a Turbine Engine 50302 and the troopers of quest
    # 8945 (50303-50305), Exiles in the Silverwaste of Western Grimvault, 1.8 km and more from the markers.
    7090 => [56_489, 38_079, 38_083, 56_490, 38_082],
    # "Kill Truthbound cultists" (5397 objective 7941): the Truthbound Convert (22456, 23656, 23657), Evocator
    # (22458, 23658), Vindicator (22460, 23660) and Sentinel 23519 of Whitevale, spawned in and around the
    # Truthbound Encampment. The Jabbithole page purging-the-truthbound-5397 (snapshot
    # 2016-04-09T03:53:42Z) lists them with the active-quest icon (its other rows are the Truthbound
    # Ascendancy instance's, of quest 5398). Not a Settler Depot 23051, a Gallow Miner 22890, a Deradune
    # Soldier holdout 22807, a Moodie 22809 and three deleted creatures.
    2362 => [22_456, 23_656, 23_657, 22_458, 23_658, 22_460, 23_660, 23_519],
    # "Securing the Area" (3797 objective 4918) kills through group 1177, a group of groups. Its type 1
    # groups 1891 and 6406 list the Rootbrutes and yetis of the text and the page. The type 9 groups
    # beside them add only units of other content (a Captive Exile Soldier 12537 the player frees for
    # another quest, a hoverbike, a transmitter, deleted creatures), so they stand for nothing.
    959 => [],
    1113 => [],
    1159 => [],
    # The Soldier missions "DEMOLITION: Transistor Tampering" (2240, group 6780) and "Transistor Tamperin'" (2450,
    # group 6815), "Overload the Transistors": the eight Eldan Transistors of each, which the client's own label
    # names for the mission ("M2240 - Transistor 1") and which stand in a ring around its cannon. Their spell 74602
    # is labelled for both missions. Not an Arkship Elevator 48760 and the deleted creature 48878.
    6780 => [41_700, 48_338, 48_339, 48_340, 48_341, 48_342, 48_343, 48_344],
    6815 => [48_546, 48_547, 48_548, 48_549, 48_550, 48_551, 48_552, 48_553],
    # The Explorer hunts "Searching For Scrap" (2204 clue 322, 2382 clue 357), "Some warpigs made off with usable
    # parts": the wild warpigs of Southern Grimvault, Corpsetusk Bull, Trampler and Squealer, the only ones in the
    # circle of either clue. Not a Shadow Webwalker of Celestion 47435 and a Holobot of the arkship 47436.
    7050 => [46_406, 46_571, 62_123]
  }

  @doc """
  The creatures TargetGroup `group` (a row of type 9) stands for: its stated units where it has some,
  else its members.
  """
  @spec units(map()) :: [non_neg_integer()]
  def units(%{id: id} = group) do
    case @stated_units do
      %{^id => units} -> units
      _ -> listed(group)
    end
  end

  # The members the row itself lists.
  defp listed(group),
    do: for(i <- 0..6, id = Map.get(group, :"data#{i}", 0), is_integer(id) and id > 0, do: id)

  @doc """
  Whether `creature_id` is listed in a TargetGroup of type 9. The members of a group whose units are
  stated instead (`units/1`) do not count: the client must not mark them for its objective.
  """
  @spec member?(non_neg_integer()) :: boolean()
  def member?(creature_id) when is_integer(creature_id),
    do: MapSet.member?(members(), creature_id)

  def member?(_creature_id), do: false

  @talk_to_target_group 18

  @doc """
  The unit name id a creature sends in its entity-create packet: the id it stands in for (`stand_ins/0`), its
  own id where `member?/1` holds for it, the id its objective's group lists in its place (`alias_of/1`), else 0.
  """
  @spec name_id(non_neg_integer()) :: non_neg_integer()
  def name_id(creature_id) when is_integer(creature_id) do
    case stand_ins() do
      %{^creature_id => id} ->
        id

      _ ->
        if member?(creature_id), do: creature_id, else: Map.get(aliases(), creature_id, 0)
    end
  end

  def name_id(_creature_id), do: 0

  @doc """
  creature id => unit name id, for the creatures that stand in for a type 9 group's members (`@stated_units`):
  the ids the group lists, handed out in the order of both lists and from the start again where
  the creatures are more. Any listed id makes the client match. Which id belongs to
  which creature is a guess; in groups 2351, 6209 and 1584 both lists run in consecutive numbers.
  """
  @spec stand_ins() :: %{non_neg_integer() => non_neg_integer()}
  def stand_ins do
    case :persistent_term.get({__MODULE__, :stand_ins}, nil) do
      nil ->
        groups = Store.list(:target_groups)

        map =
          for %{type: @type_9, id: id} = group <- groups,
              units = Map.get(@stated_units, id, []),
              ids = listed(group),
              ids != [],
              {unit, name_id} <- Enum.zip(units, Stream.cycle(ids)),
              into: %{},
              do: {unit, name_id}

        # Static data not loaded yet (a test without the Store): don't cache.
        if groups != [], do: :persistent_term.put({__MODULE__, :stand_ins}, map)
        map

      map ->
        map
    end
  end

  @doc "The unit name id a text-named creature takes from its objective's type 9 group, if any."
  @spec alias_of(non_neg_integer()) :: non_neg_integer() | nil
  def alias_of(creature_id), do: Map.get(aliases(), creature_id)

  @doc """
  creature id => unit name id, for the creatures a TalkToTargetGroup objective's text names where
  its type 9 group lists one id that is not that creature's.
  """
  @spec aliases() :: %{non_neg_integer() => non_neg_integer()}
  def aliases do
    case :persistent_term.get({__MODULE__, :aliases}, nil) do
      nil ->
        case build_aliases(Store.list(:quest_objectives)) do
          {:ok, map} ->
            :persistent_term.put({__MODULE__, :aliases}, map)
            map

          # Static data not loaded yet: no aliases, and nothing cached.
          :unavailable ->
            %{}
        end

      map ->
        map
    end
  end

  defp build_aliases([]), do: :unavailable

  defp build_aliases(objectives) do
    if :ets.whereis(:bezgelor_data_texts) == :undefined do
      :unavailable
    else
      {:ok,
       for(
         %{type: @talk_to_target_group} = objective <- objectives,
         [member] <- [type_9_members(objective)],
         [creature] <- [text_creatures(objective)],
         creature != member,
         match?({:ok, _}, Store.get_creature_full(creature)),
         into: %{},
         do: {creature, member}
       )}
    end
  rescue
    # a table dropped between the check and the read
    ArgumentError -> :unavailable
  end

  defp type_9_members(objective) do
    group_id = Map.get(objective, :targetGroupIdRewardPane, 0)
    group_id = if group_id in [0, nil], do: Map.get(objective, :data, 0), else: group_id

    case Store.get(:target_groups, group_id) do
      {:ok, %{type: @type_9} = group} ->
        for i <- 0..6, id = Map.get(group, :"data#{i}", 0), is_integer(id) and id != 0, do: id

      _ ->
        []
    end
  end

  defp text_creatures(objective) do
    case BezgelorData.get_text(Map.get(objective, :localizedTextIdFull) || 0) do
      {:ok, text} when is_binary(text) ->
        ~r/\$[mp]?\(?creature=(\d+)/
        |> Regex.scan(text)
        |> Enum.map(fn [_, id] -> String.to_integer(id) end)
        |> Enum.uniq()

      _ ->
        []
    end
  end

  @doc """
  The creature ids the type 9 groups list, less those of the groups whose units are stated instead. An id those units
  send is left out of every group: with it the creature of that id would be marked for their step (the "Cave Entrance"
  units 16040-16042, which group 1609 of the challenge Cavern Clearing lists as well).
  """
  @spec members() :: MapSet.t()
  def members do
    case :persistent_term.get({__MODULE__, :members}, nil) do
      nil ->
        groups = Store.list(:target_groups)

        taken =
          for %{type: @type_9, id: id} = group <- groups,
              Map.get(@stated_units, id, []) != [],
              listed <- listed(group),
              into: MapSet.new(),
              do: listed

        ids =
          for %{type: @type_9} = group <- groups,
              not is_map_key(@stated_units, group.id),
              id <- listed(group),
              id not in taken,
              into: MapSet.new(),
              do: id

        # Static data not loaded yet (a test without the Store): don't cache.
        if groups != [], do: :persistent_term.put({__MODULE__, :members}, ids)
        ids

      ids ->
        ids
    end
  end

  @doc "Drop the cache (after reloading static data)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :members})
    :persistent_term.erase({__MODULE__, :aliases})
    :persistent_term.erase({__MODULE__, :stand_ins})
    :ok
  end
end
