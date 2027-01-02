defmodule BezgelorWorld.Zone.ScriptHooks do
  @moduledoc """
  Runs zone scripts (`BezgelorWorld.Script`) inside a zone instance: loads the
  scripts bound to the zone, its creatures, quests, spells and public events;
  turns zone events into hooks; and carries out the actions the hooks return
  (`BezgelorWorld.Script.Actions`).

  The zone calls one function per event, each taking the zone state and an
  `effect` function and returning the new zone state:

    * `zone_loaded/2` (after the static spawns), `reloaded/2`
    * `player_entered/4`, `player_logout/3`, `player_removed/3`,
      `player_died/3`, `player_woke/3`, `zone_entered/4`
    * `creatures_ticked/4` (combat transitions, range checks, `update`)
    * `creature_damaged/6` (enter combat, `on_damaged`, health phases, death)
    * `quests_changed/5`, `spell_cast/5`
    * `timer/6` (a script timer fired), `cinematic_state/4` (ClientCinematicState)
    * `call/3` (the portal and tests: list, errors, actions, state, trigger)

  Actions that need the zone's own machinery come back through `effect`
  (applied at once, in order): `{:creature_cast, guid, request}`,
  `{:player_cast, guid, request}`, `{:introduce_creature, guid}`,
  `{:quest_advance, player, objective_id, amount}`, `{:quest_objective,
  player, type, data, amount}`, `{:damage, target, amount, source}`,
  `{:award, player, achievement_id}`, `{:objective_teleport, player, objective_id}`.
  Everything else (creature state, packets, timers, cinematics, public event
  records) is done here.

  Logging is tagged `[Script]`; telemetry is `[:bezgelor, :script, ...]`.
  """

  require Logger

  alias BezgelorCore.{AI, Entity}
  alias BezgelorProtocol.{Connection, CreatureView, PacketWriter, ShownHealth}
  alias BezgelorProtocol.Packets.World
  alias BezgelorProtocol.Packets.World.Chat.ServerChat
  alias BezgelorWorld.{Cinematic, CreatureViewers}
  alias BezgelorWorld.Script.{Actions, Context}
  alias BezgelorWorld.Zone.{CreatureCombat, Creatures, Instance, Platforms, QuestFoes, Scripts}
  alias BezgelorWorld.Zone.EventFoes
  alias BezgelorWorld.Zone.PlayerChallenges

  @max_depth 8
  # NF WorldEntity.NpcSay / NpcYell ranges; ChatChannelType NPCSay, NPCYell, NPCWhisper
  @say_range 155.0
  @yell_range 310.0
  @npc_say 20
  @npc_yell 21
  @npc_whisper 22
  # Stat InterruptArmour; StandState State0 (closed) / State1 (open)
  @stat_interrupt_armor 21
  @stat_stand_state 12
  # Property BaseHealth; the damage-dealt multipliers DamageCalculator reads (140 + damageType: Physical 1, Tech 2, Magic 3)
  @property_base_health 7
  @property_interrupt_armor_threshold 44
  @damage_dealt_properties [141, 142, 143]
  # What a boss's helper unit takes from the boss (inherit_offense/5): the primary stats,
  # Assault and Support Rating and the damage-dealt multipliers.
  @offensive_properties [0, 1, 2, 3, 4, 35, 36, 141, 142, 143]
  @door_closed 3
  @door_open 4
  # ClientCinematicState: Ended
  @cinematic_ended 3
  # A cinematic the client never reported finished is over this long after its end.
  @cinematic_grace_ms 15_000
  @visible_range 200.0
  # CurrencyType 1: Credits.
  @credits 1

  @type effect :: (map(), tuple() -> map())

  # -- state ---------------------------------------------------------------------------

  @doc "The zone's script runtime (`BezgelorWorld.Zone.Scripts`)."
  def scripts(state), do: Map.get(state, :scripts) || Scripts.new()

  defp put(state, %Scripts{} = s), do: Map.put(state, :scripts, s)

  # -- zone lifecycle ------------------------------------------------------------------

  @doc """
  The zone's static spawns are loaded: load its map scripts, its quest, spell
  and player scripts, and the scripts of creatures with bound Creature2 ids.
  `zone_data[:scripts]` (a list of `{type, ids, module, args}`) replaces the
  registry's bindings (tests).
  """
  def zone_loaded(state, effect) do
    override = get_in(state, [:zone_data, :scripts])
    state = put(state, Scripts.new(override))
    s = scripts(state)

    state =
      Enum.reduce(Scripts.bindings(s, :map, state.zone_id), state, fn {module, args}, state ->
        load(state, map_key(module, args), :map, module, args, nil, effect)
      end)

    state = load_global(state, :player, [:all], effect)
    state = load_global(state, :quest, scripts(state) |> Scripts.bound_ids(:quest), effect)
    state = load_global(state, :spell, scripts(state) |> Scripts.bound_ids(:spell), effect)

    creature_ids = Scripts.bound_ids(scripts(state), :creature)

    state =
      if MapSet.size(creature_ids) == 0 do
        state
      else
        state.zone_creatures
        |> Creatures.list()
        |> Enum.filter(&MapSet.member?(creature_ids, &1.entity.creature_id))
        |> Enum.reduce(state, fn c, state ->
          attach_creature(state, c.entity.guid, c.entity.creature_id, effect)
        end)
      end

    count = map_size(scripts(state).instances)

    if count > 0,
      do:
        Logger.info(
          "[Script] Zone #{state.zone_id}/#{state.instance_id}: #{count} scripts loaded",
          zone_id: state.zone_id
        )

    state
  end

  # A map script's key: its module, and its args' slug when one module is bound
  # several times to a world (the world bosses of one continent).
  defp map_key(module, %{slug: slug}), do: {:map, module, slug}
  defp map_key(module, _args), do: {:map, module, nil}

  defp load_global(state, type, ids, effect) do
    Enum.reduce(ids, state, fn id, state ->
      Enum.reduce(Scripts.bindings(scripts(state), type, id), state, fn {module, args}, state ->
        key = if type == :player, do: {:player, module}, else: {type, id, module}
        load(state, key, type, module, args, if(type == :player, do: nil, else: id), effect)
      end)
    end)
  end

  @doc """
  Scripts were reloaded (`BezgelorWorld.Script.Registry.reload/0`): map
  scripts newly bound to this world load, unbound ones unload, specs are
  refreshed, scripts of creatures with newly bound ids attach, and every
  disabled instance is enabled again.
  """
  def reloaded(state, effect) do
    s = scripts(state)
    bindings = Scripts.bindings(s, :map, state.zone_id)
    bound = MapSet.new(bindings, fn {m, args} -> map_key(m, args) end)
    loaded = Scripts.keys(s, :map)

    state =
      Enum.reduce(Enum.reject(loaded, &MapSet.member?(bound, &1)), state, &unload(&2, &1, effect))

    state =
      Enum.reduce(bindings, state, fn {module, args}, state ->
        key = map_key(module, args)

        if key in loaded,
          do: put(state, Scripts.update(scripts(state), key, &%{&1 | args: args})),
          else: load(state, key, :map, module, args, nil, effect)
      end)

    # Data-driven creature specs may have changed.
    state =
      put(
        state,
        Enum.reduce(Map.keys(scripts(state).instances), scripts(state), fn
          {:creature, guid, module} = key, s ->
            with %{entity: %{creature_id: cid}} <- state.zone_creatures.creatures[guid],
                 {^module, args} <-
                   Enum.find(Scripts.bindings(s, :creature, cid), &(elem(&1, 0) == module)) do
              Scripts.update(s, key, &%{&1 | args: for_run(args, state)})
            else
              _ -> s
            end

          _, s ->
            s
        end)
      )

    creature_ids = Scripts.bound_ids(scripts(state), :creature)

    state =
      state.zone_creatures
      |> Creatures.list()
      |> Enum.filter(
        &(MapSet.member?(creature_ids, &1.entity.creature_id) and
            Scripts.creature_keys(scripts(state), &1.entity.guid) == [])
      )
      |> Enum.reduce(state, fn c, state ->
        attach_creature(state, c.entity.guid, c.entity.creature_id, effect)
      end)

    put(state, Scripts.enable_all(scripts(state)))
  end

  # -- players -----------------------------------------------------------------------

  @doc "A player entered the zone (`login?`: not a teleport): map on_add_to_map, player on_login."
  def player_entered(state, guid, login?, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:map, :on_add_to_map, [player], effect)
        |> fire_type(:public_event, :on_add_to_map, [player], effect)
        |> then(&if(login?, do: fire_type(&1, :player, :on_login, [player], effect), else: &1))
    end
  end

  @doc "A player logged out or its connection dropped (not a teleport): player on_logout."
  def player_logout(state, guid, effect) do
    case player_view(state, guid) do
      nil -> state
      player -> fire_type(state, :player, :on_logout, [player], effect)
    end
  end

  @doc "A player is leaving the zone (any reason): map on_remove_from_map; its cinematic queue goes."
  def player_removed(state, guid, transition, effect) do
    s = scripts(state)
    state = put(state, %{s | cinematics: Map.delete(s.cinematics, guid)})

    case player_view(state, guid) do
      nil ->
        state

      player ->
        state |> removed(player, transition, effect) |> forget_in_range(guid)
    end
  end

  @doc """
  A player whose reload of the instance the scripts were told of (`player_removed/4`) is not coming back: a logout for
  them after all. `player` is the view of them as they left (`player_view/2`).
  """
  @spec player_gone(map(), map(), function()) :: map()
  def player_gone(state, player, effect), do: removed(state, player, :logout, effect)

  defp removed(state, player, transition, effect) do
    player =
      Map.merge(player, %{
        same_instance?: transition == :reload,
        logout?: transition == :logout
      })

    state
    |> fire_type(:map, :on_remove_from_map, [player], effect)
    |> fire_type(:public_event, :on_remove_from_map, [player], effect)
  end

  @doc """
  Load a script instance on demand under `key` (a path holdout:
  `{:path_holdout, mission_id}`), as a map-type instance so it sees the map
  hooks (unit deaths, players leaving); `owner` is a unit guid or nil.
  """
  def start(state, key, module, args, owner, effect),
    do: load(state, key, :map, module, args, owner, effect)

  @doc "Unload an on-demand instance (no-op when it isn't loaded)."
  def stop(state, key, effect), do: unload(state, key, effect)

  @doc "Is an instance loaded under `key`?"
  def running?(state, key), do: Scripts.get(scripts(state), key) != nil

  @doc "The state of the instance `key`, or nil when none is loaded."
  def run_state(state, key), do: with(%{state: s} <- Scripts.get(scripts(state), key), do: s)

  @doc "Fire a hook on one instance (on-demand scripts: `on_signal`)."
  def signal(state, key, name, data, effect),
    do: fire(state, key, :on_signal, [name, data], effect)

  @doc "Fire `on_signal` on the zone's map scripts."
  def signal_maps(state, name, data, effect), do: fire_type(state, :map, :on_signal, [name, data], effect)

  @doc "Fire `on_signal` on the scripts of creature `guid`."
  def signal_unit(state, guid, name, data, effect),
    do: Enum.reduce(Scripts.creature_keys(scripts(state), guid), state, &signal(&2, &1, name, data, effect))

  @doc """
  A player died: player on_death, map on_unit_death, and the scripts of the zone's running public
  events `on_death(player, killer, ctx)` (a station's shopper drops its load).
  """
  def player_died(state, guid, killer, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:player, :on_death, [player, killer], effect)
        |> fire_type(:map, :on_unit_death, [player, killer], effect)
        |> fire_event_scripts_all(:on_death, [player, killer], effect)
    end
  end

  # Every running public event's scripts of the zone; `invoke/5` skips a hook a script does not
  # define.
  defp fire_event_scripts_all(state, hook, args, effect) do
    for {:public_event, _, _} = key <- Map.keys(scripts(state).instances), reduce: state do
      state -> fire(state, key, hook, args, effect)
    end
  end

  @doc """
  A battleground's state changed (`:initialized`, `:preparation`, `:in_progress`,
  `:finished`, or `:time_expired` when the clock ran out): the map scripts'
  `on_pvp_match_state/2` (NF `IContentPvpMapScript.OnPvpMatchState`).
  """
  def pvp_state(state, new_state, effect),
    do: fire_type(state, :map, :on_pvp_match_state, [new_state], effect)

  @doc "The match is over (`winner` 0, 1 or `:draw`): `on_pvp_match_finish/3` (NF `OnPvpMatchFinish`)."
  def pvp_finish(state, winner, reason, effect),
    do: fire_type(state, :map, :on_pvp_match_finish, [winner, reason], effect)

  @doc "A dead player is alive again: the map scripts' on_wake."
  def player_woke(state, guid, effect) do
    case player_view(state, guid) do
      nil -> state
      player -> fire_type(state, :map, :on_wake, [player], effect)
    end
  end

  @doc "ClientZoneChange: map and player on_enter_zone (NF IWorldEntityScript.OnEnterZone)."
  def zone_entered(state, guid, world_zone_id, effect) do
    case player_view(state, guid) do
      nil ->
        state

      player ->
        state
        |> fire_type(:map, :on_enter_zone, [player, world_zone_id], effect)
        |> fire_type(:player, :on_enter_zone, [player, world_zone_id], effect)
    end
  end

  # -- creatures ---------------------------------------------------------------------

  @doc """
  After the creature tick: combat transitions of scripted creatures
  (`on_enter_combat`, `on_threat_add/remove`, `on_evade`, `on_reset`), range
  checks (`on_enter_range` / `on_exit_range`) and `update`.
  """
  def creatures_ticked(state, elapsed_ms, now, effect) do
    s = scripts(state)

    state =
      if map_size(s.creature_keys) == 0,
        do: state,
        else: Enum.reduce(Map.keys(s.creature_keys), state, &sync_creature(&2, &1, now, effect))

    Enum.reduce(Map.values(scripts(state).instances), state, fn
      %{update?: true, disabled: false, key: key}, state ->
        fire(state, key, :update, [elapsed_ms], effect)

      _, state ->
        state
    end)
  end

  # Fire the combat transitions of creature `guid` since we last looked, and
  # its range checks.
  defp sync_creature(state, guid, now, effect) do
    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    creature = state.zone_creatures.creatures[guid]

    case {keys, creature} do
      {[], _} ->
        state

      {_, nil} ->
        state

      {keys, %{ai: ai} = creature} ->
        # A creature whose state and threat are what we recorded has no transition to fire and
        # nothing to record: skip the rest without building its threat set. Exact, see `unchanged?/2`.
        state =
          if unchanged?(Map.get(s.seen, guid), ai),
            do: state,
            else: transitions(state, s, guid, keys, creature, ai, effect)

        range_check(state, guid, keys, now, effect)
    end
  end

  # True when the creature's AI state and the keys of its threat table equal the recorded `{state, threat}`.
  # Then the transition code below would fire nothing (every hook it fires needs the state or the threat to
  # differ from the record: enter combat needs `old_state not :combat` and `state :combat`, evade and reset need
  # `old_state :combat` or `:evade` and a different state, threat add/remove need a changed threat set) and would
  # write the same `{state, threat}` back. No record (nil) is not unchanged: the first look writes it.
  defp unchanged?({old_state, old_threat}, %{state: old_state, threat_table: table}) do
    table = table || %{}

    map_size(table) == MapSet.size(old_threat) and
      Enum.all?(table, fn {guid, _} -> MapSet.member?(old_threat, guid) end)
  end

  defp unchanged?(_seen, _ai), do: false

  defp transitions(state, s, guid, keys, creature, ai, effect) do
    threat = MapSet.new(Map.keys(ai.threat_table || %{}))
    {old_state, old_threat} = Map.get(s.seen, guid, {:idle, MapSet.new()})
    state = put(state, %{s | seen: Map.put(s.seen, guid, {ai.state, threat})})

    hooks =
      cond do
        old_state not in [:combat, :dead] and ai.state == :combat ->
          target = ai.target_guid || threat |> MapSet.to_list() |> List.first()
          [{:on_enter_combat, [target]}]

        old_state == :combat and ai.state == :evade ->
          [{:on_evade, []}]

        # Evaded and already home within one tick (it lost combat where it started).
        old_state == :combat and ai.state not in [:combat, :evade, :dead] ->
          [{:on_evade, []}, {:on_reset, []}]

        old_state == :evade and ai.state not in [:evade, :combat, :dead] ->
          [{:on_reset, []}]

        true ->
          []
      end

    threat_hooks =
      if ai.state == :combat and old_state == :combat do
        for(g <- MapSet.difference(threat, old_threat), do: {:on_threat_add, [g]}) ++
          for g <- MapSet.difference(old_threat, threat), do: {:on_threat_remove, [g]}
      else
        []
      end

    state =
      Enum.reduce(hooks ++ threat_hooks, state, fn {hook, args}, state ->
        Enum.reduce(keys, state, &fire(&2, &1, hook, args, effect))
      end)

    # (the map hears of a reset too: an instance's script takes the boss away and opens its fight again)
    if Enum.any?(hooks, &match?({:on_evade, _}, &1)),
      do: fire_type(state, :map, :on_unit_evade, [Context.creature_view(creature)], effect),
      else: state
  end

  defp range_check(state, guid, keys, now, effect) do
    Enum.reduce(keys, state, fn key, state ->
      case Scripts.get(scripts(state), key) do
        %{range: range, in_range: was} = instance when is_number(range) ->
          creature = state.zone_creatures.creatures[guid]
          height = Map.get(instance, :range_height, 0.0)
          players = in_question(state, instance)

          # No one was in range and no one can be now: the full check below would store an empty set
          # (already stored) and fire nothing. Exact, see `nobody_near?/4`.
          if creature != nil and MapSet.size(was) == 0 and
               (map_size(players) == 0 or
                  nobody_near?(
                    state,
                    players,
                    raised(CreatureCombat.current_position(creature, now), height),
                    range
                  )) do
            state
          else
            range_check_full(state, guid, key, players, {range, height}, was, now, effect)
          end

        _ ->
          state
      end
    end)
  end

  # The players a script's range is for: everyone, or those who run one of its challenges (`challenges:`).
  defp in_question(state, %{challenges: [_ | _] = ids}), do: PlayerChallenges.runners(state, ids)
  defp in_question(state, _instance), do: state.player_info

  # True only when none of `players` can be within `range` of `position`: a player is rejected when one axis of
  # its offset exceeds `range` by more than 1e-9 relative plus 1e-9 absolute (the distance is the root of the
  # sum of squares, so it is at least that axis offset less a rounding error of about 1e-15 relative: far
  # inside the margin, hence the exact test `distance <= range` is false too). Anything that is not a plain
  # player with a coordinate triple is not rejected, and the caller then runs the full check. Dead players are
  # not skipped here (the full check ignores them) so the bound stays a pure subset test.
  defp nobody_near?(state, players, {x, y, z}, range)
       when is_number(x) and is_number(y) and is_number(z) do
    bound = range * (1.0 + 1.0e-9) + 1.0e-9

    Enum.all?(players, fn
      {pg, %{}} ->
        case state.entities[pg] do
          %Entity{position: {px, py, pz}}
          when is_number(px) and is_number(py) and is_number(pz) ->
            abs(px - x) > bound or abs(py - y) > bound or abs(pz - z) > bound

          %Entity{} ->
            false

          # (not an entity: the full check skips it too)
          _ ->
            true
        end

      _ ->
        true
    end)
  end

  defp nobody_near?(_state, _players, _position, _range), do: false

  defp range_check_full(state, guid, key, players, {range, height}, was, now, effect) do
    with %{entity: _} = c <- Creatures.get(state.zone_creatures, guid, now) do
      position = raised(c.entity.position, height)

      now_in =
        for {pg, %{}} <- players,
            %Entity{position: pp, health: h} <- [state.entities[pg]],
            (h || 0) > 0,
            Context.distance(pp, position) <= range,
            into: MapSet.new(),
            do: pg

      state = put(state, Scripts.update(scripts(state), key, &%{&1 | in_range: now_in}))

      state =
        Enum.reduce(MapSet.difference(now_in, was), state, fn pg, state ->
          fire(state, key, :on_enter_range, [player_view(state, pg)], effect)
        end)

      Enum.reduce(MapSet.difference(was, now_in), state, fn pg, state ->
        case player_view(state, pg) do
          nil -> state
          p -> fire(state, key, :on_exit_range, [p], effect)
        end
      end)
    else
      _ -> state
    end
  end

  # The centre of a script's range: `height` m above the unit's position (`range_height:`).
  defp raised(position, height) when height == 0.0, do: position
  defp raised({x, y, z}, height) when is_number(y), do: {x, y + height, z}
  defp raised(position, _height), do: position

  @doc """
  Player `guid` moved from `from` to `to` (two position updates): each creature script bound
  with `sweep: true` whose range the movement passed through (`SpeedPads.crossed_sphere?/4`,
  from `PassThrough.movement_start/2`: a relocation counts only where it ends) fires
  `on_enter_range` for a living player not already in its range. The player is then in that
  range until the next creature tick looks again (`creatures_ticked/4`), which fires
  `on_exit_range` if the player has gone on. The scripts kept to a challenge's players
  (`challenges:`) are only looked at for a player who runs it.
  """
  def player_moved(state, guid, from, to, effect) when is_tuple(from) and is_tuple(to) do
    s = scripts(state)
    state = Enum.reduce(Scripts.sweep_keys(s), state, &swept(&2, &1, guid, from, to, effect))

    if Scripts.challenge_sweeps?(s) do
      s
      |> Scripts.challenge_sweep_keys(PlayerChallenges.running_ids(state, guid))
      |> Enum.reduce(state, &swept(&2, &1, guid, from, to, effect))
    else
      state
    end
  end

  def player_moved(state, _guid, _from, _to, _effect), do: state

  defp swept(state, {:creature, unit, _} = key, guid, from, to, effect) do
    with %{range: range, in_range: was, disabled: false} = instance <-
           Scripts.get(scripts(state), key),
         false <- MapSet.member?(was, guid),
         %Entity{health: h} when is_number(h) and h > 0 <- state.entities[guid],
         %{entity: %{position: {_, _, _} = at}} <-
           Creatures.get(state.zone_creatures, unit, System.monotonic_time(:millisecond)),
         true <-
           BezgelorWorld.Zone.SpeedPads.crossed_sphere?(
             BezgelorWorld.Zone.PassThrough.movement_start(from, to),
             to,
             raised(at, Map.get(instance, :range_height, 0.0)),
             range
           ) do
      enter_range(state, key, guid, effect)
    else
      _ -> state
    end
  end

  @doc """
  Player `guid` ran over unit `unit`, a pad whose script gives its boost (`Zone.SpeedPads`,
  `given_by_script`): the unit's scripts with a range fire `on_enter_range`, as for `player_moved/5`,
  if the player is alive and not in their range already.
  """
  def touched(state, unit, guid, effect) do
    state
    |> scripts()
    |> Scripts.creature_keys(unit)
    |> Enum.reduce(state, &enter_range(&2, &1, guid, effect))
  end

  defp enter_range(state, key, guid, effect) do
    with %{range: range, in_range: was, disabled: false} when is_number(range) <-
           Scripts.get(scripts(state), key),
         false <- MapSet.member?(was, guid),
         %Entity{health: h} when is_number(h) and h > 0 <- state.entities[guid],
         %{} = view <- player_view(state, guid) do
      state
      |> put(
        Scripts.update(scripts(state), key, &%{&1 | in_range: MapSet.put(&1.in_range, guid)})
      )
      |> fire(key, :on_enter_range, [view], effect)
    else
      _ -> state
    end
  end

  defp forget_in_range(state, player_guid) do
    s = scripts(state)

    instances =
      Map.new(s.instances, fn {k, i} ->
        {k, %{i | in_range: MapSet.delete(i.in_range, player_guid)}}
      end)

    put(state, %{s | instances: instances})
  end

  @doc """
  A creature took damage (`result` from `Zone.Creatures.damage/5`): its
  scripts see the combat transition first, then `on_damaged`; on a kill,
  `on_death` and the map's `on_unit_death`; on a hit that makes it give up,
  the map's `on_unit_yield`. A script-spawned creature that
  doesn't respawn unloads its scripts after dying.
  """
  def creature_damaged(state, guid, attacker, amount, result, effect) do
    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    killed? = match?({:ok, :killed, _}, result)
    yielded? = match?({:ok, _, %{yielded: true}}, result)
    map_keys = Scripts.keys(s, :map)

    cond do
      keys == [] and not ((killed? or yielded?) and map_keys != []) ->
        state

      true ->
        now = System.monotonic_time(:millisecond)
        state = if keys != [], do: sync_creature(state, guid, now, effect), else: state

        state =
          case result do
            {:ok, _, _} ->
              Enum.reduce(keys, state, &fire(&2, &1, :on_damaged, [attacker, amount], effect))

            _ ->
              state
          end

        cond do
          killed? -> creature_died(state, guid, attacker, elem(result, 2), keys, effect)
          yielded? -> creature_yielded(state, guid, attacker, elem(result, 2), effect)
          true -> state
        end
    end
  end

  # `credited`: who its kill would have given quest credit to (`Instance`'s `credit_kill/3`).
  defp creature_yielded(state, guid, attacker, info, effect) do
    case state.zone_creatures.creatures[guid] do
      nil ->
        state

      c ->
        fire_type(state, :map, :on_unit_yield, [credited_view(state, c, attacker, info), attacker], effect)
    end
  end

  defp credited_view(state, %{entity: entity} = c, attacker, info) do
    fighters = [attacker | Enum.to_list(Map.get(info, :participants, []))] |> Enum.reject(&is_nil/1) |> Enum.uniq()

    credited =
      state
      |> BezgelorWorld.Group.ZoneHooks.quest_credited(fighters, entity)
      |> Enum.filter(&Map.has_key?(state.player_info, &1))

    c |> Context.creature_view() |> Map.put(:credited, credited)
  end

  defp creature_died(state, guid, killer, info, keys, effect) do
    state = Enum.reduce(keys, state, &fire(&2, &1, :on_death, [killer], effect))

    state =
      case state.zone_creatures.creatures[guid] do
        nil -> state
        c -> fire_type(state, :map, :on_unit_death, [credited_view(state, c, killer, info), killer], effect)
      end

    s = scripts(state)
    state = put(state, %{s | seen: Map.put(s.seen, guid, {:dead, MapSet.new()})})

    case state.zone_creatures.creatures[guid] do
      %{spawn_def: %{respawn_time_ms: 0}} ->
        detach_creature(state, guid, effect)

      _ ->
        state
    end
  end

  @doc """
  A creature came back after its death: what was recorded of its last life (`seen`: dead) is dropped, so a fight that
  starts before the zone has looked at it once alive still fires its `on_enter_combat`.
  """
  def creature_respawned(state, guid) do
    case scripts(state) do
      %{seen: seen} = s when is_map_key(seen, guid) -> put(state, %{s | seen: Map.delete(seen, guid)})
      _ -> state
    end
  end

  @doc "Load the scripts of the units added to a running zone, once all the new units are present."
  def attach_creatures(state, guids, effect) do
    Enum.reduce(guids, state, fn guid, state ->
      case state.zone_creatures.creatures[guid] do
        %{entity: %{creature_id: id}} -> attach_creature(state, guid, id, effect)
        nil -> state
      end
    end)
  end

  defp attach_creature(state, guid, creature_id, effect) do
    Enum.reduce(Scripts.bindings(scripts(state), :creature, creature_id), state, fn {module, args},
                                                                                    state ->
      key = {:creature, guid, module}

      state
      |> load(key, :creature, module, args, guid, effect)
      |> fire(key, :on_add_to_map, [], effect)
    end)
  end

  @doc "Unload a departing creature's scripts, including their timers, while its owner is still present."
  def detach_creature(state, guid, effect) do
    Enum.reduce(Scripts.creature_keys(scripts(state), guid), state, &unload(&2, &1, effect))
  end

  # -- quests and spells ---------------------------------------------------------------

  @doc """
  A player's quest log changed: for quests with scripts,
  `on_quest_state_change` (QuestState numbers, nil when not in the log) and
  `on_objective_update` per changed objective.
  """
  def quests_changed(state, guid, old_log, new_log, effect) do
    state
    |> map_quests_changed(guid, old_log, new_log, effect)
    |> quest_scripts_changed(guid, old_log, new_log, effect)
  end

  @doc """
  A quest step is about to move a player (`BezgelorWorld.ObjectiveTeleports`): `{:held, state}` when a map
  script answered `on_objective_teleport` with actions (it sends the player on itself, `{:objective_teleport, player,
  objective_id}`), else `{:leave, state}`. A script that fails holds nobody.
  """
  def objective_teleport(state, guid, objective_id, effect) do
    Enum.reduce(Scripts.keys(scripts(state), :map), {:leave, state}, fn key, {answer, state} ->
      hook = :on_objective_teleport

      case Scripts.invoke(scripts(state), key, hook, [guid, objective_id], state) do
        {s, []} -> {answer, put(state, s)}
        {s, actions} -> {:held, run(put(state, s), key, actions, effect)}
      end
    end)
  end

  # Map scripts that define the quest hooks (the tutorials) hear every quest of
  # their zone's players (an extension of NF, whose map scripts have none).
  defp map_quests_changed(state, guid, old_log, new_log, effect) do
    keys =
      for {:map, module, _} = key <- Scripts.keys(scripts(state), :map),
          function_exported?(module, :on_quest_state_change, 5) or
            function_exported?(module, :on_objective_update, 5),
          do: key

    if keys == [] or old_log == new_log do
      state
    else
      old_quests = (old_log && old_log.quests) || %{}
      new_quests = (new_log && new_log.quests) || %{}
      ids = Map.keys(new_quests) ++ Map.keys(old_quests)

      ids
      |> Enum.uniq()
      |> Enum.sort()
      |> Enum.reduce(state, fn quest_id, state ->
        old = Map.get(old_quests, quest_id)
        new = Map.get(new_quests, quest_id)

        if old == new or player_view(state, guid) == nil do
          state
        else
          Enum.reduce(keys, state, fn {:map, module, _} = key, state ->
            state =
              if (old && old.state) != (new && new.state) and
                   function_exported?(module, :on_quest_state_change, 5),
                 do:
                   fire(
                     state,
                     key,
                     :on_quest_state_change,
                     [player_view(state, guid), quest_id, new && new.state, old && old.state],
                     effect
                   ),
                 else: state

            if function_exported?(module, :on_objective_update, 5) do
              old_objectives = (old && old.objectives) || []

              ((new && new.objectives) || [])
              |> Enum.with_index()
              |> Enum.reduce(state, fn {progress, index}, state ->
                if Enum.at(old_objectives, index) != progress,
                  do:
                    fire(
                      state,
                      key,
                      :on_objective_update,
                      [player_view(state, guid), quest_id, index, progress],
                      effect
                    ),
                  else: state
              end)
            else
              state
            end
          end)
        end
      end)
    end
  end

  defp quest_scripts_changed(state, guid, old_log, new_log, effect) do
    s = scripts(state)

    if Scripts.any?(s, :quest) and old_log != new_log do
      Enum.reduce(Scripts.bound_ids(s, :quest), state, fn quest_id, state ->
        old = quest_of(old_log, quest_id)
        new = quest_of(new_log, quest_id)

        if old == new do
          state
        else
          player = player_view(state, guid)
          keys = for {:quest, ^quest_id, _} = k <- Map.keys(scripts(state).instances), do: k

          state =
            if (old && old.state) != (new && new.state),
              do:
                Enum.reduce(
                  keys,
                  state,
                  &fire(
                    &2,
                    &1,
                    :on_quest_state_change,
                    [player, quest_id, new && new.state, old && old.state],
                    effect
                  )
                ),
              else: state

          old_objectives = (old && old.objectives) || []
          new_objectives = (new && new.objectives) || []

          new_objectives
          |> Enum.with_index()
          |> Enum.reduce(state, fn {progress, index}, state ->
            if Enum.at(old_objectives, index) != progress,
              do:
                Enum.reduce(
                  keys,
                  state,
                  &fire(&2, &1, :on_objective_update, [player, quest_id, index, progress], effect)
                ),
              else: state
          end)
        end
      end)
    else
      state
    end
  end

  defp quest_of(%{quests: quests}, id), do: Map.get(quests, id)
  defp quest_of(_, _id), do: nil

  @doc """
  A player activated (`:activate`: ClientActivateUnitCast, `:plain`:
  ClientActivateUnit, or the "Collect" of a unit that
  `ObjectiveRules.collected_unit?/1` names), interacted with (`:interact`), collected (`:loot`:
  ClientLootItem naming any other unit, see `Zone.Instance`) or, with a Scientist's
  scanbot, scanned (`:scan`, `Zone.PathHooks`) creature unit
  `unit_id`: `on_activate(player, unit, kind, ctx)` of the zone's map scripts,
  of the unit's own scripts (an extension of NF: projectors, terminals and
  other scripted objects) and of the zone's running public events' scripts (a
  station's gifts). A `:scan` or a `:loot` reaches the unit's own scripts
  only: a map script's `on_activate` takes every use of its units for a click
  (an adventure's control points), and neither is one.
  """
  def unit_used(state, guid, kind, unit_id, effect) do
    s = scripts(state)

    map_keys =
      for {:map, module, _} = key <- Scripts.keys(s, :map),
          kind not in [:scan, :loot],
          function_exported?(module, :on_activate, 4),
          do: key

    unit_keys =
      for {:creature, ^unit_id, module} = key <- Map.keys(s.instances),
          function_exported?(module, :on_activate, 4),
          do: key

    # A running public event's scripts hear every use in the zone (the event's own units are
    # named by the script, as an event's objectives are): a Shop's gift is one of them.
    event_keys =
      for {:public_event, _, module} = key <- Map.keys(s.instances),
          kind not in [:scan, :loot],
          function_exported?(module, :on_activate, 4),
          do: key

    with [_ | _] = keys <- map_keys ++ unit_keys ++ event_keys,
         %{} = player <- player_view(state, guid),
         %{} = unit <- player_view_of_creature(state, unit_id) do
      Enum.reduce(keys, state, &fire(&2, &1, :on_activate, [player, unit, kind], effect))
    else
      _ -> state
    end
  end

  @doc """
  Whether a running public event's script refuses a press of unit `unit_id` (Creature2 `creature_id`) by
  `guid` before its cast starts: `refuses_use?/3` of the event's module, with the script's state. The
  refusal is the cast's, sent by the zone (`Zone.Instance`), so the press starts no cast and takes nothing.

  A map script answers for the unit itself (`unit_id`): its `refuses_unit?/3`, where it has one, with the player,
  the unit and the script's state (a Shade Trap with nothing in it, `Scripts.Housing.ContainmentUnit`).
  """
  def use_refused?(state, guid, creature_id, unit_id \\ nil),
    do:
      event_refuses?(state, guid, creature_id) or
        (unit_id != nil and map_refuses?(state, guid, unit_id))

  defp map_refuses?(state, guid, unit_id) do
    s = scripts(state)

    # (a map-wide script started with a key of its own, as a quest holdout's run is, has no say in a use)
    Enum.any?(
      for({:map, module, _} = key <- Scripts.keys(s, :map), do: {module, key}),
      fn {module, key} ->
        # A script that failed to load has no state yet, and a disabled one answers no use: neither refuses a press.
        with true <- function_exported?(module, :refuses_unit?, 3),
             %{disabled: false, state: %{} = script_state} <- Scripts.get(s, key) do
          module.refuses_unit?(guid, unit_id, script_state)
        else
          _ -> false
        end
      end
    )
  end

  defp event_refuses?(state, guid, creature_id) do
    s = scripts(state)

    Enum.any?(
      for(
        {:public_event, _, module} = key <- Map.keys(s.instances),
        Code.ensure_loaded?(module) and function_exported?(module, :refuses_use?, 3),
        do: {module, key}
      ),
      fn {module, key} ->
        case Scripts.get(s, key) do
          %{state: script_state} -> module.refuses_use?(guid, creature_id, script_state)
          _ -> false
        end
      end
    )
  end

  @doc """
  Does player `guid` hand something in with this use (`:activate` or `:interact`) of the depot `creature_id`, for the
  running public event `event_id`? Its script says so where it knows who carries what (`hands_in?/4`: guid, creature id,
  kind, ctx). For an event whose script has no such function each use counts.
  """
  def hands_in?(state, event_id, guid, kind, creature_id) do
    s = scripts(state)

    s
    |> Scripts.keys(:public_event)
    |> Enum.filter(fn {_, id, module} ->
      id == event_id and Code.ensure_loaded?(module) and
        function_exported?(module, :hands_in?, 4)
    end)
    |> Enum.all?(&Scripts.ask(s, &1, :hands_in?, [guid, creature_id, kind], state, false))
  end

  @doc """
  Whether a script-opened speed pad (Creature2 `creature_id`) may fire now: `pad_open?/2` of every running
  public event's script that exports it, with the script's state. With no such script running the pad is
  closed. `Zone.SpeedPads` asks this for the pads whose record says `script_opened`, so a pad whose station
  is closed gives nothing.
  """
  def pad_open?(state, creature_id) do
    s = scripts(state)

    checks =
      for(
        {:public_event, _, module} = key <- Map.keys(s.instances),
        Code.ensure_loaded?(module) and function_exported?(module, :pad_open?, 2),
        do: {module, key}
      )

    # No running script exports the hook: no script opens the pad, so it stays closed.
    checks != [] and
      Enum.all?(checks, fn {module, key} ->
        case Scripts.get(s, key) do
          %{state: script_state} -> module.pad_open?(creature_id, script_state)
          _ -> true
        end
      end)
  end

  @doc """
  A player's ClientSideInteraction cast on creature unit `unit_id` failed: the client answered that
  its window failed (CSIResponse 0: a missed tap or timing, the time limit; `Zone.ClientSideInteractions`).
  `on_interaction_failed(player, unit, spell4_id, ctx)` of the unit's own scripts: a minigame whose
  failure does something (Dump Diving's garbage piles). A success is the spell's own execution
  (its Activate effect: `on_activate`; or a spell script's `on_cast`).
  """
  def interaction_failed(state, guid, unit_id, spell4_id, effect) do
    s = scripts(state)

    keys =
      for {:creature, ^unit_id, module} = key <- Map.keys(s.instances),
          function_exported?(module, :on_interaction_failed, 4),
          do: key

    with [_ | _] <- keys,
         %{} = player <- player_view(state, guid),
         %{} = unit <- player_view_of_creature(state, unit_id) do
      Enum.reduce(
        keys,
        state,
        &fire(&2, &1, :on_interaction_failed, [player, unit, spell4_id], effect)
      )
    else
      _ -> state
    end
  end

  @doc """
  A creature's spell executed (`{:spell_success, spell4_id, hit}` from its
  caster, proxies included): telemetry `[:bezgelor, :script, :creature_spell]`
  (`%{hits: n}`; zone, caster, creature id, spell and the units hit: the
  encounter simulator counts which mechanics hit whom from it), then the
  caster's scripts' `on_spell_hit(spell4_id, hit, ctx)` and the map scripts'
  `on_creature_spell(caster, spell4_id, hit, ctx)` (challenges such as
  "nobody hit by Lightning Strike").
  """
  def creature_spell(state, guid, spell4_id, hit, effect) do
    creature = state.zone_creatures.creatures[guid]

    :telemetry.execute([:bezgelor, :script, :creature_spell], %{hits: length(hit)}, %{
      zone_id: state.zone_id,
      instance_id: Map.get(state, :instance_id),
      caster: guid,
      creature_id: creature && creature.entity.creature_id,
      spell4_id: spell4_id,
      hit: hit
    })

    s = scripts(state)
    keys = Scripts.creature_keys(s, guid)
    map_keys = Scripts.keys(s, :map)

    if keys == [] and map_keys == [] do
      state
    else
      state = Enum.reduce(keys, state, &fire(&2, &1, :on_spell_hit, [spell4_id, hit], effect))

      case creature do
        %{entity: _} = c ->
          fire_type(
            state,
            :map,
            :on_creature_spell,
            [Context.creature_view(c), spell4_id, hit],
            effect
          )

        _ ->
          state
      end
    end
  end

  @doc """
  A creature's execution reached units with RavelSignal rows (`{:ravel_signal, spell4_id, signals}` from its
  caster, proxies included: `signals` are `{unit_guid, signal}`, the row's `dataBits01`): the caster's scripts'
  `on_ravel_signal(spell4_id, signals, ctx)`. A row runs in the phases it names, so a signal tells which execution
  did what the row marks (a hazard's hit, not its telegraph).
  """
  def ravel_signal(state, guid, spell4_id, signals, effect) do
    case Scripts.creature_keys(scripts(state), guid) do
      [] ->
        state

      keys ->
        Enum.reduce(keys, state, &fire(&2, &1, :on_ravel_signal, [spell4_id, signals], effect))
    end
  end

  @doc """
  A creature's cast ran to its end (`{:spell_completed, spell4_id, hit}` from its
  caster: the last execution of a single cast, a channel or a multiphase cast ran,
  nothing interrupted it): telemetry `[:bezgelor, :script, :creature_cast_completed]`,
  then the creature's scripts' `on_cast_completed(spell4_id, hit, ctx)` and the map
  scripts' `on_creature_cast_completed(caster, spell4_id, hit, ctx)`.

  This, not `on_spell_hit`, is the hook for "the cast bar ran out": a multiphase
  spell executes its first phase when the cast starts, a channel on every pulse, and
  both can still be interrupted after that.
  """
  def creature_cast_completed(state, guid, spell4_id, hit, effect) do
    creature = state.zone_creatures.creatures[guid]

    :telemetry.execute([:bezgelor, :script, :creature_cast_completed], %{hits: length(hit)}, %{
      zone_id: state.zone_id,
      instance_id: Map.get(state, :instance_id),
      caster: guid,
      creature_id: creature && creature.entity.creature_id,
      spell4_id: spell4_id,
      hit: hit
    })

    state =
      state
      |> scripts()
      |> Scripts.creature_keys(guid)
      |> Enum.reduce(state, &fire(&2, &1, :on_cast_completed, [spell4_id, hit], effect))

    case creature do
      %{entity: _} = c ->
        view = Context.creature_view(c)
        fire_type(state, :map, :on_creature_cast_completed, [view, spell4_id, hit], effect)

      _ ->
        state
    end
  end

  @doc """
  A creature's cast was interrupted (crowd control got through its interrupt
  armor): its scripts' `on_interrupted(spell4_ids, ctx)` with the Spell4 ids of
  the casts that stopped (a Static Wave or a Tempest that will not complete).
  """
  def creature_interrupted(state, _guid, [], _effect), do: state

  def creature_interrupted(state, guid, spell4_ids, effect) do
    case Scripts.creature_keys(scripts(state), guid) do
      [] -> state
      keys -> Enum.reduce(keys, state, &fire(&2, &1, :on_interrupted, [spell4_ids], effect))
    end
  end

  @doc "Is a spell script bound to `spell4_id` loaded in this zone?"
  def spell_scripted?(state, spell4_id) do
    s = scripts(state)
    Scripts.any?(s, :spell) and MapSet.member?(Scripts.bound_ids(s, :spell), spell4_id)
  end

  @doc """
  A player answered the window of spell `spell4_id` (castMethod 5): the map and spell scripts'
  `on_interaction_answer(player_guid, spell4_id, answer, ctx)`, a no included. A spell script hears
  every window's answer: the window can be another spell's than the one it is bound to
  (`BezgelorWorld.Scripts.SummonGroup`).
  """
  def interaction_answered(state, guid, spell4_id, answer, effect) do
    s = scripts(state)

    for key <- Scripts.keys(s, :map) ++ Scripts.keys(s, :spell),
        module = script_module(key),
        function_exported?(module, :on_interaction_answer, 4),
        reduce: state do
      state -> fire(state, key, :on_interaction_answer, [guid, spell4_id, answer], effect)
    end
  end

  defp script_module({:map, module, _}), do: module
  defp script_module({:spell, _spell4_id, module}), do: module

  # A script started on demand runs as a map script under a key of its own (`start/6`: a path's or a
  # quest's holdout, its attackers). Nil leaves it out.
  defp script_module(_started), do: nil

  @doc "A player's cast of `spell4_id` executed: the spell's scripts' `on_cast`."
  def spell_cast(state, caster, spell4_id, hit, effect) do
    s = scripts(state)

    if Scripts.any?(s, :spell) and MapSet.member?(Scripts.bound_ids(s, :spell), spell4_id) do
      keys = for {:spell, ^spell4_id, _} = k <- Map.keys(s.instances), do: k
      Enum.reduce(keys, state, &fire(&2, &1, :on_cast, [caster, spell4_id, hit], effect))
    else
      state
    end
  end

  # -- timers, cinematics, portal ------------------------------------------------------

  @doc "A script timer fired (`{:script_timer, key, name, token, data}`); stale ones are ignored."
  def timer(state, key, name, token, data, effect) do
    {name, data} = Scripts.current(scripts(state), {name, data})

    case Scripts.take_timer(scripts(state), key, name, token) do
      {:ok, s} -> state |> put(s) |> fire(key, :on_timer, [name, data], effect)
      :stale -> state
    end
  end

  @doc """
  ClientCinematicState: on Ended (3) the map scripts hear `on_cinematic_end(player, cinematic)` for
  the cinematic that was playing, then the player's next queued cinematic plays (NF CinematicManager).
  """
  def cinematic_state(state, guid, client_state, effect) do
    Logger.debug("[Script] Player #{guid} cinematic state #{client_state}")

    if client_state == @cinematic_ended do
      s = scripts(state)

      case Map.get(s.cinematics, guid) do
        %{queue: queue} = entry ->
          state =
            put(state, %{
              s
              | cinematics:
                  Map.put(s.cinematics, guid, %{current: nil, queue: Enum.drop(queue, 1)})
            })

          state =
            case entry do
              %{current: {module, _started, _duration}} ->
                fire_type(state, :map, :on_cinematic_end, [guid, module], effect)

              _ ->
                state
            end

          case queue do
            [next | _] -> play_cinematic(state, guid, next)
            [] -> state
          end

        nil ->
          state
      end
    else
      state
    end
  end

  @doc """
  Portal and test requests: `:list` (loaded instances), `:errors`, `:log`
  (recent actions), `{:state, key_id}`, `:public_events`, `{:trigger, key_id,
  hook, args}` (call a hook as if the event happened; `args` without the
  context), `{:hold_timers, key_id, min_ms}` / `{:release_timers, key_id}`
  (cancel an instance's timers of `min_ms` or more and keep it from starting
  such timers, so a test can drive its hooks by hand). Returns `{reply, state}`.
  """
  def call(state, request, effect) do
    s = scripts(state)

    case request do
      :list ->
        {Scripts.summary(s), state}

      :errors ->
        {Scripts.errors(s), state}

      :log ->
        {Scripts.log(s), state}

      :public_events ->
        {BezgelorWorld.Zone.PublicEvents.summaries(state), state}

      {:state, id} ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {{:ok, Scripts.get(s, key).state}, state}
        end

      {:trigger, id, hook, args} when is_atom(hook) and is_list(args) ->
        key = Scripts.key_from_id(s, id) || if(is_tuple(id) and Scripts.get(s, id) != nil, do: id)

        case key do
          nil ->
            {{:error, :not_found}, state}

          key ->
            Logger.info(
              "[Script] Triggered #{inspect(hook)} on #{Scripts.get(s, key).name} in zone #{state.zone_id}",
              zone_id: state.zone_id
            )

            :telemetry.execute([:bezgelor, :script, :trigger], %{count: 1}, %{
              hook: hook,
              zone_id: state.zone_id
            })

            {:ok, fire(state, key, hook, args, effect)}
        end

      # Hold or release a script instance's timers (tests that fire hooks by hand).
      {:hold_timers, id, min_ms} when is_integer(min_ms) ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {:ok, put(state, Scripts.hold_timers(s, key, min_ms))}
        end

      {:release_timers, id} ->
        case Scripts.key_from_id(s, id) do
          nil -> {{:error, :not_found}, state}
          key -> {:ok, put(state, Scripts.release_timers(s, key))}
        end

      # GM and portal aids (BezgelorWorld.Script.Commands).
      # A spell's aura on the player who typed it, as a script's `aura` verb puts it on (`/c script aura`).
      {:gm_aura, guid, spell4_id, :on} when is_integer(guid) and is_integer(spell4_id) ->
        {:ok, apply_action(state, nil, {:apply_aura, guid, spell4_id}, effect)}

      {:gm_aura, guid, spell4_id, :off} when is_integer(guid) and is_integer(spell4_id) ->
        {:ok, apply_action(state, nil, {:remove_aura, guid, spell4_id}, effect)}

      {:signal_maps, name, data} ->
        {:ok, signal_maps(state, name, data, effect)}

      # A tester starts the instance at boss `n`: its events count what comes before (`Instances.BossStart`).
      # Its map scripts hear that each boss before it fell, in order; then the events count what is left.
      {:boss_start, n} ->
        difficulty =
          BezgelorWorld.Instances.Rules.difficulty_name(
            get_in(state, [:zone_data, :instance, :difficulty]) || 0
          )

        state =
          Enum.reduce(
            BezgelorWorld.Instances.BossStart.fallen(state.zone_id, n, difficulty),
            state,
            fn boss, state ->
              fire_type(state, :map, :on_unit_death, [boss, nil], effect)
            end
          )

        {count, state} = BezgelorWorld.Instances.BossStart.complete_before(state, n, effect)
        {{:ok, count}, state}

      {:cinematic, guid, module} ->
        {:ok, play_cinematic(state, guid, module)}

      # A player uses an exit portal of the instance (`Instances.portal_interact/2`): `:held` when a map script
      # answered with actions (it lets the player out itself), else `:leave`. A script that fails holds nobody.
      {:exit_portal, guid, creature_id} ->
        exit_portal(state, guid, creature_id, effect)

      # The real outcome: `{:ok, health_left, lost_pct}` (what was truly taken, as a share of the maximum),
      # or `{:error, :no_target | :invulnerable | :evading | :creature_dead}` when the hit is refused
      # (`Creatures.refusal/1`), so the GM's reply does not claim damage that was not dealt.
      {:damage_target, guid, pct} ->
        with target when is_integer(target) <- get_in(state.player_info, [guid, :target]),
             %{entity: %{max_health: max, health: before}} = c when is_integer(max) <-
               creature(state, target) do
          case Creatures.refusal(c) do
            nil ->
              state = effect.(state, {:damage, target, max(round(max * pct / 100), 1), guid})
              left = (creature(state, target) || %{entity: %{health: 0}}).entity.health
              {{:ok, left, Float.round(max((before || 0) - left, 0) * 100 / max, 1)}, state}

            reason ->
              {{:error, reason}, state}
          end
        else
          _ -> {{:error, :no_target}, state}
        end

      # `/c place near`: the zone's creatures within `radius` of the GM, nearest first (a unit the client cannot
      # select, a ring or an invisible unit, is picked from this list).
      {:place_near, guid, radius} ->
        case state.entities[guid] do
          %{position: {gx, gy, gz}} ->
            near =
              for {id, %{entity: %{position: {x, y, z}} = entity}} <-
                    state.zone_creatures.creatures,
                  d =
                    :math.sqrt(:math.pow(x - gx, 2) + :math.pow(y - gy, 2) + :math.pow(z - gz, 2)),
                  d <= radius,
                  do: %{
                    guid: id,
                    creature_id: entity.creature_id,
                    position: {x, y, z},
                    distance: d
                  }

            {{:ok, near |> Enum.sort_by(& &1.distance) |> Enum.take(40)}, state}

          _ ->
            {{:error, :no_player}, state}
        end

      # `/c place`: the GM's target, or the unit they picked (`pick`), is put somewhere (`:show`, `{:to, position, yaw}`,
      # `{:nudge, axis, by}`).
      {:place_target, guid, op} ->
        call(state, {:place_target, guid, op, nil}, effect)

      {:place_target, guid, op, pick} ->
        with target when is_integer(target) <- pick || get_in(state.player_info, [guid, :target]),
             %{entity: %{position: {x, y, z}} = entity} <- creature(state, target) do
          {yaw, pitch, roll} = entity.rotation || {0.0, 0.0, 0.0}

          {position, {yaw, pitch, roll}} =
            case op do
              {:to, position, to_yaw} -> {position, {to_yaw || yaw, pitch, roll}}
              {:nudge, :x, by} -> {{x + by, y, z}, {yaw, pitch, roll}}
              {:nudge, :y, by} -> {{x, y + by, z}, {yaw, pitch, roll}}
              {:nudge, :z, by} -> {{x, y, z + by}, {yaw, pitch, roll}}
              {:nudge, :yaw, by} -> {{x, y, z}, {yaw + by, pitch, roll}}
              {:nudge, :pitch, by} -> {{x, y, z}, {yaw, pitch + by, roll}}
              {:nudge, :roll, by} -> {{x, y, z}, {yaw, pitch, roll + by}}
              _ -> {{x, y, z}, {yaw, pitch, roll}}
            end

          # (`state <n>`: its StandState sent to every viewer, nothing moved)
          with {:stand_state, n} <- op,
               do:
                 to_viewers(target, %World.ServerEntityStandState{unit_id: target, stand_state: n})

          # (a unit keeps its pitch and roll: a tipped hull breach moved stays tipped)
          state =
            if op == :show or match?({:stand_state, _}, op),
              do: state,
              else:
                update_creatures(
                  state,
                  [target],
                  &CreatureCombat.place(&1, position, {yaw / 1, pitch / 1, roll / 1})
                )

          {{:ok,
            %{
              guid: target,
              creature_id: entity.creature_id,
              position: position,
              yaw: yaw,
              pitch: pitch,
              roll: roll
            }}, state}
        else
          _ -> {{:error, :no_target}, state}
        end

      # `/c script marks show`: a creature of `creature_id` (nil: the GM's target's) stands on each mark, facing as
      # it was marked, in place of those shown before; `marks hide` takes them away.
      {:marks_show, guid, creature_id, marks} ->
        target = get_in(state.player_info, [guid, :target])

        case creature_id || with(%{entity: %{creature_id: id}} <- creature(state, target), do: id) do
          id when is_integer(id) ->
            state = marks_hide(state, effect)
            before = MapSet.new(Map.keys(state.zone_creatures.creatures))

            state =
              Enum.reduce(marks, state, fn {position, yaw}, state ->
                spawn(state, :marks, id, position, %{yaw: yaw}, effect)
              end)

            shown =
              for unit <- Map.keys(state.zone_creatures.creatures),
                  not MapSet.member?(before, unit),
                  do: unit

            {{:ok, length(shown)}, Map.put(state, :mark_units, shown)}

          _ ->
            {{:error, :no_creature}, state}
        end

      :marks_hide ->
        {{:ok, length(Map.get(state, :mark_units) || [])}, marks_hide(state, effect)}

      _ ->
        {{:error, :bad_request}, state}
    end
  end

  defp marks_hide(state, effect) do
    (Map.get(state, :mark_units) || [])
    |> Enum.reduce(state, &despawn(&2, &1, effect))
    |> Map.put(:mark_units, [])
  end

  # -- loading and firing ----------------------------------------------------------------

  defp load(state, key, type, module, args, owner, effect) do
    s = Scripts.add(scripts(state), key, type, module, for_run(args, state), owner)
    state = put(state, s)

    :telemetry.execute([:bezgelor, :script, :loaded], %{count: 1}, %{
      module: module,
      type: type,
      zone_id: state.zone_id
    })

    Logger.debug("[Script] Loaded #{Scripts.get(s, key).name} (#{type}) in zone #{state.zone_id}")
    fire(state, key, :on_load, [], effect)
  end

  # The arguments for this zone's run: an encounter may have a spec of its own for veteran.
  defp for_run(args, state) do
    instance = get_in(state, [:zone_data, :instance]) || %{}
    name = instance |> Map.get(:difficulty) |> BezgelorWorld.Instances.Rules.difficulty_name()
    BezgelorWorld.Script.EncounterSpec.for_run(args, Atom.to_string(name))
  end

  defp unload(state, key, effect) do
    case Scripts.get(scripts(state), key) do
      nil ->
        state

      instance ->
        state = fire(state, key, :on_unload, [], effect)
        s = Scripts.remove(scripts(state), key)

        s =
          case key do
            {:creature, guid, _} -> %{s | seen: Map.delete(s.seen, guid)}
            _ -> s
          end

        :telemetry.execute([:bezgelor, :script, :unloaded], %{count: 1}, %{
          module: instance.module,
          zone_id: state.zone_id
        })

        put(state, s)
    end
  end

  defp fire_type(state, type, hook, args, effect) do
    Enum.reduce(Scripts.keys(scripts(state), type), state, &fire(&2, &1, hook, args, effect))
  end

  defp exit_portal(state, guid, creature_id, effect) do
    Enum.reduce(Scripts.keys(scripts(state), :map), {:leave, state}, fn key, {answer, state} ->
      case Scripts.invoke(scripts(state), key, :on_exit_portal, [guid, creature_id], state) do
        {s, []} -> {answer, put(state, s)}
        {s, actions} -> {:held, run(put(state, s), key, actions, effect)}
      end
    end)
  end

  @doc false
  # Call a hook of instance `key` and carry out its actions.
  def fire(state, key, hook, args, effect) do
    s = scripts(state)

    if s.depth >= @max_depth do
      Logger.warning(
        "[Script] #{hook} on #{inspect(key)} skipped: actions nested #{@max_depth} deep",
        zone_id: state.zone_id
      )

      state
    else
      {s, actions} = Scripts.invoke(s, key, hook, args, state)
      run(put(state, s), key, actions, effect)
    end
  end

  defp run(state, _key, [], _effect), do: state

  defp run(state, key, actions, effect) do
    s = scripts(state)
    state = put(state, %{s | depth: s.depth + 1})

    state =
      Enum.reduce(actions, state, fn action, state ->
        try do
          state = put(state, Scripts.log_action(scripts(state), key, action))

          if verb = Actions.verb(action),
            do:
              :telemetry.execute([:bezgelor, :script, :action], %{count: 1}, %{
                action: verb,
                zone_id: state.zone_id
              })

          apply_action(state, key, action, effect)
        catch
          kind, reason ->
            case Scripts.get(scripts(state), key) do
              nil ->
                state

              instance ->
                put(
                  state,
                  Scripts.failed(
                    scripts(state),
                    instance,
                    {:action, Actions.describe(action)},
                    kind,
                    reason,
                    __STACKTRACE__,
                    state
                  )
                )
            end
        end
      end)

    s = scripts(state)
    put(state, %{s | depth: max(s.depth - 1, 0)})
  end

  # -- actions ---------------------------------------------------------------------------

  defp apply_action(state, key, {:say, who, text}, _e),
    do: talk(state, key, who, text, @npc_say, @say_range)

  defp apply_action(state, key, {:yell, who, text}, _e),
    do: talk(state, key, who, text, @npc_yell, @yell_range)

  defp apply_action(state, key, {:whisper, who, player, text}, _e) do
    for guid <- units(state, key, who),
        %{} = c <- [creature(state, guid)],
        p <- units(state, key, player) do
      send_packet(state, p, %ServerChat{
        channel_type: @npc_whisper,
        from_name: c.entity.name || "",
        text: text(text),
        unit_id: guid
      })
    end

    state
  end

  # `{:challenge, player, op, challenge_id}`: start, advance or fail the players' challenge
  # (`Zone.PlayerChallenges.scripted/5`). A unit of a housing plot does nothing to a run of another plot.
  defp apply_action(state, key, {:challenge, player, op, id}, effect) when is_integer(id) do
    plot =
      with %{spawn_def: %{script_data: %{plot: plot}}} <- creature(state, owner_of(state, key)),
           do: plot,
           else: (_ -> nil)

    for p <- units(state, key, player),
        op == :start or PlayerChallenges.of_plot?(state, p, id, plot),
        reduce: state do
      state -> effect.(state, {:challenge, p, op, id})
    end
  end

  # `{:touch, player, who}`: the player touched each unit of `who` (a caught challenge NPC).
  defp apply_action(state, key, {:touch, player, who}, effect) do
    for p <- units(state, key, player), unit <- units(state, key, who), reduce: state do
      state -> effect.(state, {:unit_touched, p, unit})
    end
  end

  defp apply_action(state, key, {:emote, who, emote_id}, _e) do
    for guid <- units(state, key, who),
        do: to_viewers(guid, %World.ServerEmote{emotes_id: emote_id, source_unit_id: guid})

    state
  end

  # `{:emote, who, emote_id, :silent}`: the emote's animation without its line in the chat (ServerEmote's
  # silent bit), as a scripted reaction plays it.
  defp apply_action(state, key, {:emote, who, emote_id, :silent}, _e) do
    for guid <- units(state, key, who),
        do:
          to_viewers(guid, %World.ServerEmote{
            emotes_id: emote_id,
            source_unit_id: guid,
            silent: true
          })

    state
  end

  defp apply_action(state, key, {:spawn, creature_id, where, opts}, effect),
    do: spawn(state, key, creature_id, where, Map.new(opts), effect)

  defp apply_action(state, key, {:spawn, creature_id, where}, effect),
    do: spawn(state, key, creature_id, where, %{}, effect)

  defp apply_action(state, key, {:despawn, who}, effect),
    do: Enum.reduce(units(state, key, who), state, &despawn(&2, &1, effect))

  # A body leaves before its time; its respawn stays as it was. A living unit is left alone.
  defp apply_action(state, key, {:clear_corpse, who}, effect) do
    for guid <- units(state, key, who),
        match?(%{ai: %{state: :dead}}, state.zone_creatures.creatures[guid]),
        reduce: state do
      state ->
        state = effect.(state, {:release_riders, guid})
        %{state | zone_creatures: Creatures.despawn_corpse(state.zone_creatures, guid)}
    end
  end

  # A platform sent off with the spawn's `rail:` stops where it is.
  defp apply_action(state, key, {:halt_platform, who}, _e) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      {commands, state} = Platforms.halt(state, guid, now())
      data = BezgelorProtocol.CreatureMovement.encode(guid, commands)

      if commands != [],
        do:
          Enum.each(
            CreatureViewers.viewers(guid),
            &Connection.send_packet(&1, :server_entity_command, data)
          )

      state
    end)
  end

  defp apply_action(state, key, {:cast, who, spell4_id, target}, effect),
    do: apply_action(state, key, {:cast, who, spell4_id, target, []}, effect)

  defp apply_action(state, key, {:cast, who, spell4_id, target, opts}, effect) do
    target_guid = one(state, key, target)

    extra =
      Map.new(
        Keyword.take(opts, [
          :spared,
          :strikes,
          :flat,
          :repeat_ms,
          :quiet_repeats,
          :hold_facing,
          :target_visuals,
          :draw_telegraphs,
          :visual_only,
          :visual_target,
          :keep_aura_open,
          :track,
          :follow_target,
          :direct,
          :max_height,
          :turning,
          :around,
          :around_players,
          :all_players,
          :skip_proxies,
          :stand,
          :hold_finish_ms,
          :finish_ms,
          :every_area,
          :field,
          :stand_ms,
          :keep_rotation,
          :place_tether_anchor,
          :instant
        ])
      )

    # (`telegraphs_from:` where its telegraphs lie, as a cast at a point of a line has them)
    extra =
      case opts[:telegraphs_from] do
        {{_, _, _} = position, yaw} -> Map.put(extra, :proxy_point, %{position: position, yaw: yaw})
        nil -> extra
      end

    # The field it lays hurts who stands in it, as an unscripted creature's does (`Spell.Caster`, `stand_field/10`, #2304).
    extra = Map.put(extra, :own_ability, true)

    Enum.reduce(units(state, key, who), state, fn guid, state ->
      creature_cast(state, guid, spell4_id, target_guid, effect, extra)
    end)
  end

  defp apply_action(state, key, {:apply_aura, who, spell4_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do:
          effect.(
            state,
            {:player_cast, guid, %{spell4_id: spell4_id, target_id: guid, user_initiated: false}}
          ),
        else: creature_cast(state, guid, spell4_id, guid, effect)
    end)
  end

  defp apply_action(state, key, {:apply_aura, who, spell4_id, caster}, effect),
    do: apply_action(state, key, {:apply_aura, who, spell4_id, caster, []}, effect)

  defp apply_action(state, key, {:apply_aura, who, spell4_id, caster, opts}, effect) do
    case one(state, key, caster) do
      nil ->
        state

      caster_guid ->
        extra = aura_cast_extra(state, key, Map.new(opts))

        Enum.reduce(
          units(state, key, who),
          state,
          &creature_cast(&2, caster_guid, spell4_id, &1, effect, extra)
        )
    end
  end

  defp apply_action(state, key, {:move_to, who, position}, e),
    do: apply_action(state, key, {:move_to, who, position, nil}, e)

  defp apply_action(state, key, {:move_to, who, {x, _, _} = to, speed}, _e) when is_number(x) do
    now = now()

    update_creatures(
      state,
      units(state, key, who),
      &CreatureCombat.script_move(&1, to, speed, now)
    )
  end

  # Along `points` from where it stands (a Magma Shard over the ground of Wrathbone's room).
  defp apply_action(state, key, {:move_path, who, [_ | _] = points, speed}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_path(&1, points, speed, now())
      )

  # Its next auto-attack no sooner than `ms` from now (Wrathbone holds his swing while a step waits for him).
  defp apply_action(state, key, {:hold_swing, who, ms}, _e) do
    at = now() + ms

    update_creatures(
      state,
      units(state, key, who),
      &Map.put(&1, :next_attack_at, max(Map.get(&1, :next_attack_at) || at, at))
    )
  end

  # Along a client spline, once, from its point nearest to where the creature stands; the client moves it by itself.
  defp apply_action(state, key, {:follow_spline, who, spline_id, speed}, _e),
    do: update_creatures(state, units(state, key, who), &Creatures.launch_spline(&1, spline_id, speed))

  defp apply_action(state, key, {:patrol, who, points, opts}, _e) do
    opts = Map.new(opts)

    # `ground: true`: the patrol walks on the terrain (BezgelorData.Terrain) under each point of its legs,
    # at the waypoint's own height where the map has no terrain there
    ground = if Map.get(opts, :ground) == true, do: patrol_ground(state.zone_id)

    points =
      if ground,
        do: Enum.map(points, fn {x, y, z} -> {x, ground.(x, z, y), z} end),
        else: points

    update_creatures(state, units(state, key, who), fn c ->
      position = CreatureCombat.current_position(c, now())

      ai =
        AI.new(position,
          wander_enabled: false,
          patrol_waypoints:
            Enum.map(points, &%{position: &1, pause_ms: Map.get(opts, :pause_ms, 0)}),
          patrol_speed: Map.get(opts, :speed, 3.0),
          patrol_mode: Map.get(opts, :mode, :cyclic),
          patrol_ground: ground && fn x, z -> ground.(x, z, elem(position, 1)) end,
          patrol_floors: Map.get(Map.get(c, :spawn_def) || %{}, :floor_plan)
        )

      # (who has hit a unit with a shared kill still has once it sets off)
      ai =
        if match?(%{script_flags: %{shared_kill: true}}, c),
          do: %{ai | combat_participants: c.ai.combat_participants},
          else: ai

      %{c | ai: ai} |> Map.put(:move, nil) |> then(&put_in(&1.entity.position, position))
    end)
  end

  defp apply_action(state, key, {:face, who, {x, _, _} = at}, _e) when is_number(x),
    do:
      update_creatures(state, units(state, key, who), &CreatureCombat.script_face(&1, at, now()))

  defp apply_action(state, key, {:face, who, {x, _, _} = at, ms}, _e)
       when is_number(x) and is_integer(ms),
       do:
         update_creatures(
           state,
           units(state, key, who),
           &CreatureCombat.script_face(&1, at, now(), ms)
         )

  defp apply_action(state, key, {:turn, who, radians, ms}, _e)
       when is_number(radians) and is_integer(ms) and ms > 0,
       do:
         update_creatures(
           state,
           units(state, key, who),
           &CreatureCombat.script_turn(&1, radians, ms)
         )

  defp apply_action(state, key, {:pose, who, [_ | _] = samples}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pose(&1, samples, now())
      )

  defp apply_action(state, key, {:pose, who, [_ | _] = samples, :still}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pose(&1, samples, now(), still: true)
      )

  defp apply_action(state, key, {:pose, who, [_ | _] = samples, :off_ground}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pose(&1, samples, now(), off_ground: true)
      )

  defp apply_action(state, key, {:settle, who}, _e) do
    guids = units(state, key, who)
    state = update_creatures(state, guids, &CreatureCombat.script_settle(&1, now()))
    Enum.reduce(guids, state, &aggro_spawn(&2, key, &1))
  end

  # (`:idle`: the same, without the attack: it starts a fight only by the usual rules, `CreatureCombat.aggro_target/3`)
  defp apply_action(state, key, {:settle, who, :idle}, _e),
    do: update_creatures(state, units(state, key, who), &CreatureCombat.script_settle(&1, now()))

  defp apply_action(state, key, {:leave, who}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      state = effect.(state, {:release_riders, guid})
      %{state | zone_creatures: Creatures.despawn_unit(state.zone_creatures, guid)}
    end)
  end

  defp apply_action(state, key, {:stop, who}, _e) do
    guids = units(state, key, who)
    state = update_creatures(state, guids, &CreatureCombat.script_stop(&1, now()))
    %{state | zone_creatures: Enum.reduce(guids, state.zone_creatures, &Creatures.end_stroll(&2, &1, now()))}
  end

  # Whoever walks a patrol stands still for `ms`, then walks on from there (a singer spoken with).
  defp apply_action(state, key, {:pause_patrol, who, ms}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &CreatureCombat.script_pause_patrol(&1, now(), ms)
      )

  # The casts the creatures have under way stop (a boss's channel as he leaps away: Wrathbone's transitions).
  defp apply_action(state, key, {:stop_casting, who}, effect),
    do: Enum.reduce(units(state, key, who), state, &effect.(&2, {:stop_casting, &1}))

  defp apply_action(state, key, {:hold, who, ms}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :casting_until, now() + ms))

  defp apply_action(state, key, {:set_faction, who, faction}, _e) do
    guids = units(state, key, who)

    for guid <- guids,
        do: to_viewers(guid, %World.ServerEntityFaction{unit_id: guid, faction: faction})

    update_creatures(state, guids, fn c ->
      spawn_def =
        (Map.get(c, :spawn_def) || %{}) |> Map.merge(%{faction1: faction, faction2: faction})

      %{c | entity: %{c.entity | faction: faction}} |> Map.put(:spawn_def, spawn_def)
    end)
  end

  defp apply_action(state, key, {:turn_foes, who, player}, _e),
    do: QuestFoes.turn_on(state, units(state, key, who), player)

  defp apply_action(state, key, {:turn_back, who}, _e),
    do: QuestFoes.turn_back(state, units(state, key, who))

  defp apply_action(state, key, {:set_flags, who, flags}, _e),
    do:
      update_creatures(
        state,
        units(state, key, who),
        &Map.update(&1, :script_flags, Map.new(flags), fn f -> Map.merge(f, Map.new(flags)) end)
      )

  # (with the last flag gone the unit is no scripted one any more: `CreatureCombat` asks for the key itself)
  defp apply_action(state, key, {:clear_flags, who, names}, _e) do
    update_creatures(state, units(state, key, who), fn c ->
      case Map.drop(Map.get(c, :script_flags) || %{}, names) do
        left when left == %{} -> Map.delete(c, :script_flags)
        left -> Map.put(c, :script_flags, left)
      end
    end)
  end

  defp apply_action(state, key, {:set_leash, who, range}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :leash_range, range / 1))

  # (kept where a spawn's own `floor_plan:` is: Zone.CreatureCombat and the :patrol action read it there)
  defp apply_action(state, key, {:set_floor_plan, who, plan}, _e) do
    update_creatures(state, units(state, key, who), fn c ->
      Map.put(c, :spawn_def, Map.put(Map.get(c, :spawn_def) || %{}, :floor_plan, plan))
    end)
  end

  defp apply_action(state, key, {:set_run_speed, who, speed}, _e)
       when is_number(speed) and speed > 0,
       do: update_creatures(state, units(state, key, who), &Map.put(&1, :run_speed, speed / 1))

  defp apply_action(state, key, {:auto_attack, who, setting}, _e),
    do: update_creatures(state, units(state, key, who), &Map.put(&1, :auto_attack, setting))

  defp apply_action(state, key, {:set_interrupt_armor, who, value}, _e) do
    guids = units(state, key, who)

    # The client draws the armor from its maximum, property
    # InterruptArmor_Threshold (44), which it otherwise takes from its own
    # tables: -1 (impervious, a grey shield) for most scripted bosses, whatever
    # the stat says. Send the maximum first, then the count.
    for guid <- guids do
      to_viewers(guid, %World.ServerEntityPropertiesUpdate{
        unit_id: guid,
        properties: [{@property_interrupt_armor_threshold, value / 1, value / 1}]
      })

      to_viewers(guid, %World.ServerEntityStatUpdateInteger{
        unit_id: guid,
        stat: @stat_interrupt_armor,
        value: value
      })
    end

    # The spell pipeline's interrupt armor (Zone.Creatures.interrupt_armor/2,
    # F2) takes its maximum from the spawn's stat 21 and the current value
    # from :interrupt_armor; set both. :interrupt_armor_max puts the maximum
    # in the ServerEntityCreate of a player who sees the creature later.
    update_creatures(state, guids, fn c ->
      spawn_def = Map.get(c, :spawn_def) || %{}

      overrides =
        (spawn_def[:stat_overrides] || [])
        |> Enum.reject(&match?(%{stat_id: @stat_interrupt_armor}, &1))
        |> Kernel.++([%{stat_id: @stat_interrupt_armor, value: value}])

      c
      |> Map.put(:interrupt_armor, value)
      |> Map.put(
        :spawn_def,
        spawn_def |> Map.put(:stat_overrides, overrides) |> Map.put(:interrupt_armor_max, value)
      )
    end)
  end

  # Encounter tuning: a creature's maximum health, at full health. Its viewers
  # are told the new BaseHealth (property 7, ServerEntityPropertiesUpdate: the
  # client derives the bar's maximum from it) and the health.
  defp apply_action(state, key, {:set_max_health, who, value}, _e)
       when is_integer(value) and value > 0 do
    guids = units(state, key, who)

    for guid <- guids do
      to_viewers(guid, %World.ServerEntityPropertiesUpdate{
        unit_id: guid,
        properties: [{@property_base_health, value / 1, value / 1}]
      })

      to_viewers(guid, %World.ServerEntityHealthUpdate{
        unit_id: guid,
        health: ShownHealth.of(value, value)
      })
    end

    update_creatures(state, guids, fn c ->
      %{c | entity: %{c.entity | max_health: value, health: value}}
    end)
  end

  # Back to the damage it had before its own script changed it for the fight; nothing to do when none did.
  defp apply_action(state, key, {:set_damage_scale, who, :at_rest}, _e) do
    update_creatures(state, units(state, key, who), fn
      %{damage_at_rest: at_rest} = c ->
        own = Map.drop(Map.get(c.entity, :properties) || %{}, @damage_dealt_properties)
        entity = Map.put(c.entity, :properties, Map.merge(own, at_rest))
        Map.delete(%{c | entity: entity}, :damage_at_rest)

      c ->
        c
    end)
  end

  # Encounter tuning: scale a creature's damage (its damage-dealt multipliers,
  # properties 141-143: physical, tech, magic; Spell.DamageCalculator).
  # A scale its own script sets while it fights (an enrage, stacks, a partner's death) is for that fight: what it had
  # before the first of them is kept (`:damage_at_rest`) for `:at_rest`, which `Script.Encounter` sends at a wipe and a
  # death. One set out of combat (its `tuning`, a boss made stronger before the pull) or by another script (the
  # Chieftain's army level) is its own from then on.
  defp apply_action(state, key, {:set_damage_scale, who, scale}, _e)
       when is_number(scale) and scale > 0 do
    update_creatures(state, units(state, key, who), fn c ->
      base =
        BezgelorWorld.CreatureProperties.properties(
          c.entity.creature_id || 0,
          c.entity.level || 1
        )

      scaled = Map.new(@damage_dealt_properties, fn p -> {p, (base[p] || 1.0) * scale} end)
      own = Map.get(c.entity, :properties) || %{}

      c =
        if fights_by_itself?(key, c),
          do: Map.put_new(c, :damage_at_rest, Map.take(own, @damage_dealt_properties)),
          else: Map.delete(c, :damage_at_rest)

      %{c | entity: Map.put(c.entity, :properties, Map.merge(own, scaled))}
    end)
  end

  defp apply_action(state, key, {:fixate, who, target, ms}, _e) do
    case one(state, key, target) do
      nil ->
        state

      target_guid ->
        update_creatures(
          state,
          units(state, key, who),
          &Map.put(&1, :fixate, {target_guid, now() + ms})
        )
    end
  end

  defp apply_action(state, key, {:engage, who, players}, _e) when is_list(players) do
    players =
      Enum.reject(players, fn guid ->
        info = state.player_info[guid]

        info == nil or BezgelorWorld.Zone.PlayerAuras.stealthed?(info) or
          BezgelorWorld.Zone.PlayerAuras.aggro_immune?(info)
      end)

    for guid <- units(state, key, who),
        match?(%{ai: %{state: :idle}}, state.zone_creatures.creatures[guid]),
        reduce: state,
        do: (state -> attack(state, guid, nearest_player(state, guid, players)))
  end

  # `{:engage, who, target}`: each idle live creature of `who` enters combat with `target`.
  defp apply_action(state, key, {:engage, who, target}, _e) do
    case one(state, key, target) do
      nil ->
        state

      target_guid ->
        Enum.reduce(units(state, key, who), state, fn guid, state ->
          case state.zone_creatures.creatures[guid] do
            %{ai: %{state: ai_state}} when ai_state not in [:combat, :dead, :evade] ->
              %{
                state
                | zone_creatures:
                    Creatures.enter_combat(state.zone_creatures, guid, target_guid, now())
              }

            _ ->
              state
          end
        end)
    end
  end

  defp apply_action(state, key, {:threat_reset, who}, _e),
    do:
      update_creatures(state, units(state, key, who), fn c ->
        put_in(c.ai.threat_table, Map.new(c.ai.threat_table, fn {g, _} -> {g, 0} end))
      end)

  defp apply_action(state, key, {:evade, who}, _e),
    do:
      update_creatures(state, units(state, key, who), fn c -> put_in(c.ai.threat_table, %{}) end)

  defp apply_action(state, key, {:set_health, who, value}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      case creature(state, guid) do
        %{entity: %{max_health: max, health: health}}
        when is_integer(max) and is_integer(health) ->
          new =
            case value do
              {:pct, p} -> round(max * p / 100)
              n when is_integer(n) -> n
            end
            |> max(0)
            |> min(max)

          cond do
            new == 0 ->
              effect.(state, {:damage, guid, health, nil})

            true ->
              to_viewers(guid, %World.ServerEntityHealthUpdate{
                unit_id: guid,
                health: ShownHealth.of(new, max)
              })

              update_creatures(state, [guid], &put_in(&1.entity.health, new))
          end

        _ ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:hurt, who, amount, source}, effect) when is_integer(amount) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      effect.(state, {:damage, guid, amount, if(source, do: one(state, key, source))})
    end)
  end

  # (`unpreventable: true`: nothing that keeps a player from dying at 0 health, a DelayDeath, holds it)
  defp apply_action(state, key, {:hurt, who, amount, source, opts}, effect)
       when is_integer(amount) do
    if Keyword.get(opts, :unpreventable, false) do
      Enum.reduce(units(state, key, who), state, fn guid, state ->
        effect.(
          state,
          {:damage, guid, amount, if(source, do: one(state, key, source)), :unpreventable}
        )
      end)
    else
      apply_action(state, key, {:hurt, who, amount, source}, effect)
    end
  end

  defp apply_action(state, key, {:kill, who}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      case creature(state, guid) do
        %{entity: %{health: h}} when is_integer(h) and h > 0 ->
          effect.(state, {:damage, guid, h, nil})

        _ ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:stand_state, who, stand_state, emote_id}, _e) do
    for guid <- units(state, key, who),
        do:
          to_viewers(guid, %World.ServerEntityStandState{
            unit_id: guid,
            stand_state: stand_state,
            emote_id: emote_id
          })

    state
  end

  # Held: the unit keeps the pose, and a player who comes into view later is sent it too
  # (`:held_stand`, `BezgelorProtocol.CreatureView`).
  defp apply_action(state, key, {:stand_state, who, stand_state, emote_id, :held}, e) do
    state = apply_action(state, key, {:stand_state, who, stand_state, emote_id}, e)

    update_creatures(
      state,
      units(state, key, who),
      &Map.put(&1, :held_stand, {stand_state, emote_id})
    )
  end

  defp apply_action(state, key, {:stand_state, who, stand_state}, _e) do
    for guid <- units(state, key, who),
        do:
          to_viewers(guid, %World.ServerEntityStandState{unit_id: guid, stand_state: stand_state})

    state
  end

  defp apply_action(state, key, {:show_fight, who, fighting?}, _e),
    do: update_creatures(state, units(state, key, who), &CreatureCombat.show_fight(&1, fighting?))

  # (a creature's StandState stat, 12, is its spawn's: what `ServerEntityCreate` sends)
  defp apply_action(state, key, {:keep_stand_state, who, stand_state}, _e) do
    guids = units(state, key, who)

    for guid <- guids,
        do:
          to_viewers(guid, %World.ServerEntityStandState{unit_id: guid, stand_state: stand_state})

    update_creatures(state, guids, fn c ->
      spawn_def = Map.get(c, :spawn_def) || %{}

      others =
        Enum.reject(spawn_def[:stat_overrides] || [], &match?(%{stat_id: @stat_stand_state}, &1))

      overrides = others ++ [%{stat_id: @stat_stand_state, value: stand_state}]
      Map.put(c, :spawn_def, Map.put(spawn_def, :stat_overrides, overrides))
    end)
  end

  # The VisualEffects that last on a unit, in place of those its creature is created with: who sees it is told what went
  # and what came, and who comes into view later is sent the list (`CreatureView.lasting_effects/1`).
  defp apply_action(state, key, {:keep_visual_effects, who, ids}, _e) when is_list(ids) do
    guids = units(state, key, who)

    for guid <- guids, %{} = c <- [creature(state, guid)] do
      shown = CreatureView.lasting_effects(c)

      packets =
        CreatureView.effects_remove_packet(guid, shown -- ids) ++ CreatureView.effects_packet(guid, ids -- shown)

      for pid <- CreatureViewers.viewers(guid), {opcode, data} <- packets, do: Connection.send_packet(pid, opcode, data)
    end

    update_creatures(state, guids, &Map.put(&1, :lasting_effects, ids))
  end

  # A unit the client offers no use of for now (ServerUnitInUse: no highlight, mark or key), also for who comes into view
  # later.
  defp apply_action(state, key, {:keep_in_use, who, in_use?}, _e) when is_boolean(in_use?) do
    guids = units(state, key, who)
    for guid <- guids, do: to_viewers(guid, %World.ServerUnitInUse{unit_id: guid, in_use: in_use?})
    update_creatures(state, guids, &Map.put(&1, :unit_in_use, in_use?))
  end

  # (`ServerEntityCreate`'s SetScale: a client that has the unit gets each growth from the spell itself)
  defp apply_action(state, key, {:keep_scale, who, scale}, _e) do
    update_creatures(state, units(state, key, who), fn c ->
      Map.put(c, :spawn_def, Map.put(Map.get(c, :spawn_def) || %{}, :scale, scale))
    end)
  end

  defp apply_action(state, key, {:keep_display, who, creature_id}, _e) do
    with {:ok, %{display_group_id: group}} <- BezgelorData.Store.get(:creatures, creature_id),
         display when display > 0 <- BezgelorData.Store.display_info_for_group(group) do
      Enum.reduce(units(state, key, who), state, fn guid, state ->
        %{state | zone_creatures: Creatures.show_node_stage(state.zone_creatures, guid, display)}
      end)
    else
      _ -> state
    end
  end

  # A plug of the client's maps laid on a socket of the zone, and taken away (`Zone.LiveEventPlugs`).
  defp apply_action(state, _key, {:plug, %{} = row}, _e),
    do: BezgelorWorld.Zone.LiveEventPlugs.put(state, row)

  defp apply_action(state, _key, {:unplug, socket_id}, _e),
    do: BezgelorWorld.Zone.LiveEventPlugs.take(state, socket_id)

  defp apply_action(state, key, {:door, who, open_or_close}, _e) do
    open? = open_or_close == :open
    guids = units(state, key, who)

    for guid <- guids,
        do:
          to_viewers(guid, %World.ServerEntityStandState{
            unit_id: guid,
            stand_state: if(open?, do: @door_open, else: @door_closed)
          })

    update_creatures(state, guids, &Map.put(&1, :door_open, open?))
  end

  defp apply_action(state, key, {:advance_objective, player, objective_id, amount}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(&2, {:quest_advance, &1, objective_id, amount})
      )

  defp apply_action(state, key, {:use_unit, player, unit}, effect) do
    case one(state, key, unit) do
      nil ->
        state

      unit_id ->
        Enum.reduce(units(state, key, player), state, &effect.(&2, {:use_unit, &1, unit_id}))
    end
  end

  defp apply_action(state, key, {:spent, player, who}, effect),
    do: per_viewer(state, key, player, who, :unit_spent, effect)

  defp apply_action(state, key, {:spent, player, who, :dies}, effect),
    do: per_viewer(state, key, player, who, :unit_spent_dies, effect)

  defp apply_action(state, key, {:thaw, who}, effect),
    do: Enum.reduce(units(state, key, who), state, fn guid, state -> effect.(state, {:thaw_unit, guid}) end)

  defp apply_action(state, key, {:hide_from, player, who}, effect),
    do: per_viewer(state, key, player, who, :hide_unit, effect)

  defp apply_action(state, key, {:show_to, player, who}, effect),
    do: per_viewer(state, key, player, who, :show_unit, effect)

  defp apply_action(state, key, {:keep_used, player, who}, effect),
    do: per_viewer(state, key, player, who, :keep_unit, effect)

  defp apply_action(state, key, {:companion, player, creature_id, position}, _e) do
    Enum.reduce(
      units(state, key, player),
      state,
      &BezgelorWorld.Zone.Pets.companion(&2, &1, creature_id, position)
    )
  end

  defp apply_action(state, key, {:dismiss_companion, player, creature_id}, _e) do
    Enum.reduce(
      units(state, key, player),
      state,
      &BezgelorWorld.Zone.Pets.dismiss_companion(&2, &1, creature_id)
    )
  end

  defp apply_action(state, key, {:mount, player, creature_id}, effect),
    do: apply_action(state, key, {:mount, player, creature_id, []}, effect)

  defp apply_action(state, key, {:mount, player, creature_id, opts}, effect),
    do:
      Enum.reduce(units(state, key, player), state, &effect.(&2, {:mount, &1, creature_id, opts}))

  defp apply_action(state, key, {:ride_route, player, creature_id}, effect),
    do: Enum.reduce(units(state, key, player), state, &effect.(&2, {:ride_route, &1, creature_id}))

  defp apply_action(state, key, {:dismount, player}, effect),
    do: Enum.reduce(units(state, key, player), state, &effect.(&2, {:dismount, &1}))

  defp apply_action(state, key, {:dismount, player, opts}, effect),
    do: Enum.reduce(units(state, key, player), state, &effect.(&2, {:dismount, &1, opts}))

  defp apply_action(state, key, {:quest_push, player, quest_id}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1,
           fn info -> BezgelorWorld.Zone.PlayerQuests.push(info, quest_id) end}
        )
      )

  defp apply_action(state, key, {:fail_quest, player, quest_id}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1, fn info -> BezgelorWorld.Zone.PlayerQuests.fail(info, quest_id) end}
        )
      )

  defp apply_action(state, key, {:reset_objective, player, quest_id, index}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1,
           fn info -> BezgelorWorld.Zone.PlayerQuests.objective_reset(info, quest_id, index) end}
        )
      )

  defp apply_action(state, key, {:quest_finish, player, quest_id}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(
          &2,
          {:player_quests, &1,
           fn info -> BezgelorWorld.Zone.PlayerQuests.finish_beside(info, quest_id) end}
        )
      )

  defp apply_action(state, key, {:tutorial, player, tutorial_id}, _effect) do
    for guid <- units(state, key, player),
        %{character: %{id: cid}} when is_integer(cid) <- [state.player_info[guid]] do
      # The progress tracker records it and sends ServerTutorial; it is called,
      # so not from the zone process.
      Task.start(fn -> BezgelorWorld.Tutorials.send_tutorial(cid, tutorial_id) end)
    end

    state
  end

  # `{:leave_loot, player, unit, drops}`: loot at the unit for the player alone (`Zone.Loot.left/4`; what a Lopp Treasure
  # Hunter leaves: `BezgelorWorld.Scripts.AquaHysteria`).
  defp apply_action(state, key, {:leave_loot, player, who, drops}, effect) when is_list(drops) do
    for guid <- units(state, key, player), unit <- units(state, key, who), reduce: state do
      state -> effect.(state, {:leave_loot, guid, unit, drops})
    end
  end

  # `{:give_item, player, item_id, count}`: into the player's bags, as a GiveItemToPlayer effect would
  # (the dig of a proximity hazard: `BezgelorWorld.Scripts.ProximityDig`).
  defp apply_action(state, key, {:give_item, player, item_id, count}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(&2, {:give_item, &1, item_id, count})
      )

  defp apply_action(state, key, {:take_item, player, item_id, count}, effect),
    do:
      Enum.reduce(units(state, key, player), state, fn guid, state ->
        state = effect.(state, {:reward, guid, [{:hand_in_item, item_id, count}]})
        # A quest may count the item (objective 15658 the animal skulls of the Bloodfire Blood Ritual).
        GenServer.cast(self(), {:quest_event, guid, {:items_changed, [item_id]}})
        state
      end)

  # `{:give_credits, player, amount}`: credits, as a public event's reward pays them (ServerCombatReward
  # tells the client the new balance; the Wishing Well's riches: `BezgelorWorld.Scripts.Housing.WishingWell`).
  defp apply_action(state, key, {:give_credits, player, amount}, effect)
       when is_integer(amount) and amount > 0,
       do:
         Enum.reduce(
           units(state, key, player),
           state,
           &effect.(&2, {:reward, &1, [{:currency, @credits, amount}]})
         )

  # `{:mail, player, opts}`: a system mail to the player's character (`BezgelorWorld.Mail.send_system/2`
  # and its options: a creature sender, client text ids, credits).
  defp apply_action(state, key, {:mail, player, opts}, _e) do
    for guid <- units(state, key, player),
        %{character: %{id: cid}} when is_integer(cid) <- [state.player_info[guid]] do
      BezgelorWorld.Mail.send_system(cid, Keyword.put_new(opts, :source, "script"))
    end

    state
  end

  defp apply_action(state, key, {:quest_objective, player, type, data, amount}, effect),
    do:
      Enum.reduce(
        units(state, key, player),
        state,
        &effect.(&2, {:quest_objective, &1, type, data, amount})
      )

  # Out of the instance to where the player came in from (an exit console): `{:leave_instance, player}`.
  defp apply_action(state, key, {:leave_instance, player}, _e) do
    for guid <- units(state, key, player), %{connection: c} <- [state.player_info[guid]] do
      # (the connection answers the sender; nobody waits for it)
      send(
        c,
        {:run, spawn(fn -> :ok end), make_ref(),
         &BezgelorWorld.Instances.exit_instance(&1, :exit_console)}
      )
    end

    state
  end

  # A parked platform of the zone (Zone.Platforms) sent off along its spline; the players get its path.
  defp apply_action(state, key, {:launch_platform, who}, _e) do
    now = now()

    Enum.reduce(platform_units(state, key, who), state, fn guid, state ->
      case BezgelorWorld.Zone.Platforms.launch(state, guid, now) do
        {state, nil} ->
          state

        {state, commands} ->
          Logger.info("[Script] Platform #{guid} sets off", zone_id: state.zone_id)
          data = BezgelorProtocol.CreatureMovement.encode(guid, commands)

          for {_, %{connection: c}} <- state.player_info,
              do: Connection.send_packet(c, :server_entity_command, data)

          state
      end
    end)
  end

  defp apply_action(state, key, {:teleport, player, location}, _e) do
    location =
      case location do
        {:world_location, id} ->
          case BezgelorProtocol.Teleport.world_location(id) do
            {:ok, loc} -> loc
            :error -> raise ArgumentError, "unknown WorldLocation2 #{id}"
          end

        # A WorldLocation2 on a platform's deck, as it was while the platform was parked: the same place on the
        # platform wherever it now is (Zone.Platforms.carried/3).
        {:on_platform, _platform, _id} = on ->
          on_platform(state, key, on)

        %{} = loc ->
          loc
      end

    for guid <- units(state, key, player), %{connection: c} <- [state.player_info[guid]] do
      Logger.info("[Script] Teleporting player #{guid} to world #{location.world_id}",
        zone_id: state.zone_id
      )

      send(c, {:teleport_to, Map.put(location, :source, :script)})
    end

    state
  end

  defp apply_action(state, key, {:objective_teleport, player, objective_id}, effect) do
    Enum.reduce(units(state, key, player), state, fn guid, state ->
      effect.(state, {:objective_teleport, guid, objective_id})
    end)
  end

  defp apply_action(state, key, {:cinematic, player, module}, _e),
    do: Enum.reduce(units(state, key, player), state, &play_cinematic(&2, &1, module))

  defp apply_action(state, key, {:public_event, op, event_id}, effect),
    do: public_event(state, key, op, event_id, nil, effect)

  defp apply_action(state, key, {:public_event, op, event_id, arg}, effect),
    do: public_event(state, key, op, event_id, arg, effect)

  defp apply_action(
         state,
         key,
         {:public_event, :advance, event_id, objective_id, amount},
         effect
       ),
       do: public_event(state, key, :advance, event_id, {objective_id, amount}, effect)

  defp apply_action(state, key, {:set_phase, phase}, effect),
    do: fire(state, key, :on_signal, [:phase, phase], effect)

  defp apply_action(state, _key, {:world_phase, _who, _phase} = action, _e) do
    Logger.warning("[Script] World phasing isn't supported yet: #{Actions.describe(action)}",
      zone_id: state.zone_id
    )

    state
  end

  defp apply_action(state, key, {:timer, name, ms}, _e),
    do: put(state, Scripts.start_timer(scripts(state), key, name, ms, nil))

  defp apply_action(state, key, {:timer, name, ms, data}, _e),
    do: put(state, Scripts.start_timer(scripts(state), key, name, ms, data))

  defp apply_action(state, key, {:cancel_timer, name}, _e),
    do: put(state, Scripts.cancel_timer(scripts(state), key, name))

  defp apply_action(state, key, {:cancel_timers}, _e),
    do: put(state, Scripts.cancel_timers(scripts(state), key))

  defp apply_action(state, key, {:signal, to, name, data}, effect) do
    s = scripts(state)

    targets =
      case to do
        :map ->
          Scripts.keys(s, :map)

        :self ->
          [key]

        {:creature, guid} ->
          Scripts.creature_keys(s, guid)

        {:creature_id, id} ->
          Enum.flat_map(units(state, key, {:creature_id, id}), &Scripts.creature_keys(s, &1))

        {:public_event, id} ->
          for {:public_event, ^id, _} = k <- Map.keys(s.instances), do: k

        {:spell, module} ->
          for {:spell, _spell4_id, ^module} = k <- Map.keys(s.instances), do: k
      end

    Enum.reduce(targets, state, &fire(&2, &1, :on_signal, [name, data], effect))
  end

  # Load an on-demand script (a quest step's holdout); nothing when one runs under the key.
  defp apply_action(state, _key, {:start_script, key, module, args}, effect),
    do: if(running?(state, key), do: state, else: start(state, key, module, args, nil, effect))

  # A communicator talking head (BezgelorWorld.TalkingHeads): a CommunicatorMessages row or a
  # text line with a portrait, to players; a bank's line is picked once for everybody.
  defp apply_action(state, key, {:talking_head, who, spec}, _e) do
    lines = BezgelorWorld.TalkingHeads.resolve(spec)

    for guid <- units(state, key, who),
        %{character: character} <- [state.player_info[guid]],
        packet <-
          BezgelorWorld.TalkingHeads.packets(
            lines,
            BezgelorWorld.Spell.Unit.player_facts(character, %{guid: guid, name: Map.get(character || %{}, :name)})
          ) do
      send_packet(state, guid, packet)
    end

    if lines != [] do
      Logger.debug("[TalkingHeads] #{inspect(lines, limit: 4)} in world #{state.zone_id}",
        zone_id: state.zone_id
      )

      :telemetry.execute([:bezgelor, :talking_head, :played], %{count: length(lines)}, %{
        world_id: state.zone_id
      })
    end

    state
  end

  defp apply_action(state, key, {:packet, who, %_{} = packet}, _e) do
    for guid <- units(state, key, who), do: send_packet(state, guid, packet)
    state
  end

  # A client LuaEvent (LuaEvent.tbl) to players: `{:lua_event, who, event_id, args}`.
  defp apply_action(state, key, {:lua_event, who, event_id, args}, _e) do
    packet = %World.ServerQuestLuaEvent{event_id: event_id, args: args}
    for guid <- units(state, key, who), do: send_packet(state, guid, packet)
    state
  end

  # A player casts a spell at a unit, as if the player had pressed it: `{:player_cast, who, spell4_id, target}`
  # (the Bone Pit's Spirit Zapper channel on the spirit the player selected, Scripts.Housing.ThatsTheSpirit).
  # `pressed: true`: with the global cooldown and the checks of an ability the player presses.
  defp apply_action(state, key, {:player_cast, who, spell4_id, target}, effect),
    do: apply_action(state, key, {:player_cast, who, spell4_id, target, []}, effect)

  defp apply_action(state, key, {:player_cast, who, spell4_id, target, opts}, effect) do
    pressed? = Keyword.get(opts, :pressed, false)

    case one(state, key, target) do
      target_guid when is_integer(target_guid) ->
        Enum.reduce(units(state, key, who), state, fn guid, state ->
          if Map.has_key?(state.player_info, guid),
            do:
              effect.(
                state,
                {:player_cast, guid,
                 %{spell4_id: spell4_id, target_id: target_guid, user_initiated: pressed?}}
              ),
            else: state
        end)

      _ ->
        state
    end
  end

  # A spell's visuals alone on players, each casting it on itself with no effect row run: `{:visual, who, spell4_id}`.
  # With `as_target: true` the player is listed as the cast's target too, so its target visuals play on them; with
  # `as_target: ms` the cast lasts that long on them, and the client shows its icon counting down.
  defp apply_action(state, key, {:visual, who, spell4_id}, effect),
    do: apply_action(state, key, {:visual, who, spell4_id, []}, effect)

  defp apply_action(state, key, {:visual, who, spell4_id, opts}, effect) when is_list(opts) do
    as_target = Keyword.get(opts, :as_target, false)
    timed = if is_integer(as_target), do: %{visual_ms: as_target, hold_finish_ms: as_target}, else: %{}

    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do:
          effect.(
            state,
            {:player_cast, guid,
             Map.merge(timed, %{
               spell4_id: spell4_id,
               target_id: guid,
               user_initiated: false,
               visual_only: true,
               visual_target: as_target == true or is_integer(as_target)
             })}
          ),
        else: state
    end)
  end

  # A VisualEffect row played on units or players with no spell: `{:visual_effect, who, visual_effect_id}`. It is a
  # keyframe of a cinematic (ServerCinematicVisualEffectAdd), and the client plays keyframes only inside one, so each is
  # sent as a cinematic of its own with nothing else in it (no camera, no bars): one on a player to everybody in the zone,
  # one on a creature to the players who can have it (`send_effect/3`), or with
  # `{:visual_effect, who, visual_effect_id, range}` to those of them within `range` of it.
  @visual_effect_ms 4_000
  defp apply_action(state, key, {:visual_effect, who, visual_effect_id, range}, effect) do
    for guid <- units(state, key, who), %{} = c <- [creature(state, guid)] do
      position = CreatureCombat.current_position(c, now())

      near =
        Map.filter(state.player_info, fn {pg, _info} ->
          match?(%Entity{}, state.entities[pg]) and
            Context.distance(state.entities[pg].position, position) <= range
        end)

      apply_action(
        %{state | player_info: near},
        key,
        {:visual_effect, guid, visual_effect_id},
        effect
      )
    end

    state
  end

  defp apply_action(state, key, {:visual_effect, who, visual_effect_id}, _effect) do
    for guid <- units(state, key, who) do
      packets = [
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: @visual_effect_ms}},
        {:server_cinematic_visual_effect_add,
         %World.ServerCinematicVisualEffectAdd{
           visual_effect_unique_id: visual_effect_key(guid, visual_effect_id),
           visual_effect_id: visual_effect_id,
           unit_id: guid
         }},
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: @visual_effect_ms}},
        {:server_cinematic_complete, %World.ServerCinematicComplete{}}
      ]

      send_effect(state, guid, packets)
    end

    state
  end

  # A player's screen fades to black, over the UI too, and stays black: `{:fade, who}`, until `{:fade_end, who}`.
  # The client does it for ServerCinematicWhiteOut (it needs no cinematic, takes no control and hides nothing) and
  # comes back for ServerCinematicEnd. Seen in the client; the length of the fade is the client's.
  defp apply_action(state, key, {fade, who}, _effect) when fade in [:fade, :fade_end] do
    {opcode, packet} =
      if fade == :fade,
        do: {:server_cinematic_white_out, %World.ServerCinematicWhiteOut{}},
        else: {:server_cinematic_end, %World.ServerCinematicEnd{}}

    for guid <- units(state, key, who),
        %{connection: conn} <- [state.player_info[guid]],
        do: Connection.send_packet(conn, opcode, encode(packet))

    state
  end

  # A visual effect of `{:visual_effect, ...}` ended (one that lasts until it is: a sky, an attached model):
  # `{:visual_effect_end, who, visual_effect_id}`.
  defp apply_action(state, key, {:visual_effect_end, who, visual_effect_id}, _effect) do
    for guid <- units(state, key, who) do
      packets = [
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: 100}},
        {:server_cinematic_visual_effect_end,
         %World.ServerCinematicVisualEffectEnd{
           visual_effect_unique_id: visual_effect_key(guid, visual_effect_id)
         }},
        {:server_cinematic_notify, %World.ServerCinematicNotify{delay: 100}},
        {:server_cinematic_complete, %World.ServerCinematicComplete{}}
      ]

      send_effect(state, guid, packets)
    end

    state
  end

  # Units sent to the players in view range who do not have them: `{:bring_in, who}`.
  defp apply_action(state, key, {:bring_in, who}, effect),
    do: Enum.reduce(units(state, key, who), state, &effect.(&2, {:introduce_creature, &1}))

  # The effects a creature is created with (`BezgelorData.CreatureVisualEffects`) end for who sees it.
  defp apply_action(state, key, {:creation_effects_end, who}, _effect) do
    for guid <- units(state, key, who),
        %{entity: %{creature_id: creature_id}} <- [creature(state, guid)],
        {opcode, data} <-
          BezgelorProtocol.CreatureView.visual_effects_remove_packet(guid, creature_id),
        pid <- CreatureViewers.viewers(guid),
        do: Connection.send_packet(pid, opcode, data)

    state
  end

  # A FullScreenEffect row over a player's screen (the UI stays): `{:screen_effect, who, full_screen_effect_id}`, until
  # `{:screen_effect_end, who, id}`. The client draws one for a spell's FullScreenEffect effect (95) while its aura
  # lasts, so the player is given a spell that has that effect and nothing else: Spell4 56620 (row 2, the black
  # shutter of Blind, 15 s), 79607 (row 19, the black vignette, 19 s), 44548 (row 7, the white shutter, 5 s).
  @screen_effect_spells %{2 => 56_620, 19 => 79_607, 7 => 44_548}
  defp apply_action(state, key, {:screen_effect, who, id}, effect) do
    case @screen_effect_spells[id] do
      nil ->
        Logger.warning("[Script] No spell carries FullScreenEffect #{id}", zone_id: state.zone_id)
        state

      spell ->
        guids = units(state, key, who)

        Logger.info("[Script] FullScreenEffect #{id} (Spell4 #{spell}) on #{inspect(guids)}",
          zone_id: state.zone_id
        )

        Enum.reduce(guids, state, fn guid, state ->
          if Map.has_key?(state.player_info, guid),
            do:
              effect.(
                state,
                {:player_cast, guid, %{spell4_id: spell, target_id: guid, user_initiated: false}}
              ),
            else: state
        end)
    end
  end

  defp apply_action(state, key, {:screen_effect_end, who, id}, effect) do
    case @screen_effect_spells[id] do
      nil -> state
      spell -> apply_action(state, key, {:remove_aura, who, spell}, effect)
    end
  end

  # Take an aura off players: `{:remove_aura, who, spell4_id}`; off a creature only when its own
  # script names itself (`:self`: a Channeler's barrier a strike broke, Blade-Wind's Static
  # Field). Other creatures a script names keep their auras, as before.
  defp apply_action(state, key, {:remove_aura, who, spell4_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if who == :self or Map.has_key?(state.player_info, guid),
        do: effect.(state, {:remove_aura, guid, spell4_id}),
        else: state
    end)
  end

  # `{:remove_aura, who, spell4_id, :any}`: off every unit named, creatures included (a contaminated
  # shiphand of Infestation a player healed). Opt-in, so the three-element form above keeps its rule.
  defp apply_action(state, key, {:remove_aura, who, spell4_id, :any}, effect) do
    Enum.reduce(units(state, key, who), state, &effect.(&2, {:remove_aura, &1, spell4_id}))
  end

  # A public event objective's ability on the players' tracker (`{:event_ability, who, spell4_id,
  # objective_id, add?}`): the button beside the objective, cast with the quest ability key.
  defp apply_action(state, key, {:event_ability, who, spell4_id, objective_id, add?}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:event_ability, guid, spell4_id, objective_id, add?}),
        else: state
    end)
  end

  # Every running spell cooldown of players ends: `{:reset_cooldowns, who}`. The client is told each one is over with a ServerSpellCooldownStart of 0 ms, as a
  # ModifySpellCooldown that ends one is.
  defp apply_action(state, key, {:reset_cooldowns, who}, _e) do
    now = System.monotonic_time(:millisecond)

    Enum.reduce(units(state, key, who), state, fn guid, state ->
      case state.player_info[guid] do
        %{caster: caster} = info ->
          {caster, ended} = BezgelorWorld.Spell.Caster.reset_cooldowns(caster, now)
          state = put_in(state.player_info[guid], %{info | caster: caster})

          for {id, group} <- ended,
              do:
                send_packet(state, guid, %World.ServerSpellCooldownStart{
                  spell4_id: id,
                  shared_cooldown_id: group,
                  time_remaining_ms: 0
                })

          state

        _ ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:award, who, achievement_id, bit}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:award, guid, achievement_id, bit}),
        else: state
    end)
  end

  defp apply_action(state, key, {:award, who, achievement_id}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:award, guid, achievement_id}),
        else: state
    end)
  end

  # One step of a scripted counter (`{:scripted_step, id}`): the skulls of "Headhunter".
  defp apply_action(state, key, {:award_step, who, achievement_id}, effect),
    do: Enum.reduce(units(state, key, who), state, &effect.(&2, {:progress, &1, {:scripted_step, achievement_id}}))

  # Reputation with a faction, as a spell's row gives it (`BezgelorWorld.Progress`).
  defp apply_action(state, key, {:give_reputation, who, faction_id, amount}, effect),
    do: Enum.reduce(units(state, key, who), state, &effect.(&2, {:progress, &1, {:reputation_gain, faction_id, amount, :script}}))

  # What a residence keeps for a plug's script (`Zone.HousingPlugs.keep/3`).
  defp apply_action(state, _key, {:residence_keeps, name, value}, _e) when is_binary(name),
    do: BezgelorWorld.Zone.HousingPlugs.keep(state, name, value)

  # A battleground stat of a player: `{:pvp, :stat, player, stat, amount}`.
  defp apply_action(state, key, {:pvp, :stat, who, stat, amount}, _e) do
    Enum.reduce(
      units(state, key, who),
      state,
      &BezgelorWorld.Zone.PvpHooks.add_stat(&2, &1, stat, amount)
    )
  end

  # An objective event of the whole match (no player): `{:pvp, :objective, :match, kind, team, score}`.
  defp apply_action(state, _key, {:pvp, :objective, :match, kind, team, score}, _e) do
    pvp = BezgelorWorld.Zone.PvpHooks.get(state)

    Logger.info(
      "[Pvp] match #{pvp && pvp.match_id}: #{kind} (team #{inspect(team)}, #{inspect(score)})",
      zone_id: state.zone_id
    )

    :telemetry.execute([:bezgelor, :pvp, :objective], %{count: 1}, %{
      match_id: pvp && pvp.match_id,
      objective: kind,
      team: team,
      score: score
    })

    Bezgelor.Events.emit(:pvp_objective, %{
      character_id: nil,
      match_id: pvp && pvp.match_id,
      objective: kind,
      team: team,
      score: score,
      world_id: state.zone_id,
      instance_id: state.instance_id
    })

    state
  end

  # An objective event for the stream: `{:pvp, :objective, player, kind, team, score}`.
  defp apply_action(state, key, {:pvp, :objective, who, kind, team, score}, _e) do
    pvp = BezgelorWorld.Zone.PvpHooks.get(state)

    for guid <- units(state, key, who) do
      cid = get_in(state, [:player_info, guid, :character, Access.key(:id)])

      :telemetry.execute([:bezgelor, :pvp, :objective], %{count: 1}, %{
        match_id: pvp && pvp.match_id,
        objective: kind,
        team: team,
        score: score
      })

      Bezgelor.Events.emit(:pvp_objective, %{
        character_id: cid,
        match_id: pvp && pvp.match_id,
        objective: kind,
        team: team,
        score: score,
        world_id: state.zone_id,
        instance_id: state.instance_id
      })
    end

    state
  end

  # Between rounds of a battleground (Halls of the Bloodsworn): a truce (nobody can
  # be hurt), a team's start moved, everybody sent to their start.
  defp apply_action(state, _key, {:pvp, :truce, on?}, _e),
    do: BezgelorWorld.Zone.PvpHooks.set_truce(state, on?)

  defp apply_action(state, _key, {:pvp, :start, team, start}, _e),
    do: BezgelorWorld.Zone.PvpHooks.set_start(state, team, start)

  defp apply_action(state, _key, {:pvp, :regroup}, effect),
    do: BezgelorWorld.Zone.PvpHooks.regroup(state, effect)

  # Move players to a position without a world change (an ejector panel throws
  # enemies off their point, a launcher carries a group to the next room):
  # `{:push, who, {x, y, z}}`, with `loading_screen: true` for a far one.
  defp apply_action(state, key, {:push, who, position}, effect),
    do: apply_action(state, key, {:push, who, position, []}, effect)

  defp apply_action(state, key, {:push, who, on, opts}, effect) when elem(on, 0) == :on_platform,
    do: apply_action(state, key, {:push, who, on_platform(state, key, on).position, opts}, effect)

  defp apply_action(state, key, {:push, who, position, opts}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      cond do
        Map.has_key?(state.player_info, guid) ->
          effect.(state, {:carry, guid, position, opts})

        flight = opts[:flight] ->
          to = if opts[:ground], do: stand_on_ground(state, position), else: position
          update_creatures(state, [guid], &CreatureCombat.script_flight(&1, to, flight, now()))

        true ->
          state
      end
    end)
  end

  defp apply_action(state, key, {:put, who, {_, _, _} = position}, _e) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      %{state | zone_creatures: Creatures.forced_move(state.zone_creatures, guid, position, now(), blend: false)}
    end)
  end

  # A player rides the vehicle a unit stands for, along its route: `{:ride_from, player, unit}` (`VehicleRoutes.boarded_from/3`;
  # the Kurg Caravan Dealer's yes, "On to Sylvan Glade" 7006).
  defp apply_action(state, key, {:ride_from, who, unit}, effect) do
    case one(state, key, unit) do
      nil -> state
      unit_id -> Enum.reduce(units(state, key, who), state, &effect.(&2, {:ride_from, &1, unit_id}))
    end
  end

  # Players get out of the world vehicle they sit in, where it stands (Dump Diving's garbage piles
  # throw their diver out): `{:leave_vehicle, who}`. A player in none is left as it is.
  defp apply_action(state, key, {:leave_vehicle, who}, effect) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {:leave_vehicle, guid}),
        else: state
    end)
  end

  # Players get on or off a mount a quest gives them: `{:ride, who, creature_id}` and
  # `{:end_ride, who, creature_id}`.
  defp apply_action(state, key, {ride, who, creature_id}, effect)
       when ride in [:ride, :end_ride] and is_integer(creature_id) do
    Enum.reduce(units(state, key, who), state, fn guid, state ->
      if Map.has_key?(state.player_info, guid),
        do: effect.(state, {ride, guid, creature_id}),
        else: state
    end)
  end

  # A path mission step for a player (BezgelorWorld.Zone.PlayerPaths.advance/3).
  defp apply_action(state, _key, {:path_mission, player, mission_id, step}, effect),
    do: effect.(state, {:path_mission, player, mission_id, step})

  # A battleground's winner (the map script): BezgelorWorld.Matching.Manager.
  defp apply_action(state, _key, {:match, :finish, {:pvp, winner, reason}}, _e) do
    BezgelorWorld.Matching.Manager.pvp_finished(
      {state.zone_id, state.instance_id},
      winner,
      reason
    )

    state
  end

  # The zone's instance is a group finder match and it is over (an expedition
  # script reporting its public event's end): BezgelorWorld.Matching.Manager.
  defp apply_action(state, _key, {:match, :finish, result}, _e) do
    BezgelorWorld.Matching.Manager.match_finished({state.zone_id, state.instance_id}, result)
    state
  end

  # The script is done: it unloads (its timers go with it).
  defp apply_action(state, key, {:finish}, effect), do: unload(state, key, effect)

  defp apply_action(state, key, {:log, level, message}, _e) do
    name = with %{name: name} <- Scripts.get(scripts(state), key), do: name
    Logger.log(level, "[Script] #{name}: #{message}", zone_id: state.zone_id)
    state
  end

  defp apply_action(_state, _key, action, _e) do
    raise ArgumentError, "unknown script action #{Actions.describe(action)}"
  end

  # -- action helpers ----------------------------------------------------------------------

  # A line the client looks up itself (ServerStoryTextUnit): its voice-over and its visual are the client's.
  defp talk(state, key, who, {:line, text_id}, _channel, range) when is_integer(text_id) do
    for guid <- units(state, key, who), {_name, position, heard?} <- speaker(state, guid) do
      data =
        encode(%World.ServerStoryTextUnit{
          text_id: text_id,
          unit_id: guid,
          text_bubble_range: range
        })

      for {pg, %{connection: conn} = info} <- state.player_info,
          %Entity{position: pp} <- [state.entities[pg]],
          Context.distance(pp, position) <= range,
          heard?.(pg, info),
          do: Connection.send_packet(conn, :server_story_text_unit, data)
    end

    state
  end

  defp talk(state, key, who, text, channel, range) do
    text = text(text)

    for guid <- units(state, key, who), {name, position, heard?} <- speaker(state, guid) do
      line = %ServerChat{
        channel_type: channel,
        from_name: name || "",
        text: text,
        unit_id: guid
      }

      data = encode(line)

      for {pg, %{connection: conn} = info} <- state.player_info,
          %Entity{position: pp} <- [state.entities[pg]],
          Context.distance(pp, position) <= range,
          heard?.(pg, info),
          do: Connection.send_packet(conn, :server_chat, data)
    end

    state
  end

  # Who says a line: its name, where it is, and who can hear it. A creature, or a player a script gives a line to (the
  # song of "Darkspur Karaoke": the recordings show it as "[NPC Say]" under the player's name).
  defp speaker(state, guid) do
    case {creature(state, guid), player_view(state, guid)} do
      {%{entity: e} = c, _} ->
        [{e.name, CreatureCombat.current_position(c, now()), &heard?(c, guid, &1, &2)}]

      {nil, %{name: name, position: position}} ->
        [{name, position, fn _, _ -> true end}]

      _ ->
        []
    end
  end

  # A unit's say and yell do not reach a player it is kept from: another player than the one it was
  # spawned for (`only_for`), or a player whose client is not sent it (`Zone.Instance.unseen?/2`).
  defp heard?(creature, guid, player_guid, info),
    do: CreatureView.shown_to?(creature, player_guid) and not Instance.unseen?(info, guid)

  defp text({:text_id, id}) do
    case BezgelorData.get_text(id) do
      {:ok, text} -> text
      _ -> ""
    end
  end

  defp text(text) when is_binary(text), do: text
  # A list of lines (a boss's pool of cries): one at random.
  defp text([_ | _] = lines), do: lines |> Enum.random() |> text()

  # Movement mode Free (ServerEntityCommand SetMode 3), as `CreatureCombat` tilts a unit in.
  @mode_free 3

  defp tipped?(opts),
    do: abs(Map.get(opts, :pitch, 0.0)) > 0.001 or abs(Map.get(opts, :roll, 0.0)) > 0.001

  defp spawn(state, key, creature_id, where, opts, effect) do
    count = Map.get(opts, :count, 1)
    positions = spawn_positions(state, key, where, count)

    # (`aboard:` a platform the script sent off with `rail:`; the positions are then relative to it)
    carrier = opts[:aboard] && state |> units(key, opts[:aboard]) |> List.first()

    Enum.reduce(positions, state, fn position, state ->
      # `ride`: a unit standing on a platform (its Creature2 id; Zone.Platforms), at its place on the parked platform's
      # deck: it stands where that place now is and the platform carries it (`spawn_def.riding`).
      riding =
        with cid when is_integer(cid) <- opts[:ride],
             [platform | _] <- platform_units(state, key, {:creature_id, cid}) do
          BezgelorWorld.Zone.Platforms.rider(
            state,
            platform,
            position,
            Map.get(opts, :yaw, 0.0) / 1,
            now()
          )
        else
          _ -> nil
        end

      {position, riding} =
        case riding do
          {now_at, riding} -> {now_at, riding}
          nil -> {position, nil}
        end

      relative = position
      position = if carrier, do: on_carrier(state, carrier, position), else: position
      {x, y, z} = if opts[:ground], do: stand_on_ground(state, position), else: position

      level =
        opts[:level] || owner_level(state, key) || captured_level(state, creature_id, position) ||
          any_level(creature_id, opts[:level_if_none])

      # As in InstanceHooks.spawn_def/2, include both stats on each EntityCreate.
      overrides =
        if(level, do: [%{stat_id: 10, value: level}], else: []) ++
          if(stand = opts[:stand_state],
            do: [%{stat_id: @stat_stand_state, value: stand}],
            else: []
          )

      spawn_def =
        %{
          creature_id: creature_id,
          position: [x, y, z],
          # (`pitch`: a unit tipped over, a hull breach lying on the floor; `roll`: turned about the way it looks)
          rotation:
            {Map.get(opts, :yaw, 0.0) / 1, Map.get(opts, :pitch, 0.0) / 1,
             Map.get(opts, :roll, 0.0) / 1}
        }
        # A unit placed tipped over is created in the Free movement mode (3): in the Walk mode the client
        # keeps it upright and applies the yaw alone (a tester saw the pitch of a hull breach ignored).
        |> then(&if(tipped?(opts), do: Map.put(&1, :mode, @mode_free), else: &1))
        |> then(&if(riding, do: Map.merge(&1, %{riding: riding, keep_height: true}), else: &1))
        |> then(
          &if(f = opts[:faction] || table_faction(creature_id, opts),
            do: Map.merge(&1, %{faction1: f, faction2: f}),
            else: &1
          )
        )
        |> then(
          &if(opts[:door],
            do: Map.put(&1, :entity_type, World.ServerEntityCreate.door_type()),
            else: &1
          )
        )
        # A creature spawned as it stood in a capture (an expedition's rooms):
        # its entity type, display and outfit.
        # `active_prop_id`: the prop of the client's own map the unit stands for (a door's gate,
        # ServerEntityCreate's WorldPlacement type 1); the client draws and animates that prop as the unit.
        # `socket_id`: the residence's plot it belongs to (`Housing.Plugs.plot_socket_id/2`), as a plug's own units have.
        # `keep_height`: sent at its own height (a console on a wall), not set down on the terrain.
        # `floor`: the height of the floor it is spawned on, a building's, where a flyer comes down (`Zone.CorpseFall`).
        # `corpse_ms`: how long its body lies there, where that is not the usual time.
        # `scale`: ServerEntityCreate's SetScale, on top of the Creature2 modelScale.
        |> then(
          &Map.merge(
            &1,
            Map.take(opts, [
              :entity_type,
              :display_info,
              :outfit_info,
              :birth,
              :active_prop_id,
              :socket_id,
              :quest_checklist_idx,
              :keep_height,
              :floor,
              :aggro_height,
              :floor_plan,
              :leash,
              :scale,
              :script_data,
              :far_view,
              :experience,
              :fight_of,
              :yields_at,
              :training_dummy,
              :keeps_wounds,
              :wears,
              :credit,
              :corpse_ms,
              :respawn_time_ms
            ])
          )
        )
        # A creature script's spawn is its owner's add: it drops no loot (`Zone.Loot`) unless it says `loot: true`.
        # Marked `add_of`, not `summon`: a SummonCreature spell's `summon` also changes how a unit fights
        # (`Zone.CreatureCombat`: a summon drawn as an object still fights; one with no attack still chases),
        # and a script's props and hazards keep fighting as before.
        |> then(
          &case {key, opts[:loot]} do
            {{:creature, owner, _module}, loot} when loot != true -> Map.put(&1, :add_of, owner)
            {_map, false} -> Map.put(&1, :no_loot, true)
            _ -> &1
          end
        )
        # `undying`: hit as any other unit, and never killed (`Zone.Creatures`).
        |> then(&if(opts[:undying], do: Map.put(&1, :undying, true), else: &1))
        # `only_for`: the player the unit is for, shown to no one else (`CreatureView.shown_to?/2`).
        |> then(&if(opts[:only_for], do: Map.put(&1, :only_for, opts[:only_for]), else: &1))
        |> then(&if(overrides == [], do: &1, else: Map.put(&1, :stat_overrides, overrides)))

      case Creatures.spawn_dynamic(state.zone_creatures, spawn_def) do
        {{:ok, guid}, cs} ->
          state = %{state | zone_creatures: cs}

          state =
            if carrier,
              do: Platforms.board(state, guid, carrier, relative, Map.get(opts, :yaw, 0.0) / 1),
              else: state

          state = send_off(state, guid, opts[:rail])

          state =
            put(state, Scripts.update(scripts(state), key, &tag_spawn(&1, opts[:tag], guid)))

          state = EventFoes.placed(state, guid)
          Logger.debug("[Script] Spawned #{creature_id} (#{guid}) at #{inspect(position)}")

          state =
            BezgelorWorld.Zone.PassThrough.index_spawned(state, guid, creature_id, {x, y, z})

          # `gated`: kept from the players whose quest log does not meet its creature's gate (`VisibilityGates.gate/1`).
          state =
            if opts[:gated], do: effect.(state, {:gate_spawned, guid, creature_id}), else: state

          state = effect.(state, {:introduce_creature, guid})
          state = inherit_offense(state, key, guid, creature_id, opts)
          state = inherit_difficulty(state, key, guid, opts)
          state = attach_creature(state, guid, creature_id, effect)

          state =
            case player_view_of_creature(state, guid) do
              nil -> state
              view -> fire_type(state, :map, :on_add_to_map, [view], effect)
            end

          case opts[:aggro] do
            {:players, players} -> attack(state, guid, nearest_player(state, guid, players))
            aggro when aggro in [nil, false] -> state
            _ -> aggro_spawn(state, key, guid)
          end

        {{:error, reason}, _cs} ->
          Logger.warning("[Script] Spawn of #{creature_id} failed: #{inspect(reason)}",
            zone_id: state.zone_id
          )

          state
      end
    end)
  end

  # `rail:` the spawned unit runs that spline of the client's (`Zone.Platforms.start/5`).
  defp send_off(state, _guid, nil), do: state
  defp send_off(state, guid, spline_id) when is_integer(spline_id), do: send_off(state, guid, {spline_id, :once})

  defp send_off(state, guid, {spline_id, how}) do
    case Platforms.start(state, guid, spline_id, now(), how) do
      {:ok, state} ->
        state

      :error ->
        Logger.warning("[Script] No spline #{spline_id} for the platform #{guid}",
          zone_id: state.zone_id
        )

        state
    end
  end

  defp on_carrier(state, carrier, relative) do
    case Platforms.get(state, carrier) do
      nil -> relative
      platform -> Platforms.to_world(platform, now(), relative)
    end
  end

  # An attack a boss throws from an invisible unit is the boss's: the unit casts it with the boss's offensive stats
  # when the boss itself hits at full strength (no encounter `damage_scale` below 1 on it). Retail Flame Waves hit for
  # Gromka's numbers (about 900 a tick at level 10, retail footage), not the invisible unit's (241); Iruki's Meteor Fire
  # and Trogun's Exanite Shards do too. A unit the client gives a rank of its own keeps its stats (`stand_in?/1`): that
  # rank is the boss's for most of them (Trogun's Fissure, Mordechai's Kinetic Orb, Bev-O-Rage's Spark).
  # Which units: every encounter's `hazard` and a script's spawn with `inherit_stats: true`. A boss whose encounter data
  # sets `helpers_inherit` (script flag, Protogames Academy) lends them to all it spawns without a rank, too.
  # A spawn's `stats_of: guid` names the creature whose offensive stats it casts with, whoever spawned it: a map
  # script's unit thrown for a boss (the Ruins of Kel Voreth's Exanite Shards hit for Trogun's numbers, 1.4k on
  # normal, a community tester's retail log). `stats_of: [Creature2 ids]`: the first of them that stands in the zone.
  # Opt-in: only a spawn that names one.
  defp inherit_offense(state, key, guid, creature_id, %{stats_of: [_ | _] = ids} = opts) do
    source =
      Enum.find_value(ids, fn id ->
        Enum.find_value(state.zone_creatures.creatures, fn {source, %{entity: entity}} ->
          if entity.creature_id == id, do: source
        end)
      end)

    if source,
      do: inherit_offense(state, key, guid, creature_id, %{opts | stats_of: source}),
      else: state
  end

  defp inherit_offense(state, _key, guid, _creature_id, %{stats_of: source})
       when is_integer(source) do
    case creature(state, source) do
      %{entity: %{creature_id: cid} = source_entity} when is_integer(cid) ->
        own = Map.get(source_entity, :properties) || %{}
        base = BezgelorWorld.CreatureProperties.properties(cid, source_entity.level || 1)

        copied =
          Map.new(@offensive_properties, fn p -> {p, Map.get(own, p) || base[p] || 0.0} end)

        update_creatures(state, [guid], fn c ->
          %{
            c
            | entity:
                Map.put(
                  c.entity,
                  :properties,
                  Map.merge(Map.get(c.entity, :properties) || %{}, copied)
                )
          }
        end)

      _ ->
        state
    end
  end

  defp inherit_offense(state, key, guid, creature_id, opts) do
    with true <- opts[:inherit_stats] == true or rankless?(creature_id),
         owner when is_integer(owner) <- owner_of(state, key),
         %{} = owner_state <- creature(state, owner),
         true <-
           helpers_inherit?(owner_state) or
             (opts[:inherit_stats] == true and stand_in?(creature_id)),
         %{entity: %{creature_id: owner_cid} = owner_entity} when is_integer(owner_cid) <-
           owner_state,
         level = owner_entity.level || 1,
         own = Map.get(owner_entity, :properties) || %{},
         base = BezgelorWorld.CreatureProperties.properties(owner_cid, level),
         true <- full_strength?(own, base) do
      copied = Map.new(@offensive_properties, fn p -> {p, Map.get(own, p) || base[p] || 0.0} end)

      update_creatures(state, [guid], fn c ->
        %{
          c
          | entity:
              Map.put(
                c.entity,
                :properties,
                Map.merge(Map.get(c.entity, :properties) || %{}, copied)
              )
        }
      end)
    else
      _ -> state
    end
  end

  # A unit an encounter's creature spawns (a hazard caster, Wrathbone's rock and shards, adds) is in the
  # same content: it takes the owner's difficulty (script flag `difficulty`, 0 normal, 1 veteran), which
  # the Difficulty prerequisite (type 143, Spell.Prerequisite) of its spells' rows asks for. Without it the
  # rows gated by difficulty did nothing: Seek-N-Slaughter's Homing Missile (76304) and Wrathbone's Magma
  # Rock and Shards (77003, 77006) hit nobody (Protogames Academy playtest, 2026-12-09). A difficulty the
  # script set on the unit itself stays. Opt-in: an owner with `helpers_inherit` passes it on (with the flag
  # itself, so a rock's shards take it too), and every encounter's `hazard` takes it (`inherit_difficulty: true`:
  # Octog's Ink Bomb, Rayna's Smoldering and Laveka's Dark Fireball hit nobody without it); elsewhere a
  # spawned unit's difficulty-gated rows stay as they were (Skullcano's Molten Torrent beams, review of
  # 2026-12-12).
  defp inherit_difficulty(state, key, guid, opts) do
    with owner when is_integer(owner) <- owner_of(state, key),
         %{} = owner_state <- creature(state, owner),
         lends_all? = helpers_inherit?(owner_state),
         true <- lends_all? or opts[:inherit_difficulty] == true,
         d when is_integer(d) <-
           get_in(owner_state, [Access.key(:script_flags, %{}), :difficulty]) do
      update_creatures(state, [guid], fn c ->
        flags = Map.get(c, :script_flags) || %{}
        flags = if lends_all?, do: Map.put(flags, :helpers_inherit, true), else: flags
        flags = if is_integer(flags[:difficulty]), do: flags, else: Map.put(flags, :difficulty, d)
        Map.put(c, :script_flags, flags)
      end)
    else
      _ -> state
    end
  end

  defp helpers_inherit?(creature_state),
    do: get_in(creature_state, [Access.key(:script_flags, %{}), :helpers_inherit]) == true

  # Is script `key` the creature's own, and the creature in combat?
  defp fights_by_itself?({:creature, guid, _module}, %{entity: %{guid: guid}, ai: %{state: :combat}}), do: true
  defp fights_by_itself?(_key, _creature_state), do: false

  # No damage-dealt multiplier (141-143) below the creature's own: `set_damage_scale` has not
  # tuned it down.
  defp full_strength?(own, base) do
    Enum.all?(@damage_dealt_properties, fn p ->
      case Map.get(own, p) do
        v when is_number(v) -> v >= (base[p] || 1.0) * 0.999
        _ -> true
      end
    end)
  end

  # Is the unit there only to cast? One without a rank of its own (Creature2 difficulty 0) or with the lowest (1), and
  # the invisible unit our world bosses throw from: "Kraggar Cloud" (26762) has a rank for Kraggar's own clouds, and
  # the client's rows for the others' attacks name units without one (Spell4Base creature2IdPositionalAoe 16623, 36800).
  @thrower 26_762
  defp stand_in?(@thrower), do: true

  defp stand_in?(creature_id) do
    case BezgelorData.Store.get(:creatures, creature_id) do
      {:ok, c} -> (c[:difficulty_id] || 0) <= 1
      _ -> false
    end
  end

  defp rankless?(creature_id) do
    case BezgelorData.Store.get(:creatures, creature_id) do
      {:ok, c} -> (c[:difficulty_id] || 0) == 0
      _ -> false
    end
  end

  # A creature spawned without a faction takes its Creature2 factionId (a
  # boss's adds are hostile Pell, 586); doors and portals keep the default.
  defp table_faction(creature_id, opts) do
    if opts[:door] || opts[:entity_type] not in [nil, 0],
      do: nil,
      else: BezgelorWorld.CreatureProperties.faction(creature_id)
  end

  defp hazard_tag?({name, n}) when is_atom(name) and is_integer(n),
    do: String.starts_with?(Atom.to_string(name), "hazard_")

  defp hazard_tag?(_tag), do: false

  defp tag_spawn(instance, nil, _guid), do: instance

  defp tag_spawn(instance, tag, guid),
    do: %{instance | spawned: Map.update(instance.spawned, tag, [guid], &(&1 ++ [guid]))}

  # Forget spawned unit ids that are gone (despawned, or a script spawn's corpse removed), and an encounter's
  # one-unit hazard tags (`{:hazard_<i>, n}`, a new one per hazard) once their unit is gone.
  defp prune_spawned(state) do
    creatures = state.zone_creatures.creatures

    put(
      state,
      # (most of a continent's scripts have spawned nothing)
      Enum.reduce(for({key, %{spawned: spawned}} when spawned != %{} <- scripts(state).instances, do: key), scripts(state), fn key, s ->
        Scripts.update(s, key, fn i ->
          %{
            i
            | spawned:
                i.spawned
                |> Map.new(fn {tag, guids} ->
                  {tag, Enum.filter(guids, &Map.has_key?(creatures, &1))}
                end)
                |> Map.reject(fn {tag, guids} -> guids == [] and hazard_tag?(tag) end)
          }
        end)
      end)
    )
  end

  defp spawn_positions(_state, _key, {x, y, z} = position, count)
       when is_number(x) and is_number(y) and is_number(z),
       do: List.duplicate(position, count)

  # A list of positions: one creature on each (a boss's cages, an event's sphere lanes).
  defp spawn_positions(_state, _key, [{x, y, z} | _] = positions, _count)
       when is_number(x) and is_number(y) and is_number(z),
       do: positions

  defp spawn_positions(state, key, :self, count),
    do: spawn_positions(state, key, {:around, :self, 0.0}, count)

  # A unit that cannot be found (no guid, or a guid with no position: an owner that left the map while its script
  # still runs) spawns nothing.
  defp spawn_positions(state, key, {:around, who, radius}, count),
    do: spawn_positions(state, key, {:around, who, radius, 0.0}, count)

  # (`{:around, who, radius, angle}`: the ring turned by `angle` radians, so that spawns of one creature each
  # stand apart instead of all at the ring's first point)
  defp spawn_positions(state, key, {:around, who, radius, offset}, count) do
    with guid when guid != nil <- one(state, key, who),
         {cx, cy, cz} <- unit_position(state, guid) do
      for i <- 0..(count - 1) do
        angle = offset + 2 * :math.pi() * i / max(count, 1)
        {cx + radius * :math.cos(angle), cy, cz + radius * :math.sin(angle)}
      end
    else
      _ -> []
    end
  end

  # `ground: true`: a unit placed on a ring round an anchor stands on the terrain under its own point.
  # The ring keeps the anchor's height, so on sloping ground a point can lie under the surface (a holdout
  # attacker 2.6 m down in Chua Augmentation Gone Wrong, out of sight and out of reach). Where the map has
  # no terrain, or its height is more than `@ground_snap` m from the point's (a cliff, a cave), the height stays.
  @ground_snap 10.0

  defp stand_on_ground(state, {x, y, z}) do
    case BezgelorData.Terrain.height_at(state.zone_id, x, z) do
      h when is_number(h) and abs(h - y) <= @ground_snap -> {x, h * 1.0, z}
      _ -> {x, y, z}
    end
  end

  # (its owner's tank, not the pet the owner may be fighting: `Creatures.tank/3`)
  defp aggro_spawn(state, key, guid) do
    target =
      Creatures.tank(state.zone_creatures, owner_of(state, key), state.player_info) ||
        nearest_player(state, guid, Map.keys(state.player_info))

    attack(state, guid, target)
  end

  # The nearest to `guid` of `players` who is alive and past the loading screen, or nil.
  defp nearest_player(state, guid, players) do
    position = unit_position(state, guid)

    players
    |> Enum.filter(&match?(%Entity{health: h} when is_integer(h) and h > 0, state.entities[&1]))
    |> Enum.reject(&BezgelorWorld.Zone.Arrival.arriving?(state.player_info[&1]))
    |> Enum.min_by(&Context.distance(state.entities[&1].position, position), fn -> nil end)
  end

  defp attack(state, _guid, nil), do: state

  defp attack(state, guid, target),
    do: %{
      state
      | zone_creatures: Creatures.enter_combat(state.zone_creatures, guid, target, now())
    }

  defp despawn(state, guid, effect) do
    if Map.has_key?(state.zone_creatures.creatures, guid) do
      view = player_view_of_creature(state, guid)

      # A player seated in the unit gets down before it goes (Instance `release_riders/2`).
      state = effect.(state, {:release_riders, guid})

      state = detach_creature(state, guid, effect)

      state =
        if view, do: fire_type(state, :map, :on_remove_from_map, [view], effect), else: state

      Logger.debug("[Script] Despawned #{guid}")

      prune_spawned(%{
        state
        | zone_creatures: Creatures.remove(state.zone_creatures, guid),
          creature_casters: Map.delete(state.creature_casters, guid)
      })
    else
      state
    end
  end

  # A creature casts: it faces the target (the telegraphs are placed facing
  # it) and stands for the cast time and channel.
  # What `{:apply_aura, who, spell, caster, opts}` adds to the cast: the spell it is a proxy of
  # (`parent:`), the unit it comes from (`origin:`, `%{guid, position}`) and where a Subdue drops the
  # weapon (`subdue_at:`).
  defp aura_cast_extra(state, key, opts) do
    parent =
      case opts[:parent] do
        id when is_integer(id) and id > 0 -> %{parent_spell4_id: id, root_spell4_id: id}
        _ -> %{}
      end

    origin =
      with ref when ref != nil <- opts[:origin],
           guid when is_integer(guid) <- one(state, key, ref),
           {_, _, _} = position <- unit_position(state, guid) do
        %{origin_unit: %{guid: guid, position: position}}
      else
        _ -> %{}
      end

    # (`subdue_at:` where a Subdue the cast lands drops the weapon, Zone.SubdueHooks)
    at =
      case opts[:subdue_at] do
        {_, _, _} = at -> %{subdue_at: at}
        _ -> %{}
      end

    # (`skip_proxies:` the proxies it leaves to the script, as a cast's)
    skip = if is_list(opts[:skip_proxies]), do: %{skip_proxies: opts[:skip_proxies]}, else: %{}
    # (`hold_finish_ms:` its Finish held that long after its last execution, as a cast's)
    skip =
      if is_integer(opts[:hold_finish_ms]),
        do: Map.put(skip, :hold_finish_ms, opts[:hold_finish_ms]),
        else: skip

    # (`keep_cast:` a cast the creature has under way goes on, its facing held)
    skip = if opts[:keep_cast], do: Map.put(skip, :keep_cast, true), else: skip

    parent |> Map.merge(origin) |> Map.merge(at) |> Map.merge(skip)
  end

  # `fn x, z, fallback_y -> y end`: the terrain height of the world's map under {x, z}, else `fallback_y`.
  defp patrol_ground(world_id) do
    case BezgelorData.Terrain.map_name(world_id) do
      nil -> nil
      map -> fn x, z, y -> BezgelorData.Terrain.height(map, x, z) || y end
    end
  end

  defp creature_cast(state, guid, spell4_id, target_guid, effect, extra \\ %{}) do
    case creature(state, guid) do
      %{ai: %{state: ai_state}} = c when ai_state != :dead ->
        now = now()
        position = CreatureCombat.current_position(c, now)

        yaw =
          case target_guid && target_guid != guid && unit_position(state, target_guid) do
            # (A target at its own place gives no direction to turn to: the rider a cannon fires, Cannonball.)
            {_, _, _} = tp when tp != position -> BezgelorCore.Telegraph.angle_to(position, tp)
            _ -> elem(c.entity.rotation || {0.0, 0.0, 0.0}, 0)
          end

        # A cast on itself turns nothing: the unit keeps the pitch a script gave it (`{:face, ...}`).
        {pitch, roll} =
          case {target_guid && target_guid != guid, c.entity.rotation} do
            {false, {_, p, r}} -> {p, r}
            {nil, {_, p, r}} -> {p, r}
            _ -> {0.0, 0.0}
          end

        # A unit placed tipped over (created in the Free mode) keeps the way it was placed: a hull breach
        # pulling its victim does not turn to it. Nor does a thing whose script says so (`keep_rotation:`).
        {keep_rotation?, extra} = Map.pop(extra, :keep_rotation, false)

        {yaw, pitch, roll} =
          if keep_rotation? or get_in(c, [Access.key(:spawn_def, %{}), :mode]) == @mode_free,
            do: c.entity.rotation || {0.0, 0.0, 0.0},
            else: {yaw, pitch, roll}

        # (`stand_ms:` a script that holds the caster longer than its cast bar: Grond's Thrash, a
        # Multiphase spell without a cast time, which the caster would otherwise walk through)
        {stand_ms, extra} = Map.pop(extra, :stand_ms, 0)

        # (`stand: :phases`: it stands until the spell's last phase, when they outlast its bar: Wrathbone's Flame Breath)
        busy =
          if Map.get(extra, :stand) == :phases,
            do: max(spell_busy_ms(spell4_id), phases_ms(spell4_id)),
            else: spell_busy_ms(spell4_id)

        busy = max(busy, stand_ms)

        # A proxy of a cast the creature has under way (`parent:`, Wrathbone's Instability on his Flamelings) is part of
        # that cast: the caster keeps its facing and stays busy as long as the parent does. So does one that is to leave
        # a cast under way alone (`keep_cast:`, the Failed Experiment growing in its Rumbleclaw).
        {keep?, extra} = Map.pop(extra, :keep_cast, false)
        until = Map.get(c, :casting_until)

        state =
          if Map.has_key?(extra, :parent_spell4_id) or (keep? and is_integer(until) and until > now + busy),
            do: state,
            else:
              update_creatures(state, [guid], fn c ->
                c
                |> put_in([:entity, Access.key(:rotation)], {yaw / 1, pitch, roll})
                |> Map.put(:casting_until, now + busy)
                |> then(
                  &if(stand_ms > 0, do: Map.put(&1, :stand_until, now + stand_ms), else: &1)
                )
              end)

        # The target's position: telegraphs that land on the target are placed there.
        target_position =
          if target_guid && target_guid != guid, do: unit_position(state, target_guid)

        request =
          %{spell4_id: spell4_id, target_id: target_guid || 0, user_initiated: false}
          |> Map.merge(Map.delete(extra, :stand))
          |> then(
            &if(target_position, do: Map.put(&1, :target_position, target_position), else: &1)
          )

        effect.(state, {:creature_cast, guid, request})

      _ ->
        state
    end
  end

  # The phases of a Multiphase spell, summed (a creature told to stand for its phases, `stand: :phases`).
  defp phases_ms(spell4_id),
    do:
      spell4_id
      |> BezgelorData.Store.get_spell_phases()
      |> Enum.map(&(Map.get(&1, :phaseDelay, 0) || 0))
      |> Enum.sum()

  # How long a creature stands for a spell: its cast bar (a channel's max time, else the cast
  # time; the channel columns of a spell that does not channel are not read, #293), but not
  # the phases of a Multiphase spell without a cast time, or its NpcExecutionDelay when longer
  # (`CastMethod.stand_ms/1`).
  defp spell_busy_ms(spell4_id) do
    case BezgelorData.Store.get(:spells, spell4_id) do
      {:ok, spell} -> BezgelorWorld.Spell.CastMethod.stand_ms(spell)
      _ -> 0
    end
  end

  # A script's public event action: the event itself is BezgelorWorld.Zone.PublicEvents
  # (packets, members, objectives); its transitions come back through
  # public_event_transitions/4 as script hooks.
  defp public_event(state, key, op, event_id, arg, effect) do
    Logger.debug("[Script] #{inspect(key)} public event #{event_id} #{op} #{inspect(arg)}")

    :telemetry.execute([:bezgelor, :script, :public_event], %{count: 1}, %{
      event_id: event_id,
      op: op,
      zone_id: state.zone_id
    })

    BezgelorWorld.Zone.PublicEvents.script_op(state, op, event_id, arg, effect)
  end

  @doc """
  A public event changed (`BezgelorWorld.Zone.PublicEvents`): the event's
  scripts load when it starts and hear `on_public_event_status`,
  `on_objective_status`, `on_public_event_phase` and `on_vote_finished`; map
  scripts hear `on_public_event_objective(event_id, objective_id, status, count)`
  and `on_public_event_vote(event_id, vote_id, winner)`; when it finishes, map
  scripts hear `on_public_event_finish(event_id, result)` and the event's
  scripts unload.
  """
  def public_event_transitions(state, _event_id, [], _effect), do: state

  def public_event_transitions(state, event_id, transitions, effect) do
    Enum.reduce(transitions, state, fn t, state ->
      case t do
        {:started} ->
          state =
            Enum.reduce(
              Scripts.bindings(scripts(state), :public_event, event_id),
              state,
              fn {module, args}, state ->
                load(
                  state,
                  {:public_event, event_id, module},
                  :public_event,
                  module,
                  args,
                  event_id,
                  effect
                )
              end
            )

          state = fire_event_scripts(state, event_id, :on_public_event_status, [:active], effect)
          fire_event_unit_scripts(state, event_id, :on_public_event_status, [:active], effect)

        {:objective, objective_id, status, count} ->
          state =
            fire_type(
              state,
              :map,
              :on_public_event_objective,
              [event_id, objective_id, status, count],
              effect
            )

          fire_event_scripts(state, event_id, :on_objective_status, [objective_id, count], effect)

        {:phase, phase} ->
          fire_event_scripts(state, event_id, :on_public_event_phase, [phase], effect)

        {:vote, vote_id, winner} ->
          state =
            fire_type(state, :map, :on_public_event_vote, [event_id, vote_id, winner], effect)

          fire_event_scripts(state, event_id, :on_vote_finished, [vote_id, winner], effect)

        {:finished, result} ->
          state = fire_event_scripts(state, event_id, :on_public_event_status, [result], effect)

          state =
            fire_event_unit_scripts(state, event_id, :on_public_event_status, [result], effect)

          state = fire_type(state, :map, :on_public_event_finish, [event_id, result], effect)

          Enum.reduce(event_script_keys(state, event_id), state, &unload(&2, &1, effect))

        _ ->
          state
      end
    end)
  end

  defp event_script_keys(state, event_id),
    do: for({:public_event, ^event_id, _} = k <- Map.keys(scripts(state).instances), do: k)

  defp fire_event_scripts(state, event_id, hook, args, effect),
    do: Enum.reduce(event_script_keys(state, event_id), state, &fire(&2, &1, hook, args, effect))

  # The event's units hear it too, through their own creature scripts: a Snowtron the festival stood in
  # the ring before the event began is claimed, not spawned (`PublicEvent.twin/3`), so its script has to
  # hear the start and the end of the run it belongs to (the Snowtron Smash's five minutes).
  defp fire_event_unit_scripts(state, event_id, hook, args, effect) do
    guids =
      case BezgelorWorld.Zone.PublicEvents.get(state).events[event_id] do
        nil -> []
        event -> for {guid, _unit} <- event.units, do: guid
      end

    Enum.reduce(guids, state, fn guid, state ->
      Enum.reduce(
        Scripts.creature_keys(scripts(state), guid),
        state,
        &fire(&2, &1, hook, args, effect)
      )
    end)
  end

  @doc "Spawn a creature for another zone system (public events): `{state, guid | nil}`."
  def spawn_unit(state, creature_id, position, opts, effect) do
    before = state.zone_creatures.creatures

    state =
      spawn(
        state,
        {:system, :public_event},
        creature_id,
        position,
        Map.put(opts, :count, 1),
        effect
      )

    # The unit's own script may have spawned more as it loaded (a plug's controller lays out its piles): the unit is
    # the first made of its kind.
    guid =
      Enum.find_value(Creatures.units_among(state.zone_creatures, [creature_id]), fn {guid, _} ->
        if not Map.has_key?(before, guid), do: guid
      end)

    {state, guid}
  end

  @doc """
  Give a creature another zone system spawned a maximum health, at full health, and `damage` times its own hits (as an
  encounter's tuning does: `{:set_max_health, ...}`, `{:set_damage_scale, ...}`).
  """
  def scale_unit(state, guid, max_health, damage, effect) do
    key = {:system, :public_event}

    state
    |> then(&apply_action(&1, key, {:set_max_health, guid, max_health}, effect))
    |> then(&apply_action(&1, key, {:set_damage_scale, guid, damage}, effect))
  end

  @doc "A creature another zone system spawned drops no loot (the flag `no_loot`, `BezgelorWorld.Zone.Loot`)."
  def no_loot(state, guid, effect),
    do:
      apply_action(state, {:system, :public_event}, {:set_flags, guid, %{no_loot: true}}, effect)

  @doc "Remove a creature another zone system spawned."
  def despawn_unit(state, guid, effect), do: despawn(state, guid, effect)

  @doc """
  Remove a creature another zone system spawned, with the units its scripts brought (`{:spawn, ...}` with a `tag`)
  that still stand, and what those brought in their turn: a housing plug that is taken away.
  """
  def despawn_brood(state, guid, effect) do
    brought =
      for key <- Scripts.creature_keys(scripts(state), guid),
          %{spawned: spawned} <- [Scripts.get(scripts(state), key)],
          {_tag, units} <- spawned,
          unit <- units,
          uniq: true,
          do: unit

    Enum.reduce(brought, despawn(state, guid, effect), &despawn_brood(&2, &1, effect))
  end

  # -- cinematics --------------------------------------------------------------------------

  defp play_cinematic(state, guid, module) do
    s = scripts(state)
    queue = Map.get(s.cinematics, guid, %{current: nil, queue: []})
    now = now()

    busy? =
      case queue.current do
        {_m, started, duration} -> now < started + duration + @cinematic_grace_ms
        nil -> false
      end

    if busy? do
      put(state, %{
        s
        | cinematics: Map.put(s.cinematics, guid, %{queue | queue: queue.queue ++ [module]})
      })
    else
      case {state.player_info[guid], state.entities[guid]} do
        {%{connection: conn} = info, %Entity{} = e} ->
          viewer = viewer(state, guid, e, info)
          cinematic = module.build(viewer)

          for packet <- Cinematic.packets(cinematic, viewer),
              do: Connection.send_packet(conn, packet.__struct__.opcode(), encode(packet))

          Logger.info("[Script] Playing cinematic #{module.name()} for player #{guid}",
            zone_id: state.zone_id
          )

          :telemetry.execute([:bezgelor, :script, :cinematic], %{count: 1}, %{
            cinematic: module.name(),
            zone_id: state.zone_id
          })

          put(state, %{
            s
            | cinematics:
                Map.put(s.cinematics, guid, %{queue | current: {module, now, cinematic.duration}})
          })

        _ ->
          state
      end
    end
  end

  defp viewer(state, guid, %Entity{} = e, info) do
    character = Map.get(info, :character, %{})

    %{
      guid: guid,
      position: e.position,
      faction: Map.get(character, :faction_id),
      race: Map.get(character, :race),
      visible_creature: fn creature_id ->
        state.zone_creatures
        |> Creatures.in_range(e.position, @visible_range, true, now())
        |> Enum.filter(&(&1.entity.creature_id == creature_id))
        |> Enum.min_by(&Context.distance(&1.entity.position, e.position), fn -> nil end)
        |> case do
          nil -> nil
          c -> c.entity.guid
        end
      end
    }
  end

  # -- references ------------------------------------------------------------------------

  defp owner_of(state, key),
    do: with(%{owner: owner} <- Scripts.get(scripts(state), key), do: owner)

  # A creature script's adds fight at its level unless the spawn says otherwise (a scripted
  # spawn has no captured Level stat; the template's placeholder is a random level for
  # tiers above 4: a boss's Gusts and Twisters were level 1-50). Map scripts name theirs.
  # The level the zone's captured spawns of this creature stand at (their Level stat), the
  # nearest one's when they differ. A unit an event or a script spawns again (the Megatech
  # Warbot of The Last Resistance, Creature2 31792, whose row allows levels 1 to 50) stood at
  # a random level in its row's range without it: a level 6 Warbot came back at level 24 or 44.
  defp captured_level(state, creature_id, {x, y, z}) do
    state.zone_creatures
    |> Creatures.units_among([creature_id])
    |> Enum.flat_map(fn
      {_guid, %{spawn_def: spawn_def, spawn_position: {sx, sy, sz}}} ->
        case captured_level_stat(spawn_def) do
          nil -> []
          level -> [{(sx - x) ** 2 + (sy - y) ** 2 + (sz - z) ** 2, level}]
        end

      _ ->
        []
    end)
    |> Enum.min_by(&elem(&1, 0), fn -> {nil, nil} end)
    |> elem(1)
  end

  # An event's own unit whose row allows nearly any level (Vitara Elemental, Creature2 49949: 1 to 99) and which has no
  # captured spawn stands at the event's level, not at a random one of its row's.
  @any_level_span 40

  defp any_level(creature_id, level) when is_integer(level) do
    case BezgelorData.Store.get_creature_full(creature_id) do
      {:ok, %{minLevel: lo, maxLevel: hi}}
      when is_integer(lo) and is_integer(hi) and hi - lo >= @any_level_span ->
        level |> max(lo) |> min(hi)

      _ ->
        nil
    end
  end

  defp any_level(_creature_id, _level), do: nil

  # A captured spawn's Level stat; a unit spawned at run time (respawn time 0) is not one.
  defp captured_level_stat(%{respawn_time_ms: ms} = spawn_def) when is_integer(ms) and ms > 0 do
    Enum.find_value(spawn_def[:stat_overrides] || [], fn
      %{stat_id: 10, value: level} when level > 0 -> trunc(level)
      _ -> nil
    end)
  end

  defp captured_level_stat(_spawn_def), do: nil

  defp owner_level(state, key) do
    with guid when is_integer(guid) <- owner_of(state, key),
         %{entity: %{level: level}} when is_integer(level) and level > 0 <- creature(state, guid) do
      level
    else
      _ -> nil
    end
  end

  # WorldLocation2 `id` on the deck of the platform `platform` names, as it was while the platform was parked: the
  # location (world, position, rotation) of that place on the platform now (`Zone.Platforms.carried/3`).
  # (`ahead_ms`: where that place will be so much later, for a unit that only gets there then)
  defp on_platform(state, key, {:on_platform, platform, id}),
    do: on_platform(state, key, {:on_platform, platform, id, 0})

  defp on_platform(state, key, {:on_platform, platform, id, ahead_ms}) do
    loc =
      case BezgelorProtocol.Teleport.world_location(id) do
        {:ok, loc} -> loc
        :error -> raise ArgumentError, "unknown WorldLocation2 #{id}"
      end

    with [guid | _] <- platform_units(state, key, platform),
         %{} = p <- BezgelorWorld.Zone.Platforms.get(state, guid) do
      %{position: position, turned: turned} =
        BezgelorWorld.Zone.Platforms.carried(p, now() + ahead_ms, loc.position)

      {yaw, pitch, roll} = loc.rotation
      %{loc | position: position, rotation: {yaw + turned, pitch, roll}}
    else
      _ -> loc
    end
  end

  # The platform units `who` names: a creature id names the zone's platforms of that creature (they have no AI).
  defp platform_units(state, _key, {:creature_id, id}) do
    for c <- Creatures.list(state.zone_creatures),
        c.entity.creature_id == id,
        Map.has_key?(Map.get(state, :platforms) || %{}, c.entity.guid),
        do: c.entity.guid
  end

  defp platform_units(state, key, who), do: units(state, key, who)

  # Every unit id a reference names.
  defp units(state, key, who) do
    case who do
      :self ->
        List.wrap(owner_of(state, key)) |> Enum.filter(&is_integer/1)

      :target ->
        List.wrap(target_of(state, owner_of(state, key)))

      guid when is_integer(guid) ->
        [guid]

      {:spawned, tag} ->
        case Scripts.get(scripts(state), key) do
          %{spawned: sp} ->
            sp
            |> Map.get(tag, [])
            |> Enum.filter(&Map.has_key?(state.zone_creatures.creatures, &1))

          _ ->
            []
        end

      {:creature_id, id} ->
        for c <- Creatures.list(state.zone_creatures),
            c.entity.creature_id == id,
            c.ai.state != :dead,
            do: c.entity.guid

      {:alive, inner} ->
        # Not the corpses: a creature killed by this very hit is dead before its own death hooks have run.
        for guid <- units(state, key, inner),
            match?(%{ai: %{state: ai}} when ai != :dead, state.zone_creatures.creatures[guid]),
            do: guid

      :players ->
        Map.keys(state.player_info)

      {:players_in_range, r} ->
        players_in_range(state, owner_of(state, key), r)

      list when is_list(list) ->
        Enum.flat_map(list, &units(state, key, &1))

      %{guid: guid} ->
        [guid]

      nil ->
        []
    end
  end

  defp one(state, key, who), do: state |> units(key, who) |> List.first()

  # `{:hide_from, player, who}` / `{:show_to, player, who}`: each unit of `who` leaves (or comes back
  # into) each player's view, for them alone.
  defp per_viewer(state, key, player, who, kind, effect) do
    for(p <- units(state, key, player), unit <- units(state, key, who), do: {p, unit})
    |> Enum.reduce(state, fn {p, unit}, state -> effect.(state, {kind, p, unit}) end)
  end

  defp target_of(state, guid) when is_integer(guid) do
    case state.zone_creatures.creatures[guid] do
      %{ai: %{target_guid: t}} when is_integer(t) -> t
      _ -> nil
    end
  end

  defp target_of(_state, _guid), do: nil

  defp players_in_range(state, guid, range) when is_integer(guid) do
    center = unit_position(state, guid)

    for {pg, _} <- state.player_info,
        %Entity{position: pp, health: h} <- [state.entities[pg]],
        (h || 0) > 0,
        center != nil and Context.distance(pp, center) <= range,
        do: pg
  end

  defp players_in_range(_state, _guid, _range), do: []

  defp unit_position(state, guid) do
    case state.entities[guid] do
      %Entity{position: p} ->
        p

      nil ->
        case Creatures.get(state.zone_creatures, guid, now()) do
          %{entity: %{position: p}} -> p
          nil -> nil
        end
    end
  end

  defp creature(state, guid), do: Creatures.get(state.zone_creatures, guid, now())

  defp update_creatures(state, guids, fun),
    do: %{
      state
      | zone_creatures: Enum.reduce(guids, state.zone_creatures, &Creatures.update(&2, &1, fun))
    }

  @doc "The player as the scripts are given them, or nil."
  @spec player_view(map(), non_neg_integer()) :: map() | nil
  def player_view(state, guid) do
    with %{} = info <- state.player_info[guid],
         %Entity{} = e <- state.entities[guid],
         do: Context.player_view(e, info)
  end

  defp player_view_of_creature(state, guid) do
    case creature(state, guid) do
      %{entity: _} = c -> Context.creature_view(c)
      nil -> nil
    end
  end

  # -- packets ---------------------------------------------------------------------------

  defp send_packet(state, guid, %module{} = packet) do
    with %{connection: conn} <- state.player_info[guid],
         do: Connection.send_packet(conn, module.opcode(), encode(packet))
  end

  defp to_viewers(guid, %module{} = packet) do
    case CreatureViewers.viewers(guid) do
      [] ->
        :ok

      viewers ->
        data = encode(packet)
        Enum.each(viewers, &Connection.send_packet(&1, module.opcode(), data))
    end
  end

  # A cinematic for a unit's visual effect ends the cutscene a client is showing (a Notify adds an end to the one that
  # runs), so one on a creature stays with the players near enough to have it. By distance, not by `CreatureViewers`: a
  # client is counted there only once it was sent the creature, too late for an effect that comes with the spawn.
  defp send_effect(state, guid, packets) do
    encoded = for {opcode, packet} <- packets, do: {opcode, encode(packet)}

    for conn <- effect_viewers(state, guid),
        {opcode, data} <- encoded,
        do: Connection.send_packet(conn, opcode, data)
  end

  defp effect_viewers(state, guid) do
    case creature(state, guid) do
      nil ->
        for {_pg, %{connection: conn}} <- state.player_info, do: conn

      c ->
        position = CreatureCombat.current_position(c, now())

        for {pg, %{connection: conn}} <- state.player_info,
            %Entity{position: pp} <- [state.entities[pg]],
            Context.distance(pp, position) <= CreatureView.forget_range(),
            CreatureView.shown_to?(c, pg),
            do: conn
    end
  end

  # The client's id of a visual effect played on a unit: the same for its start and its end.
  defp visual_effect_key(guid, visual_effect_id),
    do: :erlang.phash2({guid, visual_effect_id}, 0x7FFFFFFE) + 1

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
