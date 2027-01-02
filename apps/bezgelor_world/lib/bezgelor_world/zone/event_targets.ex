defmodule BezgelorWorld.Zone.EventTargets do
  @moduledoc """
  The units a public event's open objectives ask for, as the client is told them, so that it marks them on its minimap
  and zone map.

  An objective with the client table's flag 0x1000 (PublicEventTarget; 376 rows) has its units marked. Which units those
  are the client knows by itself only for the 29 rows with a reward pane group; of every other it has to be told that the
  unit belongs to the objective (ServerPublicEventUnitAdd; the client's check is 0x1405f5860). It forgets that with the
  unit, drops it for a unit it does not have, and shows it only while the objective is open.

  The rule: a member of the event is told of a unit when it has both the unit and the open objective, whichever comes
  later (`shown/3`, `opened/3`, `joined/3`, `registered/4`), and is told that the unit belongs to it no more when the
  objective closes (`closed/3`), the unit dies (`died/3`) or is used up for them (`used/4`). A unit that leaves their view
  needs nothing. Which units an objective asks for: `PublicEvent.target?/5`.

  Each function runs once, as its event happens, and nothing runs with the zone's tick. Membership alone does not make the client
  look at a unit again: the packet that opens or closes the objective does so for every unit, and for a single unit
  ServerUnitRefresh follows. None of these functions changes the zone's state.
  """

  alias BezgelorProtocol.{Connection, PacketWriter}

  alias BezgelorProtocol.Packets.World.{
    ServerPublicEventUnitAdd,
    ServerPublicEventUnitUpdate,
    ServerUnitRefresh
  }

  alias BezgelorWorld.{CreatureViewers, PublicEvent}
  alias BezgelorWorld.Zone.{Creatures, PublicEvents}

  # PublicEventOperationType
  @add_to_objective 2
  @remove_from_objective 3

  @doc "The client of player `guid` has just been sent the units `units`."
  @spec shown(map(), non_neg_integer(), [non_neg_integer()]) :: :ok
  def shown(state, guid, units) do
    with %{connection: connection} <- state.player_info[guid],
         [_ | _] = wanted <- wanted(state, guid) do
      for unit <- units,
          %{entity: %{creature_id: creature_id}} = c <- [state.zone_creatures.creatures[unit]],
          standing?(c) do
        groups = groups(creature_id)

        ids =
          for {event_id, e, id} <- wanted,
              PublicEvent.target?(e, id, unit, creature_id, groups),
              not used_up?(state, event_id, id, guid, c),
              do: id

        if ids != [], do: tell([connection], unit, ids)
      end
    end

    :ok
  end

  @doc "Objective `objective_id` opens (the packet that says so follows)."
  @spec opened(map(), non_neg_integer(), non_neg_integer()) :: :ok
  def opened(state, event_id, objective_id) do
    with %PublicEvent{} = e <- event(state, event_id),
         true <- objective_id in PublicEvent.open_targets(e) do
      for {unit, c} <- units(state, e, objective_id) do
        have =
          for {guid, conn} <- viewers(state, e, unit),
              not used_up?(state, event_id, objective_id, guid, c),
              do: conn

        send_all(have, add(unit, [objective_id]))
      end
    end

    :ok
  end

  @doc "Objective `objective_id` closes (the packet that says so follows)."
  @spec closed(map(), non_neg_integer(), non_neg_integer()) :: :ok
  def closed(state, event_id, objective_id) do
    with %PublicEvent{} = e <- event(state, event_id) do
      for {unit, _c} <- units(state, e, objective_id),
          do: state |> viewers(e, unit) |> connections() |> send_all(remove(unit, objective_id))
    end

    :ok
  end

  @doc "Player `guid` became a member and has the event's start, which names the units registered for an objective already."
  @spec joined(map(), non_neg_integer(), non_neg_integer()) :: :ok
  def joined(state, event_id, guid) do
    with %PublicEvent{} = e <- event(state, event_id),
         %{connection: connection} <- state.player_info[guid] do
      for id <- PublicEvent.open_targets(e),
          {unit, c} <- units(state, e, id),
          connection in CreatureViewers.viewers(unit),
          not used_up?(state, event_id, id, guid, c) do
        if match?(%{objective: ^id}, e.units[unit]),
          do: send_all([connection], refresh(unit)),
          else: tell([connection], unit, [id])
      end
    end

    :ok
  end

  @doc "Unit `unit` was registered for an objective, which told the members already (`PublicEvent.add_unit/4`)."
  @spec registered(map(), non_neg_integer(), non_neg_integer() | nil, non_neg_integer()) :: :ok
  def registered(state, event_id, objective_id, unit) do
    with %PublicEvent{} = e <- event(state, event_id),
         true <- objective_id in PublicEvent.open_targets(e) do
      state |> viewers(e, unit) |> connections() |> send_all(refresh(unit))
    end

    :ok
  end

  @doc "Unit `unit` counted for the objectives `ids` and does not again, for player `who` or for everybody (`:group`)."
  @spec used(map(), non_neg_integer() | :group, non_neg_integer(), [term()]) :: :ok
  def used(_state, _who, _unit, []), do: :ok

  def used(state, who, unit, ids) do
    for {_event_id, e} <- PublicEvents.get(state).events,
        [_ | _] = open <- [Enum.filter(PublicEvent.open_targets(e), &(&1 in ids))] do
      have =
        for {guid, connection} <- viewers(state, e, unit), who in [:group, guid], do: connection

      take(have, unit, open)
    end

    :ok
  end

  @doc "Unit `unit` died: its corpse is no target."
  @spec died(map(), non_neg_integer(), non_neg_integer() | nil) :: :ok
  def died(state, unit, creature_id) do
    for {_event_id, e} <- PublicEvents.get(state).events,
        [_ | _] = open <- [PublicEvent.open_targets(e)] do
      groups = groups(creature_id)

      case Enum.filter(open, &PublicEvent.target?(e, &1, unit, creature_id, groups)) do
        [] -> :ok
        ids -> state |> viewers(e, unit) |> connections() |> take(unit, ids)
      end
    end

    :ok
  end

  # -- which units ------------------------------------------------------------------------

  defp event(state, event_id), do: PublicEvents.get(state).events[event_id]

  # The open objectives with marked units of the events the player is a member of.
  defp wanted(state, guid) do
    for {event_id, e} <- PublicEvents.get(state).events,
        PublicEvent.member?(e, guid),
        id <- PublicEvent.open_targets(e),
        do: {event_id, e, id}
  end

  # The living units in the zone that the objective asks for. Each kind of creature is looked at once, not each unit.
  defp units(_state, %PublicEvent{members: members}, _id) when map_size(members) == 0, do: []

  defp units(state, e, id) do
    of_its_creatures =
      for {creature_id, units} <- Creatures.units_by_creature(state.zone_creatures),
          PublicEvent.target_creature?(e, id, creature_id, groups(creature_id)),
          {unit, _} <- units,
          do: unit

    registered =
      for {unit, %{creature_id: creature_id}} <- PublicEvent.units(e),
          PublicEvent.target?(e, id, unit, creature_id, groups(creature_id)),
          do: unit

    for unit <- Enum.uniq(of_its_creatures ++ registered),
        %{} = c <- [state.zone_creatures.creatures[unit]],
        standing?(c),
        do: {unit, c}
  end

  defp groups(creature_id) when is_integer(creature_id),
    do: PublicEvents.target_groups(creature_id)

  defp groups(_none), do: []

  defp standing?(c),
    do: not Map.get(c, :despawned, false) and Map.get(Map.get(c, :ai) || %{}, :state) != :dead

  # Has the unit counted for the objective already, for the player or for the whole group? What a player's use counted
  # for is in the zone's `event_units` until the unit's next life; what a script said is spent, in the event's record.
  defp used_up?(state, event_id, id, guid, %{entity: %{guid: unit, creature_id: creature_id}} = c) do
    spent = Map.get(PublicEvents.get(state).meta[event_id] || %{}, :spent, MapSet.new())

    MapSet.member?(spent, {id, unit}) or
      id in counted(state, guid, Creatures.unit_ref(c, creature_id))
  end

  defp counted(state, guid, {key, _period}) do
    records = Map.get(state, :event_units) || %{}
    now = System.monotonic_time(:millisecond)

    for who <- [guid, :group],
        {objective, ^key, expires_at} <- Map.get(records, who, []),
        expires_at > now,
        do: objective
  end

  defp counted(_state, _guid, nil), do: []

  # The members whose client has the unit.
  defp viewers(state, e, unit) do
    case CreatureViewers.viewers(unit) do
      [] ->
        []

      have ->
        for {guid, _} <- e.members,
            %{connection: connection} <- [state.player_info[guid]],
            connection in have,
            do: {guid, connection}
    end
  end

  defp connections(viewers), do: Enum.map(viewers, &elem(&1, 1))

  # -- packets ------------------------------------------------------------------------------

  defp tell(connections, unit, ids) do
    send_all(connections, add(unit, ids))
    send_all(connections, refresh(unit))
  end

  defp take(connections, unit, ids) do
    for id <- ids, do: send_all(connections, remove(unit, id))
    send_all(connections, refresh(unit))
  end

  defp add(unit, ids),
    do: %ServerPublicEventUnitAdd{
      unit_id: unit,
      operations: for(id <- ids, do: {id, @add_to_objective})
    }

  defp remove(unit, id),
    do: %ServerPublicEventUnitUpdate{
      unit_id: unit,
      object_id: id,
      operation: @remove_from_objective
    }

  defp refresh(unit), do: %ServerUnitRefresh{unit_id: unit}

  # (encoded once for all of them)
  defp send_all([], _packet), do: :ok

  defp send_all(connections, %module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    data = PacketWriter.to_binary(writer)
    Enum.each(connections, &Connection.send_packet(&1, module.opcode(), data))
  end
end
