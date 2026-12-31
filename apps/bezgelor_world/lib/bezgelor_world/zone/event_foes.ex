defmodule BezgelorWorld.Zone.EventFoes do
  @moduledoc """
  A public event's foes: units a kill objective of the event asks for and nobody can fight.

  "I, Captain" (event 293 of Crimelords of Whitevale) ends with "Kill Captain Onghr" (objective 1371). Creature2 23832 is
  Friendly To All (219), so a player's hit took nothing from him and the adventure stood still there. He is meant to be a
  friend first: a recording of 2014-06-25 has him with a green name through his speech, and with a red one as the fight begins;
  Cap'n Barugh of the finale (faction 656) likewise. So the peace of these rows is kept until the event wants the unit dead.

  The rule (designed, docs/design/designed-values.md, "Public events"): when a kill objective of an event opens (`opened/3`), each
  living unit in the zone whose kill the event's definition credits to it (`credit`, `PublicEvent.wanted_kills/1`) and that can
  be turned changes to the side of the event (`side/2`). So does one that is placed, or comes back, while the
  objective is open (`placed/2`; `Zone.ScriptHooks`, `Zone.Instance`): an adventure's step opens its objectives before its units
  arrive.

    * The turn is a quest foe's (`Zone.QuestFoes.change_side/3`): everybody in the zone sees it, whoever comes later sees the unit
      as turned, and it takes its own faction back at a respawn after the objective is done. It starts no fight: how the unit
      moves, whom it attacks and what it casts is what its row and its script make of a hostile unit.
    * Only a unit nobody can fight turns, Exile or Dominion. One side's own (a Dominion NPC of a battle for a village) is the
      other side's foe as it is. Nor does a unit `Quest.Foes.turn?/2` leaves alone turn: a service NPC, a defender to protect,
      a captive or an object the player frees or uses. Nor one whose own rows hate the side it would join, the players' helper:
      the Freebot Basher 19778 of "Clunk's Scrap-O-Teria" (event 40) is of faction 1060, "Malgrave Adventure - Scientist 5
      Defenses", which hates the Dreg of the event, though our definition of it credits its kill.
    * `side/2`: the faction most of the event's own units fight the players with, so that nobody's crew turns on them: Onghr
      and Barugh stand among Redmoon Marauders (390), Tragg's leaders among Darkspur (709). An event with no such units turns
      its foes to `Quest.Foes.turned_faction/0`.
  """

  alias BezgelorData.{Instances, Store}
  alias BezgelorWorld.{Faction, PublicEvent}
  alias BezgelorWorld.Quest.Foes
  alias BezgelorWorld.Zone.{Creatures, PublicEvents, QuestFoes}

  # An Exile and a Dominion player, neither with a reputation of their own.
  @players for faction <- [167, 166], do: %{type: :player, faction: faction, reputation: %{}}

  # Faction2 "Friendly To All".
  @friendly_to_all 219

  @doc "Objective `objective_id` of event `event_id` opened: the units it wants dead that nobody can fight turn."
  @spec opened(map(), non_neg_integer(), non_neg_integer()) :: map()
  def opened(state, event_id, objective_id) do
    event = PublicEvents.get(state).events[event_id]
    wanted = Map.get(PublicEvent.wanted_kills(event), objective_id, [])

    foes =
      for c <- Creatures.list(state.zone_creatures),
          c.entity.creature_id in wanted and turns?(c),
          do: c

    turn(state, foes, event)
  end

  @doc "Unit `guid` was placed or came back: it turns if an open objective of a running event wants it dead."
  @spec placed(map(), non_neg_integer()) :: map()
  def placed(state, guid) do
    with events when map_size(events) > 0 <- PublicEvents.get(state).events,
         %{entity: %{creature_id: id}} = c <- state.zone_creatures.creatures[guid],
         %PublicEvent{} = event <- Enum.find(Map.values(events), &wants?(&1, id)),
         true <- turns?(c) do
      turn(state, [c], event)
    else
      _ -> state
    end
  end

  defp wants?(event, id),
    do: event |> PublicEvent.wanted_kills() |> Enum.any?(fn {_, ids} -> id in ids end)

  defp turns?(c),
    do: QuestFoes.turnable?(c) and Enum.all?(@players, &Foes.turn?(&1, QuestFoes.faction_view(c)))

  defp turn(state, [], _event), do: state

  defp turn(state, foes, event) do
    side = side(state.zone_id, event)

    for c <- foes,
        Faction.client_disposition(QuestFoes.faction_view(c).faction, side) != :hostile,
        reduce: state,
        do: (state -> QuestFoes.change_side(state, c.entity.guid, side))
  end

  @doc """
  The faction the foes of `event` turn to: the one most of the event's own units fight every player with. Its own units are those
  its definition credits a kill of and, in an adventure, those the instance's document places for it
  (`Instances.event_spawns/2`).
  """
  @spec side(non_neg_integer(), PublicEvent.t()) :: non_neg_integer()
  def side(world_id, event) do
    credited =
      for {_, %{kill: ids}} <- Map.get(event.definition, :credit) || %{}, id <- ids, do: {id, nil}

    placed =
      for s <- Instances.event_spawns(Instances.for_world(world_id), event.id),
          do: {s.creature_id, s.faction1}

    units =
      for {id, faction} <- credited ++ placed,
          do: %{type: :creature, creature_id: id, faction: faction || row_faction(id)}

    units
    |> Enum.filter(fn unit -> Enum.all?(@players, &Faction.units_hostile?(&1, unit)) end)
    |> Enum.frequencies_by(& &1.faction)
    |> Enum.min_by(fn {faction, n} -> {-n, faction} end, fn -> {Foes.turned_faction(), 0} end)
    |> elem(0)
  end

  # The faction a creature placed without one of its own has (`ServerEntityCreate.creature_factions/1`).
  defp row_faction(id) do
    case Store.get_creature_full(id) do
      {:ok, %{factionId: faction}} when faction > 0 -> faction
      _ -> @friendly_to_all
    end
  end
end
