defmodule BezgelorWorld.Quest.LiveEventGivers do
  @moduledoc """
  The quests that belong to a live event (`BezgelorWorld.LiveEvents`), which are offered only while
  that event is on.

  Which event a quest belongs to (`index/0`), the first of these that says so:

    1. **Named.** The event names it (`quest_ids` in `designed_live_events.json`): the SuperMall's
       two quests, which the client files under Winterfest and a Winterfest unit gives.
    2. **Given by the event's unit.** A unit the event puts up gives it
       (`designed_live_event_spawns.json`, Creature2 `questIdGiven`). A quest given by units of two
       events belongs to the first in definition order. One such a unit only receives is not taken.
    3. **Category.** Quest2 `questCategoryId` is a category of the event (`quest_category_ids`). The
       client files its holiday quests under QuestCategory rows of their own ("Live Events - Holiday -
       Shade's Eve" 68, "... - Protostar Winterfest" 69), so this is the client's own statement.
    4. **Decoration.** A step uses a decoration that is unlocked only by the event: an
       ActivateTargetGroupChecklist (14) of a TargetGroup with the active prop of a HousingDecorInfo
       row whose `prerequisiteIdUnlock` asks for a public event of the event (PublicEvent, 117).
       "Trick or Treat" (9772, 9732) is filed under Housing, and its Candy Bowl (66088) is unlocked by
       Prerequisite 35911, PublicEvent 648 "Shade's Eve!".

  While the event is off no path offers the quest: `QuestLog.accept/3` and `push/3` refuse it with
  `:event_closed` (`BezgelorWorld.Why.QuestRefusal` says so in the player's words), no communicator
  call delivers it, it cannot be shared, and a giver that stands all year is out of the view of a
  player who has nothing to do with it (`giver_gate/1`): the client draws the offer mark over a giver by
  itself, from the Creature2 row and the quests it knows, and the server has no other say in it. Only
  offers are held back. A player who holds the quest keeps it and its steps count. Who takes it in and
  stands all year, as Shade's Eve's people do, stays in view for the holder. The crowd that stands all year for the
  event follows the same rule (`crowd_gate/1`). A unit the event put up that takes
  in a quest is there for a player who has it finished (`BezgelorWorld.Zone.LiveEventHooks`). Designed reading
  (docs/design/designed-values.md, Quests).
  """

  alias BezgelorData.{Housing, Store}
  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.Quest.{Info, Relations}

  @activate_target_group_checklist 14
  @public_event 117
  @public_event_objective 118
  @equal 1
  # Quest2's six objective columns.
  @objective_keys [
    :objective0,
    :objective01,
    :objective02,
    :objective03,
    :objective04,
    :objective05
  ]

  @type giver_gate ::
          {:event_giver, events :: [LiveEvents.id()], quests :: [non_neg_integer()]}

  @doc "The event a quest belongs to, or nil."
  @spec event_of(non_neg_integer()) :: LiveEvents.id() | nil
  def event_of(quest_id) when is_integer(quest_id), do: Map.get(index(), quest_id)
  def event_of(_quest_id), do: nil

  @doc """
  May the quest be offered now? False only for a quest of an event that is off (`index/0`).
  The dialog of a unit (`BezgelorWorld.Quest.ClientActivation`) asks this before it offers one.
  """
  @spec offerable?(non_neg_integer()) :: boolean()
  def offerable?(quest_id) do
    case event_of(quest_id) do
      nil -> true
      event -> LiveEvents.active?(event)
    end
  end

  @doc """
  The visibility gate of a unit that gives quests of live events and stands whether they are on or
  not: `{:event_giver, events, quests}`, the events of the quests it gives and every quest it gives or
  takes in. `BezgelorWorld.Zone.VisibilityGates` shows it while one of the events is on, and to a
  player who holds one of the quests. nil, so in view as ever, for a unit that

    * also gives a quest of no event;
    * is put up by an event (it stands only then);
    * gives only quests whose own Quest2 `prerequisiteId` asks for a public event or one of its
      objectives: the client shows no offer for them by itself ("Pay Tribute!" 9717, the zPrix 10115).
  """
  @spec giver_gate(non_neg_integer()) :: giver_gate() | nil
  def giver_gate(creature_id), do: Map.get(data().givers, creature_id)

  @doc """
  The visibility gate of a creature that is part of a live event's crowd (`crowd` in `designed_live_events.json`): people
  the world holds all year who are there for the event, such as Shade's Eve's Hooligans and Revelers in Thayd. As
  `giver_gate/1`: in view while the event is on, and for a player who holds one of the quests the entry names.
  Else nil.
  """
  @spec crowd_gate(non_neg_integer()) :: giver_gate() | nil
  def crowd_gate(creature_id), do: Map.get(data().crowd, creature_id)

  @doc "The quests that belong to a live event: `%{quest_id => event id}`."
  @spec index() :: %{non_neg_integer() => LiveEvents.id()}
  def index, do: data().quests

  @doc "Build the cache (if static data is loaded)."
  @spec warm() :: :ok
  def warm do
    data()
    :ok
  end

  # `%{quests: index/0, givers: %{creature_id => giver_gate/1}, crowd: %{creature_id => crowd_gate/1}}`: a zone asks for
  # the gate of each of its units as it loads.
  defp data do
    case :persistent_term.get({__MODULE__, :data}, nil) do
      nil ->
        quests = build()
        data = %{quests: quests, givers: giver_gates(quests), crowd: crowd_gates()}
        # Static data not loaded yet: don't keep.
        if Store.count(:quests) != 0, do: :persistent_term.put({__MODULE__, :data}, data)
        data

      data ->
        data
    end
  end

  @doc "Drop the cache (after reloading static data)."
  @spec reset() :: :ok
  def reset do
    :persistent_term.erase({__MODULE__, :data})
    :ok
  end

  # Each rule in turn; a quest an earlier one has placed stays there.
  defp build do
    events = LiveEvents.definitions()

    for rule <- [&named/1, &given/1, &filed/1, &decorated/1],
        {quest_id, event} <- rule.(events),
        reduce: %{} do
      acc -> Map.put_new(acc, quest_id, event)
    end
  end

  defp named(events), do: for(%{id: event, quest_ids: ids} <- events, id <- ids, do: {id, event})

  defp given(events) do
    for %{id: event} <- events,
        %{creature_id: creature} <- LiveEvents.event_spawn_defs(event),
        quest_id <- Relations.given_by(creature),
        do: {quest_id, event}
  end

  defp filed(events) do
    by_category =
      for %{id: event} = e <- events, id <- e.quest_category_ids, into: %{}, do: {id, event}

    for quest <- Store.list(:quests),
        event = by_category[Map.get(quest, :questCategoryId)],
        do: {row_id(quest), event}
  end

  defp decorated(events) do
    by_public_event =
      for %{id: event} = e <- events, id <- e.public_event_ids, into: %{}, do: {id, event}

    by_group =
      for decor <- Housing.decor_list(),
          creature = Map.get(decor, :creature2IdActiveProp, 0),
          creature != 0,
          event = by_public_event[unlocking_event(Map.get(decor, :prerequisiteIdUnlock, 0))],
          group <- Relations.target_groups(creature),
          into: %{},
          do: {group, event}

    by_objective =
      for %{type: @activate_target_group_checklist, data: group} = objective <-
            Store.list(:quest_objectives),
          event = by_group[group],
          into: %{},
          do: {row_id(objective), event}

    for quest <- Store.list(:quests),
        key <- @objective_keys,
        event = by_objective[Map.get(quest, key)],
        do: {row_id(quest), event}
  end

  defp giver_gates(quests) do
    event_units =
      for %{id: event} <- LiveEvents.definitions(),
          %{creature_id: creature} <- LiveEvents.event_spawn_defs(event),
          into: MapSet.new(),
          do: creature

    for quest_id <- Map.keys(quests),
        creature <- Relations.givers(quest_id),
        not MapSet.member?(event_units, creature),
        given = Relations.given_by(creature),
        Enum.all?(given, &is_map_key(quests, &1)),
        not Enum.all?(given, &asks_for_event?/1),
        into: %{} do
      events = given |> Enum.map(&quests[&1]) |> Enum.uniq()
      {creature, {:event_giver, events, Enum.uniq(given ++ Relations.received_by(creature))}}
    end
  end

  defp crowd_gates do
    for %{id: event} = e <- LiveEvents.definitions(),
        %{creature_ids: creatures, quest_ids: quests} <- e.crowd,
        creature <- creatures,
        into: %{},
        do: {creature, {:event_giver, [event], quests}}
  end

  # The public event a decoration's unlock asks to be running, or nil.
  defp unlocking_event(prerequisite_id) do
    Enum.find_value(conditions(prerequisite_id), fn
      {@public_event, @equal, public_event_id} -> public_event_id
      _ -> nil
    end)
  end

  defp asks_for_event?(quest_id) do
    case Info.get(quest_id) do
      {:ok, info} ->
        info
        |> Info.field(:prerequisiteId)
        |> conditions()
        |> Enum.any?(&(elem(&1, 0) in [@public_event, @public_event_objective]))

      _ ->
        false
    end
  end

  defp conditions(id) when is_integer(id) and id > 0 do
    case Store.get_prerequisite(id) do
      {:ok, row} ->
        for i <- 0..2,
            type = Map.get(row, :"prerequisiteTypeId#{i}", 0),
            type != 0,
            do:
              {type, Map.get(row, :"prerequisiteComparisonId#{i}", 0),
               Map.get(row, :"objectId#{i}", 0)}

      _ ->
        []
    end
  end

  defp conditions(_id), do: []

  defp row_id(row), do: Map.get(row, :id) || Map.get(row, :ID)
end
