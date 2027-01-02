defmodule BezgelorWorld.Quest.Info do
  @moduledoc """
  Static quest data, ported from NexusForever `QuestInfo` and
  `QuestObjectiveInfo`: a Quest2 entry with its objectives (QuestObjective),
  prerequisite quests and rewards (Quest2Reward), plus the reward formulas.

  Quest2 column names are the client table's (`preq_level`, `objective01`, ...);
  NexusForever's names are in the comments.
  """

  import Bitwise

  alias BezgelorData.Store
  alias BezgelorWorld.Quest.{DesignedCalls, Relations}
  alias BezgelorWorld.Tradeskills.WorkOrders

  @type objective :: %{
          optional(:quest_worlds) => [non_neg_integer()],
          optional(:zones) => [non_neg_integer()],
          optional(:set_items) => [non_neg_integer()],
          id: non_neg_integer(),
          type: non_neg_integer(),
          data: non_neg_integer(),
          count: non_neg_integer(),
          flags: non_neg_integer(),
          target_group: non_neg_integer(),
          locations: [non_neg_integer()],
          direction: [non_neg_integer()]
        }

  @type t :: %__MODULE__{
          id: non_neg_integer(),
          entry: map(),
          objectives: [objective()],
          prerequisite_quests: [non_neg_integer()],
          rewards: %{non_neg_integer() => map()}
        }

  defstruct [:id, :entry, objectives: [], prerequisite_quests: [], rewards: %{}]

  # Quest2 columns for NexusForever's arrays.
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]
  @prerequisite_keys [:preq_quest0, :preq_quest01, :preq_quest02]
  @exclusion_keys [:questIdExclusionPreq0, :questIdExclusionPreq1, :questIdExclusionPreq2]
  @pushed_item_keys [
    {:pushed_itemId0, :pushed_itemCount0},
    {:pushed_itemId01, :pushed_itemCount01},
    {:pushed_itemId02, :pushed_itemCount02},
    {:pushed_itemId03, :pushed_itemCount03},
    {:pushed_itemId04, :pushed_itemCount04},
    {:pushed_itemId05, :pushed_itemCount05}
  ]

  # QuestFlags / Quest2 flags tested by NexusForever QuestInfo.
  @flag_auto_complete 0x0001
  @flag_communicator_received 0x0008
  # Read by the client: the quest is handed in from the call that closes it (see call_turn_in?/1).
  @flag_call_turn_in 0x10000
  # Not in NexusForever: read by the client (see needs_mention?/1 and retakeable?/1).
  @flag_retakeable 0x0020
  @flag_needs_mention 0x0400
  @flag_cannot_abandon 0x4000
  @flag_cannot_abandon_when_achieved 0x8000
  @flag_contract 0x80000

  # Quest2 type: a task, which the client's zone map offers.
  @type_task 11

  # QuestObjectiveFlags
  @objective_sequential 0x0002
  @objective_hidden 0x0008
  @objective_optional 0x0020
  @objective_unknown_0200 0x0200

  @indicator_keys [
    :worldLocationsIdIndicator00,
    :worldLocationsIdIndicator01,
    :worldLocationsIdIndicator02,
    :worldLocationsIdIndicator03
  ]

  # QuestObjectiveType values whose progress is "dynamic" (per mille).
  @dynamic_types [2, 8, 15, 16, 46]

  @doc """
  Quest info for a Quest2 id: the one built at boot (`warm/0`), else built from the tables.
  """
  @spec get(non_neg_integer()) :: {:ok, t()} | :error
  def get(quest_id) do
    case :persistent_term.get({__MODULE__, :all}, %{}) do
      %{^quest_id => info} -> {:ok, info}
      _ -> build(quest_id)
    end
  end

  @doc """
  Build every quest's info once and keep them. The infos are made of static data, and reading
  one from `:persistent_term` copies nothing (an ETS table would copy the Quest2 row on every
  read and gain nothing). They are put all together, at boot; no call puts one at a time.
  """
  @spec warm() :: :ok
  def warm do
    if :persistent_term.get({__MODULE__, :all}, nil) == nil do
      infos =
        for row <- Store.list(:quests),
            id = Map.get(row, :id) || Map.get(row, :ID),
            {:ok, info} <- [build(id)],
            into: %{},
            do: {id, info}

      # Static data not loaded yet: don't keep.
      if infos != %{}, do: :persistent_term.put({__MODULE__, :all}, infos)
    end

    :ok
  end

  @doc "Drop the kept infos (after reloading static data)."
  def reset do
    :persistent_term.erase({__MODULE__, :all})
    :persistent_term.erase({__MODULE__, :exit_zones})
    :ok
  end

  defp build(quest_id) do
    with {:ok, stored} <- Store.get_quest(quest_id) do
      # A designed call can replace columns of its quest (DesignedCalls.quest_overrides/0).
      entry = Map.merge(stored, Map.get(DesignedCalls.quest_overrides(), quest_id, %{}))

      objectives =
        for key <- @objective_keys,
            id = Map.get(entry, key, 0),
            id != 0,
            {:ok, o} <- [Store.get_quest_objective(id)] do
          %{
            id: o.id,
            # The quest this objective belongs to, for rules that read the quest
            # (the accepted quest's items, a plan for the objective).
            quest_id: quest_id,
            type: Map.get(o, :type, 0),
            data: Map.get(o, :data, 0),
            count: Map.get(o, :count, 0),
            flags: Map.get(o, :flags, 0),
            # QuestObjective targetGroupIdRewardPane: the TargetGroup of the
            # creatures the objective is about (when `data` doesn't name them).
            target_group: Map.get(o, :targetGroupIdRewardPane, 0),
            # worldLocationsIdIndicator00-03: WorldLocation2 map markers.
            locations: indicators(o)
          }
          |> WorkOrders.put_set()
          |> put_direction(o)
          |> put_designed_area()
          |> put_skipped_at()
          |> put_exit_zones()
          |> put_reputation_faction(entry)
        end

      objectives = objectives |> put_opened_groups(quest_id) |> put_quest_worlds(entry)

      rewards =
        quest_id
        |> Store.get_quest_rewards()
        |> Map.new(fn r -> {r.id, r} end)

      {:ok,
       %__MODULE__{
         id: quest_id,
         entry: entry,
         objectives: objectives,
         prerequisite_quests:
           for(k <- @prerequisite_keys, q = Map.get(entry, k, 0), q != 0, do: q),
         rewards: rewards
       }}
    end
  end

  @doc "The map markers (WorldLocation2 ids) of a QuestObjective row."
  @spec indicators(map()) :: [non_neg_integer()]
  def indicators(row), do: for(k <- @indicator_keys, l = Map.get(row, k, 0), l != 0, do: l)

  # QuestObjective questDirectionId: the client's direction arrow for the objective, a QuestDirection of
  # QuestDirectionEntry rows, each a WorldLocation2 in a WorldZone (zone 0 = anywhere else). While the
  # player is in an entry's zone the arrow points at its location, so an entry is the next stop from its
  # zone; for "Look for Researcher Martinus" they are the lab's depths where he stands, its corridors, the
  # hillside door and the hillside. `direction` is those WorldLocation2 ids in the table's order. An
  # EnterArea (22) or data-less ActivateEntity objective without a map marker of its own (35 and 51 rows)
  # is placed at the first one, a reading that holds for the quests we can check against their text
  # (docs/design/designed-values.md, Quests).
  @enter_area 22
  @activate_entity 5

  defp put_direction(o, row) do
    direction = Store.quest_direction_locations(Map.get(row, :questDirectionId, 0))
    o = Map.put(o, :direction, direction)

    cond do
      direction != [] and absent_event_place?(o, row) ->
        Map.put(o, :locations, [hd(direction) | o.locations])

      o.locations != [] or direction == [] ->
        o

      place_by_direction?(o) ->
        Map.put(
          o,
          :locations,
          direction |> Enum.take(1) |> Enum.map(&BezgelorWorld.Teleporters.beyond/1)
        )

      # An ActivateEntity whose `data` is a trigger volume (`ObjectiveRules.volume_data?/1`) is placed
      # the same way and done there (`volume_area`, read by `ObjectiveRules.location_objective?/1`).
      BezgelorWorld.Quest.ObjectiveRules.volume_data?(o) ->
        o
        |> Map.put(
          :locations,
          direction |> Enum.take(1) |> Enum.map(&BezgelorWorld.Teleporters.beyond/1)
        )
        |> Map.put(:volume_area, true)

      true ->
        o
    end
  end

  @whole_quest 0xFFFFFFFF

  # The client opens a unit for use only on the step its own row names (Creature2 `questAnimStateId`, the quest, and
  # `questAnimObjectiveIndex`, the step; WildStar64.exe 0x14046c4d0, 0x1405a8b30), whatever group the step's row names. Where
  # the groups of some ActivateEntity steps are those of the same steps in another order, each such step takes the group whose
  # units the client opens on it. Over the client data these are the four steps of "Best Safecracker This Side of Nearside"
  # (6499, GitHub #4524): their rows name the chests of Levels C, B, A and D, and the client opens D, C, B and A, the order
  # in which the rows of the Exiles' 6167 name theirs. The chest of Level D counted for the last step, which waits for the
  # three before it, so nobody could do the first one.
  defp put_opened_groups(objectives, quest_id) do
    opened_on =
      for {%{type: @activate_entity, data: 0, target_group: group}, index}
          when group not in [0, nil] <-
            Enum.with_index(objectives),
          opens_on = opened_on(group, quest_id),
          opens_on != nil,
          into: %{},
          do: {index, {opens_on, group}}

    groups = Map.new(opened_on, fn {_index, opens_on_and_group} -> opens_on_and_group end)

    if Enum.sort(Map.keys(groups)) == Enum.sort(Map.keys(opened_on)) do
      objectives
      |> Enum.with_index()
      |> Enum.map(fn {o, index} ->
        %{o | target_group: Map.get(groups, index, o.target_group)}
      end)
    else
      objectives
    end
  end

  # The index of the one step of the quest all units of the group are opened on, or nil.
  defp opened_on(group, quest_id) do
    steps =
      for unit <- BezgelorData.Paths.target_group_creatures(group), uniq: true do
        case Store.get_creature_full(unit) do
          {:ok, %{questAnimStateId: ^quest_id, questAnimObjectiveIndex: index}}
          when index != @whole_quest ->
            index

          _ ->
            nil
        end
      end

    with [index] <- steps, do: index, else: (_ -> nil)
  end

  # An EnterArea still without a place gets the designed one (`Quest.DesignedAreas`, #400): map markers
  # (WorldLocation2 ids, so the objective is placed like one with its own markers) and/or the zones
  # whose entry completes it (`zones`).
  defp put_designed_area(%{type: @enter_area, locations: []} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      nil -> o
      area -> o |> Map.put(:locations, area.world_locations) |> Map.put(:zones, area.zones)
    end
  end

  # A designed place added to an objective that has markers of its own (`"also": true`).
  defp put_designed_area(%{type: @enter_area, locations: locations} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      # `travel_locations`: where `/c tp next` goes. Only the designed places, not the markers the
      # player cannot reach, whichever is nearer to the player. A record
      # that adds only zones (Metal Maw Prime 5827, #1609) leaves it to the objective's own markers.
      %{also: true} = area ->
        o
        |> Map.put(:locations, area.world_locations ++ locations)
        |> put_travel_locations(area.world_locations)
        |> Map.put(:zones, Map.get(o, :zones, []) ++ area.zones)

      # `"replace": true`: the designed places instead of the objective's own markers.
      # `"height"` and `"radius"`: how far they reach (`ObjectiveRules.at_location?/3`).
      %{replace: true} = area ->
        reach =
          for {key, m} <- [area_height: area.height, area_radius: area.radius],
              m,
              into: %{},
              do: {key, m}

        o |> Map.put(:locations, area.world_locations) |> Map.merge(reach)

      _ ->
        o
    end
  end

  # A scripted ActivateEntity that names nothing to use and has no place: done by being at its designed
  # place, as one with a map marker is (the SuperMall's "see all there is to see").
  defp put_designed_area(%{type: @activate_entity, data: 0, target_group: 0, locations: []} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      nil -> o
      area -> Map.put(o, :locations, area.world_locations)
    end
  end

  # Such an ActivateEntity whose own marker counts it somewhere it is not done (`"replace": true`): "Make your
  # way through" (Alpha Sanctum Expedition, 19313 and 19318) has only the marker of the portal, in the city, that
  # the step before it uses. `/c tp next` knows both: in the city it goes to the portal, inside to the place.
  defp put_designed_area(
         %{type: @activate_entity, data: 0, target_group: 0, locations: [_ | _] = locations} = o
       ) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      %{replace: true} = area ->
        o
        |> Map.put(:locations, area.world_locations)
        |> put_travel_locations(locations ++ area.world_locations)

      _ ->
        o
    end
  end

  # An ActivateEntity with a TargetGroup that the designed place also does (`"stand_in": true`): being at
  # the place counts, as it does for one with only a marker (`ObjectiveRules.location_objective?/1`); using
  # or defeating its units still counts.
  defp put_designed_area(%{type: @activate_entity, target_group: group} = o) when group != 0 do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      %{stand_in: true} = area ->
        o
        |> Map.put(:locations, area.world_locations)
        |> put_travel_locations(area.travel_locations)
        |> Map.put(:stand_in, true)

      _ ->
        o
    end
  end

  # `"place": true`: the objective's `data` is not what the step is about, so it is done at the designed place
  # only, as one without `data` is.
  defp put_designed_area(%{type: @activate_entity, target_group: 0} = o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      %{place: true} = area -> %{o | data: 0, locations: area.world_locations}
      _ -> o
    end
  end

  defp put_designed_area(o), do: o

  # The places that complete an optional step the player skipped (`"skipped": true`). Beside `locations`, not in
  # it: the step's own markers show where it is done.
  defp put_skipped_at(o) do
    case BezgelorWorld.Quest.DesignedAreas.get(o.id) do
      %{skipped: true} = area -> Map.put(o, :skipped_at, area.world_locations)
      _ -> o
    end
  end

  # An EnterArea whose map marker is the exit location of a WorldZone (WorldZone exitLocationId) is done
  # in that zone too, as a designed zone is (`ObjectiveRules.zone_area?/2`): the marker is the zone's
  # door, the zone the place the step names. "Locate the Western Embertree" (Restoring the Balance 6677,
  # QuestObjective 10387): marker 23810 at the tree's entrance, the exit of WorldZone 1641 "Western
  # Embertree", the cave under the tree where the step's Shrine of Protection stands, 31 m below the
  # marker (report 425: a player in the cave could not commune). The same holds for each of the
  # 8 EnterArea rows whose marker is a zone's exit: the Eastern and Northeastern Embertrees (10589,
  # 10590), Exo-Lab 22 (13526, 13533), the Phage Cannon of the Corrupted Installation (14473, 14534)
  # and Bladesworn Caverns (14697). Designed (docs/design/designed-values.md, Quests, "Area objectives").
  #
  # Not for a designed area with a radius of its own (`Quest.DesignedAreas`), which is that place and nothing about it:
  # the arch of Exo-Lab XC42 (13896, 13669) is the exit of the room the players land in, and the step is done in the arch.
  defp put_exit_zones(%{area_radius: _} = o), do: o

  defp put_exit_zones(%{type: @enter_area, locations: [_ | _] = locations} = o) do
    case Enum.flat_map(locations, &Map.get(exit_zones(), &1, [])) do
      [] -> o
      zones -> Map.put(o, :zones, Enum.uniq(Map.get(o, :zones, []) ++ zones))
    end
  end

  defp put_exit_zones(o), do: o

  # WorldLocation2 id => the WorldZones it is the exit location of. Kept once the zones are loaded.
  defp exit_zones do
    case :persistent_term.get({__MODULE__, :exit_zones}, nil) do
      nil ->
        exits =
          for zone <- Store.list(:zones),
              exit = Map.get(zone, :exit_location_id) || 0,
              exit > 0,
              reduce: %{} do
            acc -> Map.update(acc, exit, [zone.id], &(&1 ++ [zone.id]))
          end

        if exits != %{}, do: :persistent_term.put({__MODULE__, :exit_zones}, exits)
        exits

      exits ->
        exits
    end
  end

  defp put_travel_locations(o, []), do: o
  defp put_travel_locations(o, ids), do: Map.put(o, :travel_locations, ids)

  # A CompleteEvent (25) objective whose event cannot run in the marker's world, because it is missing from
  # PublicEvent.tbl or its row belongs to another world, is stood in for by its place
  # (`ObjectiveRules.event_stand_in?/1`). When its QuestDirection's first entry lies in a sub-zone of the
  # marker's world (a WorldZone, not 0 = anywhere), that entry is where the event would run, and it is a
  # place of the objective as well as the marker: the marker is often the door of the building the event is
  # in. "Defeat Exo-Lab security measures" (Last One In, Shut the Door 4853): QuestObjective 6751 (event 97,
  # not in the table) and 6852 (event 98, "Defend the Generator!" of world 1260) have the marker
  # WorldLocation2 37190 at the Exo-Lab's entrance; their QuestDirections 86 and 87 begin with entries 123
  # and 124 in WorldZone 19, at WorldLocation2 13337 and 13338 beside the first and the second console, about
  # 178 m away (reports 284, 1097, 1632, 1699, 1787, 1789 for the first, 1998 for the second). Of the data's
  # 152 CompleteEvent rows this adds a place to 6751, 9988 (Element of Surprise 6471: the Dustrunner's main
  # hold, under the crash-site marker) and 14337 (0.1 m from its marker), whose events are missing, and to
  # 6852, 9513 (Element of Surprise 6179, event 228 of world 1629), 10335 (Fall of the Bladevault Keeper,
  # event 300 of Crimelords of Whitevale) and 14619 (Come Out and Play 8095, event 445 of Hycrest
  # Insurrection), whose events are another world's. An event of the marker's own world keeps the marker
  # only (13973, event 397). For an event that runs for the quest (a definition it is served by) the place
  # does nothing: the objective is then no place. The stand-in is designed (docs/design/designed-values.md,
  # Quests). 6751, 6852 and 14619 are no longer stood in for: `BezgelorWorld.Scripts.QuestHoldouts` does them, and the place
  # they get here is only where the tracker points.
  @complete_event 25

  defp absent_event_place?(
         %{type: @complete_event, data: event, locations: [marker | _] = locations},
         row
       )
       when is_integer(event) and event > 0 do
    with {:ok, direction} <- Store.get(:quest_directions, Map.get(row, :questDirectionId, 0)),
         {:ok, entry} <-
           Store.get(:quest_direction_entries, Map.get(direction, :questDirectionEntryId00, 0)),
         zone when is_integer(zone) and zone > 0 <- Map.get(entry, :worldZoneId, 0),
         place when place not in [0, nil] <- Map.get(entry, :worldLocation2Id, 0),
         false <- place in locations,
         {:ok, %{worldId: world}} <- Store.get_world_location(place),
         {:ok, %{worldId: ^world}} <- Store.get_world_location(marker) do
      not event_in_world?(event, world)
    else
      _ -> false
    end
  end

  defp absent_event_place?(_o, _row), do: false

  defp event_in_world?(event, world) do
    case Store.get_public_event(event) do
      {:ok, %{worldId: ^world}} -> true
      _ -> false
    end
  end

  defp place_by_direction?(%{type: @enter_area}), do: true
  defp place_by_direction?(%{type: @activate_entity, data: 0, target_group: 0}), do: true
  defp place_by_direction?(_), do: false

  # The worlds a quest is done in: those of its objectives' map markers and of its receiver's location.
  # CompleteEvent objectives carry them as `quest_worlds` (see `ObjectiveRules.paired_event?/1`).
  defp put_quest_worlds(objectives, entry) do
    if Enum.any?(objectives, &(&1.type == 25)) do
      receivers =
        for k <- [:WorldLocation2IdReceiver, :worldLocation2IdReceiver],
            l = Map.get(entry, k, 0),
            l != 0,
            do: l

      worlds =
        for l <- receivers ++ Enum.flat_map(objectives, & &1.locations),
            {:ok, %{worldId: world}} <- [Store.get_world_location(l)],
            uniq: true,
            do: world

      Enum.map(objectives, fn
        %{type: 25} = o ->
          o |> Map.put(:quest_worlds, worlds) |> Map.put(:quest_level, Map.get(entry, :conLevel))

        o ->
          o
      end)
    else
      objectives
    end
  end

  # A reputation threshold objective ("Raise your Reputation with the Algoroc
  # Accord": ActivateEntity, no data, no TargetGroup, count 1000 or more, flag
  # 0x400) is about the faction the quest rewards reputation with
  # (faction2IdRewardReputation00; 260, 533 and 609 for the three the client
  # data has: counts 1000, 3500 and 1000). `reputation_faction` is that faction.
  @reputation_flag 0x0400
  @reputation_min_count 1000

  defp put_reputation_faction(
         %{type: 5, data: 0, target_group: 0, count: count, flags: flags} = o,
         entry
       )
       when count >= @reputation_min_count and (flags &&& @reputation_flag) != 0 do
    case Map.get(entry, :faction2IdRewardReputation00, 0) do
      0 -> o
      faction -> Map.put(o, :reputation_faction, faction)
    end
  end

  defp put_reputation_faction(o, _entry), do: o

  @doc "A Quest2 column (0 when absent)."
  def field(%__MODULE__{entry: entry}, key), do: Map.get(entry, key, 0)

  @doc """
  Quest-gated items to give on accept: the Item2 ids whose
  `quest2IdActivationRequired` is this quest, whose ItemSpecial casts a spell when
  used, and which no quest pushes or rewards and no CollectItem objective asks for
  (`BezgelorData.Store.quest_activation_items/1`; the rule is a design,
  docs/design/designed-values.md, Quests).
  """
  @spec activation_items(t()) :: [non_neg_integer()]
  def activation_items(%__MODULE__{id: id}), do: BezgelorData.Store.quest_activation_items(id)

  def auto_complete?(info), do: flag?(info, @flag_auto_complete)
  @doc "The quest can be accepted and completed via the communicator."
  def communicator_received?(info), do: flag?(info, @flag_communicator_received)

  @doc """
  Quest2 flag 0x10000: the quest is handed in from the communicator call that closes it. The client's
  call display (FUN_14043bf30, 0x14043c100) shows a call that delivers a quest the player has Accepted
  or Achieved only when the quest has this flag (and the call is one of the quest's own); the call's
  hand-in button then sends ClientQuestComplete with its communicator bit set (FUN_140557000: the bit
  is "a call dialog is open"). 31 quests have the flag, all with a call whose condition is that quest
  Achieved (3673 "Contact with Thayd", call 1281; 5604, call 4501; 6650 "Scientific Method", call
  3168), and only 4 of them also have flag 0x8.
  """
  def call_turn_in?(info), do: flag?(info, @flag_call_turn_in)

  @doc """
  A quest an NPC or object gives, handed in over the datachron (flag 0x8), that no creature receives.
  The client's hand-in button (quest tracker, quest log, alert) needs a contact: `Quest:GetContactInfo`
  (0x140663eb0) looks for one among the creatures with the quest in `questIdReceive` and returns nothing
  for a quest without any, and all three then show no button. One quest is such: "Torine Battlecall"
  (6558, #2342), "Speak to Dorian via the datachron", which no Dorian Walker receives. The server hands it
  in (`BezgelorWorld.Zone.PlayerQuests.hand_in_unreceived/1`) for who still holds it: no giver of it is placed
  any more (#3001).
  """
  @spec unreceived?(t()) :: boolean()
  def unreceived?(%__MODULE__{id: id} = info) do
    communicator_received?(info) and not call_turn_in?(info) and Relations.receivers(id) == [] and
      Relations.givers(id) != []
  end

  def cannot_abandon?(info), do: flag?(info, @flag_cannot_abandon)
  def cannot_abandon_when_achieved?(info), do: flag?(info, @flag_cannot_abandon_when_achieved)
  def contract?(info), do: flag?(info, @flag_contract)

  @doc """
  Quest2 flag 0x400: the client offers the quest only once a communicator call has offered it. Its
  availability check (FUN_140552550, mask bit 9, reason 0xb) fails such a quest unless the client
  holds it in its map of inactive quests (manager +0x28, FUN_140552fd0: Botched, Mentioned, Abandoned
  or Ignored, filled by FUN_1405fbdc0) or holds it Completed with flag 0x20 or a repeat period. The
  givers' list (0x1405a8d40, mask 0xffffdfff) then shows no marker and no dialog for it.
  """
  def needs_mention?(info), do: flag?(info, @flag_needs_mention)

  @doc "Quest2 flag 0x20: a Completed quest can be taken again (the client's checks above and 0x14043d870)."
  def retakeable?(info), do: flag?(info, @flag_retakeable)

  @doc """
  Quest2 `questIdExclusionPreq0`-`questIdExclusionPreq2`: the quests that shut this one out, the alternate
  versions of one chain ("From the Wreckage" 3479 and "Reporting for Duty" 3480, "Boon of Hydris" 6785 and
  "The Sunken Temple" 6794). The client's availability check (FUN_140552550, mask bit 7, reason 9, which
  calls FUN_140552c80 when the bit is set) refuses a quest while one of them is in the log as Active
  (Accepted or Achieved) or Completed: FUN_1405fbc40's state is not 0 (the quest is known to the client)
  and the quest is not in the manager's map of inactive quests (+0x28, Botched, Mentioned, Abandoned and
  Ignored). An alternative only set aside that way does not shut the quest out, which is
  `BezgelorWorld.Quest.QuestLog.shut_out_by/3`'s rule for the accept as well.
  """
  @spec exclusions(t()) :: [non_neg_integer()]
  def exclusions(info),
    do: for(k <- @exclusion_keys, id = field(info, k), is_integer(id) and id > 0, do: id)

  @doc """
  A Completed quest can be taken again: flag 0x20 or a repeat period. The client's availability
  check (FUN_140552490, mask bit 0, reason 2) refuses a quest it holds in any state, except a
  Completed one with flag 0x20 or a repeat period (Quest2 +0x1b4); such a quest is offered again,
  with no wait for a flag-0x20 quest, which has no period. "Mining Opportunity" (5284, flags 0x21)
  is one: its giver shows it again once it is done.
  """
  @spec take_again?(t()) :: boolean()
  def take_again?(info), do: retakeable?(info) or repeat_period(info) != 0

  defp flag?(info, flag), do: (field(info, :flags) &&& flag) != 0

  @doc "QuestRepeatPeriod: 0 none, 1 daily, 2 weekly, 3 monthly, 4 yearly."
  def repeat_period(info), do: field(info, :questRepeatPeriodEnum)

  @doc """
  Items pushed into the inventory on accept: `[{item_id, count}]`. A count of 0 is 1:
  the four Quest2 rows with a pushed item and count 0 (2648 item 5668, 3510 item 6496,
  3668 item 6912, 5127 item 12882) are tools the quest then needs (3668's Datachron
  Tracking Program has a use spell that its objectives follow), and 113 of the other
  rows say 1 or more, so 0 is "not filled in", not "none". NexusForever's
  `ItemCreate(.., 0)` creates nothing.
  """
  def pushed_items(info) do
    for {id_key, count_key} <- @pushed_item_keys,
        id = field(info, id_key),
        id != 0,
        do: {id, max(field(info, count_key), 1)}
  end

  @doc """
  The item that starts the quest when used, as `[{item_id, 1}]`, or `[]`: Quest2 `preq_item` when
  that item's Item2 `quest2IdActivation` is this quest (true for all 28 quests no creature gives;
  34 other `preq_item`s name an item that does not start the quest).

  For a few quests only the item names the quest: "A Heart of Stone" (4968) has no `preq_item`, and
  Stonefist's Heart (12648) starts it (#233). Such an item counts when no creature gives the quest and
  the client's map does not offer it either (a task, type 11).
  """
  @spec starter_items(t()) :: [{non_neg_integer(), pos_integer()}]
  def starter_items(info) do
    case field(info, :preq_item) do
      0 ->
        if field(info, :type) != @type_task and Relations.givers(info.id) == [],
          do: for(item <- Store.quest_started_by(info.id), do: {item, 1}),
          else: []

      item ->
        if BezgelorData.Store.item_quest_activation(item) == info.id, do: [{item, 1}], else: []
    end
  end

  @doc """
  Experience rewarded on completion (NexusForever `GetRewardExperience`):
  RewardXpOverride, else Quest2Difficulty.XpMultiplier x
  XpPerLevel[ConLevel].BaseQuestXpPerLevel.
  """
  @spec reward_experience(t()) :: non_neg_integer()
  def reward_experience(info) do
    case field(info, :reward_xpOverride) do
      0 ->
        with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
             {:ok, xp} <- Store.get_xp_per_level(field(info, :conLevel)) do
          trunc(f32(f32(difficulty.xpMultiplier) * xp.baseQuestXpPerLevel))
        else
          _ -> 0
        end

      override ->
        override
    end
  end

  @doc """
  Money (credits) rewarded on completion (NexusForever `GetRewardMoney`):
  RewardCashOverride, else ConLevel ^ GameFormula[530].Datafloat0 x
  Quest2Difficulty.CashRewardMultiplier (single precision, as MathF), to the
  nearest credit: the retail servers' chat says 7,484 for 7,483.68 and 4,989
  for 4,989.12, and the client's reward window shows 7,484 for the first.
  """
  @spec reward_money(t()) :: non_neg_integer()
  def reward_money(info) do
    case field(info, :reward_cashOverride) do
      0 ->
        with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
             {:ok, formula} <- Store.get_game_formula(530) do
          base = f32(:math.pow(field(info, :conLevel), f32(formula.datafloat0)))
          round(f32(base * f32(difficulty.cashRewardMultiplier)))
        else
          _ -> 0
        end

      override ->
        override
    end
  end

  @doc """
  The reputation amounts in a quest's tables, those of 0 left out: `[{faction_id, amount}]`. A hand-in
  asks for what `BezgelorWorld.Progress.Reputation.own_side/2` and `with_main_share/2` make of them.

  NexusForever gives none (it skips Quest2Reward type 2). The client tables
  give two sources, both used here (designed; docs/design/designed-values.md):

    * the quest's own columns `faction2IdRewardReputation00/01`, each worth
      `rewardReputationOverride0N` or, with no override, the rule the table's
      other reward columns follow: Quest2Difficulty.repRewardMultiplier x
      XpPerLevel[conLevel].baseRepRewardPerLevel (as XP is
      xpMultiplier x baseQuestXpPerLevel);
    * Quest2Reward rows of type 2 (Reputation): objectId = faction,
      objectAmount = amount. Where a row and a column name the same faction
      the row's explicit amount wins, so nothing is counted twice.

  Last come the amounts retail gave that no table has (`unlisted_reputations/1`).
  """
  @spec reward_reputations(t()) :: [{non_neg_integer(), non_neg_integer()}]
  def reward_reputations(info) do
    from_columns =
      for {faction_key, override_key} <- [
            {:faction2IdRewardReputation00, :rewardReputationOverride00},
            {:faction2IdRewardReputation01, :rewardReputationOverride01}
          ],
          faction = field(info, faction_key),
          faction != 0,
          do: {faction, default_reputation(info, field(info, override_key))}

    from_rows =
      for %{quest2RewardTypeId: 2, objectId: faction, objectAmount: amount} <-
            Map.values(info.rewards),
          faction != 0,
          do: {faction, amount}

    rows = Map.new(from_rows)

    (Enum.reject(from_columns, fn {faction, _} -> Map.has_key?(rows, faction) end) ++
       Enum.sort(from_rows))
    |> Enum.reject(fn {_faction, amount} -> amount <= 0 end)
    |> Kernel.++(unlisted_reputations(Map.get(info, :id)))
  end

  # "The Deathbringer's Sword" (6424, GitHub #3312): its hand-in showed "+32000 Wilderrun - Torine Sisterhood
  # Aggressive Rep" (Faction2 1240) after the quest's other lines, in a 2016 recording. The reward pane does not name it.
  @unlisted_reputations %{6424 => [{1240, 32_000}]}

  @doc """
  The reputations a hand-in of `quest_id` gave on the retail servers that neither the client's tables nor its reward
  pane have, `[{faction_id, amount}]`; seen in a recording (docs/design/designed-values.md, "The Torine after The
  Deathbringer's Sword").
  """
  @spec unlisted_reputations(non_neg_integer()) :: [{non_neg_integer(), pos_integer()}]
  def unlisted_reputations(quest_id), do: Map.get(@unlisted_reputations, quest_id, [])

  @doc "Every quest with such a reputation (`unlisted_reputations/1`), `%{quest id => [{faction_id, amount}]}`."
  @spec unlisted_reputations() :: %{non_neg_integer() => [{non_neg_integer(), pos_integer()}]}
  def unlisted_reputations, do: @unlisted_reputations

  defp default_reputation(_info, override) when is_number(override) and override > 0,
    do: trunc(override)

  defp default_reputation(info, _override) do
    with {:ok, difficulty} <- Store.get_quest2_difficulty(field(info, :quest2DifficultyId)),
         {:ok, xp} <- Store.get_xp_per_level(field(info, :conLevel)) do
      trunc(
        f32(
          f32(Map.get(difficulty, :repRewardMultiplier, 0)) *
            Map.get(xp, :baseRepRewardPerLevel, 0)
        )
      )
    else
      _ -> 0
    end
  end

  # Objectives (QuestObjectiveInfo / QuestObjective)

  def sequential?(objective), do: (objective.flags &&& @objective_sequential) != 0
  def hidden?(objective), do: (objective.flags &&& @objective_hidden) != 0
  def optional?(objective), do: (objective.flags &&& @objective_optional) != 0

  @doc """
  Does the step count a unit again: a use of a unit that already advanced it advances it once
  more, so the step counts uses rather than distinct units?

  The rows of Winterfest's four city dailies do, and so the reading (`Quest.CountsAgain`, the
  designed list of their objective ids): Plushie Panic (QuestObjective 21083 / 21094) asks for 8
  catches of the 6 Runaway Plushies, Consumerism Converts (21095 / 21096) for 6 conversions of the
  3 proselytizers, Rising Returns (21097 / 21115) for 8 packages of the Failed Deliveries, and
  Skinflint Savings (21135 / 21136) for 8 /makeitrain on the Hesitant Customers. All eight carry
  QuestObjective flag 0x4.

  The flag is not read on its own: objective 8247 (quest 5593) carries it too, and that quest
  counts a mine once per player (docs/design/designed-values.md, Quests). Nor is it needed: the
  Dominion's "Recommended Doses" (7757, objective 14295) does not carry it, and a recording shows four
  shots at one creature count four times. So every other quest keeps the once-per-unit rule
  (`Quest.QuestLog`), and only the designed list counts again. A designed value
  (docs/design/designed-values.md, Quests).

  The readings of the Progress Panels count a panel again as well: each waits for a reagent
  (`BezgelorWorld.Quest.ObjectiveRules.reading_step?/1`).
  """
  @spec counts_again?(objective()) :: boolean()
  def counts_again?(objective) do
    id = Map.get(objective, :id)
    BezgelorWorld.Quest.CountsAgain.objective?(id) or BezgelorWorld.Quest.ObjectiveRules.reading_step?(id)
  end

  # QuestObjectiveType SucceedCSI: the visible objective of a unit group whose units a hidden
  # checklist counts.
  @succeed_csi 12
  @group_checklist_types [14, 18]

  @doc """
  Is `objective` the visible face of a hidden checklist on the same units, one that is done with
  the checklist and not with the first unit of it?

  "Survey Says" (5970, GitHub 973): 9039 "Search for survey data on fallen surveyors" (SucceedCSI,
  count 1, no `data`, TargetGroup 2901) and 9038 (a hidden ActivateTargetGroupChecklist, count 5,
  `data` 2901, no text) name the same five Fallen Surveyors. The first one searched completed 9039
  and left the quest log with no objective text for the other four; players stopped at 4 of 5. The
  quest's own text ("None of the dead surveyors have the data?", the Achieved line) is said once all
  five are searched, so 9039 is done when 9038 is (`QuestLog`, the way optional objectives follow).
  This is the only quest of the client data with such a pair (a SucceedCSI by TargetGroup, hidden
  checklist of the same group with a larger count). A designed reading (docs/design/designed-values.md, Quests).
  """
  @spec checklist_follower?(map(), [map()]) :: boolean()
  def checklist_follower?(%{type: @succeed_csi} = objective, objectives) do
    group = Map.get(objective, :target_group, 0)

    not hidden?(objective) and Map.get(objective, :data, 0) == 0 and group > 0 and
      Enum.any?(objectives, fn o ->
        o.id != objective.id and hidden?(o) and o.type in @group_checklist_types and
          o.data == group and o.count > objective.count
      end)
  end

  def checklist_follower?(_objective, _objectives), do: false

  # Defense Breach (4753): the hidden checklist 17804, beside 6596 "Destroy Chua Tunnel Entrances".
  @tallies [17_804]

  @doc """
  Is `objective` a hidden checklist that names no units and takes the bits of the checklist before it,
  once the units' look for done has played?

  "Defense Breach" (4753): the Groundswell Drill (20414) of a destroyed Chua Tunnel Entrance plays its way
  out (ModelSequence 1112, AP_State1_State0, prerequisite 26533) while the entrance's bit is set in 6596,
  and stands in its end state (1118, AP_State0_Idle, 26534) once the same bit is set in 17804; drill and
  entrance show only while that bit is clear (26535). No client data says who sets it, so retail's script
  did. Of the checklists (type 14) that name no units, only this one is read by a unit. Derived
  (docs/design/designed-values.md, Quests).
  """
  @spec tally?(map()) :: boolean()
  def tally?(objective), do: Map.get(objective, :id) in @tallies

  @doc """
  Dynamic objectives count progress in per mille rather than units: kill
  objectives with a count above 1 (NexusForever `QuestObjective.IsDynamic`).
  """
  def dynamic?(objective) do
    objective.type in @dynamic_types and objective.count > 1 and
      (objective.flags &&& @objective_unknown_0200) == 0
  end

  @doc """
  An objective with nothing to drive it, which completes with the quest's other
  objectives, like optional ones (and on accept when it is the only one):

    * a hidden objective with no data, no target group and no map marker (e.g.
      QuestObjective 13391 in "Contact with Thayd"). Carbine's server scripts
      completed these. Not one whose units are known (`ObjectiveRules.designed_use_units/1`: the forges of "Firebomb
      the Forges" 7911, 14311; the circuit of "The Sunken Temple" 6794, 11509; the remains of "Strange Skeech" 7720,
      14170), which do it;
    * a hidden VirtualCollect (32) with no target group, no map marker, no text and no
      unit the client ties to it: its `data` is a virtual item, not a unit, so it names
      nothing to use or kill either. "Side Effects" (7752, GitHub 1958): 18062, virtual
      item 1060 "Researcher Anton's Field Journal Notes", count 4, beside the visible
      "Collect Anton's Field Journal Pages" (15932). Fifteen required rows in nine quests
      have this shape, fourteen more are optional;
    * the designed stand-in of audit class `sole_step` (`ObjectiveRules.sole_step_stand_in?/1`:
      "Look to the sky", They're Back! 3766, the quest's only objective). Our design,
      not retail evidence (bez-8fzv);
    * a hidden VirtualCollect (32) with no TargetGroup, no map marker and no unit in its text: its
      `data` is a virtual item, a name and an icon, and no unit hands it over (not a looted one,
      `ObjectiveRules.looted?/1`, and none Jabbithole recorded for it,
      `ObjectiveRules.virtual_collect_reference/1`). Lifecaller Initiation (6369): 14698 "Makes the
      Staff" (VirtualItem 552), beside the visible steps that forge it. "Side Effects" (GitHub #1958:
      18062, the Field Journal Notes) was the first case found; the pages Jabbithole recorded for it
      count it too (#2010), and it still finishes with the visible steps. Our reading (docs/design/designed-values.md, Quests).
    * a hidden SucceedCSI (12) with no data and no target group, with or without a map marker
      (`ObjectiveRules.nameless_csi?/1`): the five wards of "The Cries of the Forest" (5118, GitHub #2470). The use of
      their Soul Sprouts does them (`ObjectiveRules.shuts_step?/2`); a quest saved before that rule has its sprouts
      counted and the wards open, and completes them here.

  Not one a script does itself (`BezgelorWorld.Script.Registry.owned_objective?/1`): the hidden step of Anti-Air Support
  (4761, 7821) comes two seconds after the visible one.
  """
  def undriven?(%{id: 14_311}), do: false

  def undriven?(objective) do
    not BezgelorWorld.Script.Registry.owned_objective?(Map.get(objective, :id)) and
      ((hidden?(objective) and Map.get(objective, :target_group, 0) == 0 and
          Map.get(objective, :locations, []) == [] and
          BezgelorWorld.Quest.ObjectiveRules.designed_use_units(Map.get(objective, :id)) == [] and
          (objective.data == 0 or unsourced_virtual_collect?(objective))) or
         unitless_virtual_collect?(objective) or
         BezgelorWorld.Quest.ObjectiveRules.nameless_csi?(objective) or
         BezgelorWorld.Quest.ObjectiveRules.sole_step_stand_in?(objective))
  end

  @virtual_collect 32

  defp unitless_virtual_collect?(%{type: @virtual_collect, id: _} = objective) do
    hidden?(objective) and Map.get(objective, :target_group, 0) == 0 and
      Map.get(objective, :locations, []) == [] and
      BezgelorWorld.Quest.ObjectiveRules.virtual_collect_text_units(objective) == [] and
      not BezgelorWorld.Quest.ObjectiveRules.anim_tied?(objective)
  end

  defp unitless_virtual_collect?(_objective), do: false

  defp unsourced_virtual_collect?(%{type: @virtual_collect} = objective),
    do:
      not BezgelorWorld.Quest.ObjectiveRules.looted?(objective) and
        BezgelorWorld.Quest.ObjectiveRules.virtual_collect_text_units(objective) == [] and
        BezgelorWorld.Quest.ObjectiveRules.virtual_collect_reference(objective) == %{
          kill: [],
          use: []
        }

  defp unsourced_virtual_collect?(_objective), do: false

  # QuestObjectiveType: CollectItem (data = item), ObtainSchematic (data = a tradeskill
  # schematic: the player must hold what it makes; "Obtain ... for the Logistic Officers").
  @collect_item 4
  @obtain_schematic 38

  @doc """
  The item a CollectItem or ObtainSchematic objective wants the player to hold
  (the schematic's output for the latter), or nil for other objectives.
  """
  @spec collect_item(objective()) :: non_neg_integer() | nil
  def collect_item(%{type: @collect_item, data: item_id}), do: item_id

  def collect_item(%{type: @obtain_schematic, data: schematic_id}) do
    case BezgelorData.Tradeskills.schematic(schematic_id) do
      %{item2IdOutput: item} when item != 0 -> item
      _ -> nil
    end
  end

  def collect_item(_), do: nil

  @doc """
  The items the objective can ask for: `collect_item/1`'s, or the six of a work order's set, of which an
  order in the log asks for one (`BezgelorWorld.Tradeskills.WorkOrders.item/2`). [] when it counts no item.
  """
  @spec collect_items(objective()) :: [non_neg_integer()]
  def collect_items(%{set_items: items}), do: items
  def collect_items(objective), do: objective |> collect_item() |> List.wrap()

  @doc "The progress at which the objective is complete."
  def max_progress(objective), do: if(dynamic?(objective), do: 1000, else: objective.count)

  # QuestObjectiveType values the client keeps as a checklist (WildStar64.exe 1.7.8.16042,
  # FUN_1405517a0: types 10, 13, 14 ActivateTargetGroupChecklist and 18 TalkToTargetGroup
  # always; 27 and 28 by their data, `@soldier_activate_types`).
  @checklist_types [10, 13, 14, 18]

  # Types 27 and 28 name a PathSoldierActivate row (`data`): FUN_1405517a0 reads the row
  # (FUN_140223380, the "PathSoldierActivate" table) and keeps the objective as a checklist when
  # its soldierActivateModeEnum (+0x10) is 1 or 2. Five objectives are: the cages of "Kidnappings"
  # (4520, objective 6181, row 217: 13677 x 6, captured with indices 0-13), 7191, 7192, 7381, 7647.
  @soldier_activate_types [27, 28]
  @soldier_activate_checklist_modes [1, 2]

  @doc """
  Does the client read this objective's progress as a checklist: a bitmask with one bit
  per unit, the unit's `QuestChecklistIdx` (ServerEntityCreate)? For these objectives the
  client shows the number of set bits as the progress (FUN_1406113b0 calls the objective's
  vtable +0x48, which counts the bits of the value at +0x1c, 0x140575a90) and a unit's own
  bit says whether that unit is done (prerequisite type 94, FUN_14049f5b0 ->
  FUN_140611680: `progress & (1 << idx)` for `idx` < 32). A plain count of 1 sets bit 0:
  every unit with index 0 looks done.

  Types 27 and 28 are checklists when their PathSoldierActivate row's mode is 1 or 2: sent as a
  count, "Kidnappings" (4520) showed 6 cages opened as 0b110, two bits of six (33 %).
  """
  @spec checklist?(objective()) :: boolean()
  def checklist?(%{type: type} = objective) when type in @soldier_activate_types do
    case BezgelorData.Store.get(:path_soldier_activates, Map.get(objective, :data, 0)) do
      {:ok, %{soldierActivateModeEnum: mode}} -> mode in @soldier_activate_checklist_modes
      _ -> false
    end
  end

  def checklist?(objective), do: objective.type in @checklist_types

  @doc false
  def checklist_types, do: @checklist_types

  # Round a float to single precision (C# float arithmetic).
  defp f32(value) do
    <<f::float-32>> = <<value::float-32>>
    f
  end
end
