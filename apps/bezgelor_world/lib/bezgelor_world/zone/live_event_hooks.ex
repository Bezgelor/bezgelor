defmodule BezgelorWorld.Zone.LiveEventHooks do
  @moduledoc """
  The units of live events in a zone (`BezgelorWorld.LiveEvents`): `sync/1` puts up the units of
  the events that are on and takes down those of events that are not. Open worlds only; an event's
  own instanced world spawns from its instance data and is closed while the event is off.

  The units of an event that is off which take in a quest (`hand_in_defs/1`) stay, so a quest finished
  in time can be handed in after the event's end. The zone's `:event_hand_ins` names them, and only a
  player with such a quest finished and not handed in sees or reaches them
  (`BezgelorWorld.Zone.VisibilityGates.hand_in_hidden/2`).

  The world's own units on the ground of a plug (`world_units` of its row, `BezgelorWorld.LiveEvents.Plugs`) stand at
  their place on it while the plug is there, and at their own before and after.

  A unit that takes in a quest comes back when it is killed (`@return_ms`), with the event on or off:
  some can be attacked by the other faction, and without them the quest has no hand-in. One that lies
  dead as the event ends is the same unit and comes back too.
  """

  require Logger

  alias BezgelorWorld.LiveEvents
  alias BezgelorWorld.LiveEvents.Plugs
  alias BezgelorWorld.Quest.Relations
  alias BezgelorWorld.Zone.{Creatures, PublicEvents, ScriptHooks}

  # Our value, the respawn time of most units of the live events (docs/design/designed-values.md).
  @return_ms 30_000

  @doc """
  The zone as the events want it now, and the guids of the units put up or moved.
  At startup `ScriptHooks.zone_loaded/2` loads all creature scripts together. A running
  zone passes its effect handler so only the units that come and go change scripts.
  """
  @spec sync(map(), function() | nil) :: {map(), [non_neg_integer()]}
  def sync(state, effect \\ nil) do
    # The holiday can switch again before the next activity tick, even during this
    # notification. End runs and replace their units from one reading of the calendar.
    active = LiveEvents.active()
    state = if effect, do: PublicEvents.live_events_changed(state, active, effect), else: state
    sync_creatures(state, active, effect)
  end

  defp sync_creatures(%{instance_id: 1} = state, active, effect) do
    hand_ins = hand_in_defs(state.zone_id, active)

    wanted =
      Map.new(
        LiveEvents.spawn_defs(state.zone_id, active) ++ hand_ins,
        &{&1.live_event, returning(&1)}
      )

    standing =
      for {guid, %{spawn_def: %{live_event: key} = spawn_def}} <- state.zone_creatures.creatures,
          into: %{},
          do: {key, {guid, spawn_def.position}}

    # The same unit stays, through the event's end and its return, unless it is wanted elsewhere now.
    staying =
      for {key, {_guid, position}} <- standing,
          match?(%{position: ^position}, wanted[key]),
          into: MapSet.new(),
          do: key

    state =
      for {key, {guid, _position}} <- standing,
          not MapSet.member?(staying, key),
          reduce: state do
        state ->
          state = if effect, do: ScriptHooks.detach_creature(state, guid, effect), else: state
          %{state | zone_creatures: Creatures.remove(state.zone_creatures, guid)}
      end

    {creatures, added} =
      for {key, spawn_def} <- Enum.sort(wanted),
          not MapSet.member?(staying, key),
          reduce: {state.zone_creatures, []} do
        {cs, added} ->
          case Creatures.spawn_dynamic(cs, spawn_def) do
            {{:ok, guid}, cs} ->
              {cs, [guid | added]}

            {{:error, reason}, cs} ->
              Logger.warning(
                "[LiveEvent] #{inspect(key)}: creature #{spawn_def.creature_id} not spawned: #{inspect(reason)}"
              )

              {cs, added}
          end
      end

    state =
      state
      |> Map.put(:zone_creatures, creatures)
      |> Map.put(:event_hand_ins, units_of(creatures, hand_ins))

    added = Enum.reverse(added)
    state = if effect, do: ScriptHooks.attach_creatures(state, added, effect), else: state
    {state, moved} = stand_world_units(state, active)
    {state, added ++ moved}
  end

  defp sync_creatures(state, _active, _effect), do: {state, []}

  # The same unit stays, with its id: the zone's indexes, its scripts and the players' quests go on knowing it.
  defp stand_world_units(state, active) do
    units = state.zone_id |> LiveEvents.world_units(active) |> Enum.group_by(& &1.creature_id)

    moving =
      for {guid, %{spawn_def: %{creature_id: id, position: _} = spawn_def}} <-
            state.zone_creatures.creatures,
          not is_map_key(spawn_def, :live_event),
          is_map_key(units, id) or is_map_key(spawn_def, :own_place),
          stands = Plugs.stand(spawn_def, Map.get(units, id, [])),
          stands != spawn_def,
          do: {guid, stands}

    creatures =
      Enum.reduce(moving, state.zone_creatures, fn {guid, spawn_def}, creatures ->
        Creatures.stand_anew(creatures, guid, spawn_def)
      end)

    {%{state | zone_creatures: creatures}, for({guid, _} <- moving, do: guid)}
  end

  @doc """
  The spawn definitions of the events that are off in `world_id` whose creature takes in a quest
  (Creature2 `questIdReceive`), whichever event the quest belongs to: Papa Phineas is a Winterfest
  unit and takes in the SuperMall's quest.
  """
  @spec hand_in_defs(non_neg_integer()) :: [map()]
  def hand_in_defs(world_id), do: hand_in_defs(world_id, LiveEvents.active())

  defp hand_in_defs(world_id, active) do
    for %{id: id} <- LiveEvents.definitions(),
        id not in active,
        %{world_id: ^world_id} = spawn_def <- LiveEvents.event_spawn_defs(id),
        Relations.received_by(spawn_def.creature_id) != [],
        do: spawn_def
  end

  # A respawn time of its own stays; 0 is a unit that is gone for good once killed.
  defp returning(%{creature_id: creature_id} = spawn_def) do
    if Map.get(spawn_def, :respawn_time_ms, 0) == 0 and Relations.received_by(creature_id) != [],
      do: Map.put(spawn_def, :respawn_time_ms, @return_ms),
      else: spawn_def
  end

  # `%{unit id => the quests it takes in}` for the units that stand by `spawn_defs`.
  defp units_of(%{creatures: creatures}, spawn_defs) do
    keys = MapSet.new(spawn_defs, & &1.live_event)

    for {guid, %{spawn_def: %{live_event: key, creature_id: creature_id}}} <- creatures,
        MapSet.member?(keys, key),
        into: %{},
        do: {guid, Relations.received_by(creature_id)}
  end
end
