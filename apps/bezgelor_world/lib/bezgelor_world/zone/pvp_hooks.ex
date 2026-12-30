defmodule BezgelorWorld.Zone.PvpHooks do
  @moduledoc """
  A battleground inside its zone instance: who is on which team, whether
  they may hurt each other, the stats of the scoreboard, the death notices
  and the respawn waves. `BezgelorWorld.Matching.Manager` tells the zone about
  the match (`Zone.Instance.pvp/2`: `{:setup, ...}`, `{:state, s}`, `{:time_expired}`,
  `{:finish, winner, reason}`, or `{:finish, winner, reason, :unpaid}`); the map script (`BezgelorWorld.Scripts.WalatikiTemple`)
  runs the objectives.

  The zone state's `:pvp` holds

      %{match_id, map_id, world_id, teams: %{character_id => team}, names,
        state: :initialized | :preparation | :in_progress | :finished,
        wave_ms, wave_ref, finished: nil | {winner, reason},
        stats: %{character_id => %{kills, deaths, assists, ...}},
        damaged_by: %{victim_guid => %{attacker_guid => monotonic ms}}}

  and each member's `player_info` has `:pvp_team` (0 Red, 1 Blue) from entry on.

  ## Rules (docs/research/2026-10-12-battlegrounds.md)

    * Members are hostile to the other team, and only while the match is in
      progress (`hostile?/2`); during the preparation and after the end nobody
      can be hurt.
    * Each member gets the temporary faction of its team (Faction2 391 / 392,
      mutually Reviled) so the client shows the others as enemies; it is
      announced with ServerEntityFaction to everyone in the zone.
    * Death: the dead wait for the next wave (`Pvp.Rules.wave_ms/1`, 30 s in
      Walatiki), then come back at their team's start with full health. The
      client's Death window closes itself for wave respawn matches.
    * **Arenas** (the Slaughterdome, `rules: :pool`, `Pvp.Deathmatch`): each team has a
      pool of respawns instead of waves. A dead player is brought back after
      `respawn_ms` (or at once with Wake Here) at its team's start, taking one from
      the pool; with an empty pool it stays dead. The team that is out of respawns
      and out of living players loses; at the time limit the one with more of both
      wins. Each change is sent to the members (`ServerMatchingMatchPvpPoolUpdated`).
    * Stats (kills, deaths, assists, damage, healing, kill streak) are kept per
      character and mirrored into the map's public event for the scoreboard.
    * Everything is logged with `[Pvp]` and emitted on the event stream
      (`pvp.*`); counters are `[:bezgelor, :pvp, ...]` telemetry.
  """

  alias BezgelorProtocol.Connection
  alias BezgelorProtocol.PacketWriter
  alias BezgelorProtocol.Packets.World, as: W
  alias BezgelorWorld.Pvp.{Deathmatch, Rules}
  alias BezgelorWorld.Warplots
  alias BezgelorWorld.Zone.{CreatureCombat, PublicEvents, ScriptHooks}

  require Logger

  @stat_defaults %{kills: 0, deaths: 0, assists: 0, damage: 0, damage_received: 0, healed: 0, healing_received: 0, kill_streak: 0, objectives: 0}

  # -- queries --------------------------------------------------------------------------------

  @doc "The battleground's state in the zone, or nil."
  def get(state), do: Map.get(state, :pvp)

  @doc "Is this zone instance a battleground?"
  def pvp?(state), do: get(state) != nil

  @doc "The match is in progress and not in a truce (the only time members can hurt each other)."
  def active?(state) do
    case get(state) do
      %{state: :in_progress} = pvp -> not Map.get(pvp, :truce, false)
      _ -> false
    end
  end

  @doc "A player's team, or nil."
  def team_of(state, guid), do: get_in(state, [:player_info, guid, :pvp_team])

  @doc "A player's team faction (391 Red / 392 Blue), or nil outside a match."
  def faction_of(state, guid) do
    case team_of(state, guid) do
      nil -> nil
      team -> Rules.team_faction(team)
    end
  end

  @doc "The unit fields the spell pipeline reads: `%{pvp_team, pvp_active, faction}` (empty outside a match)."
  def unit_fields_of(info) do
    case info[:pvp_team] do
      nil -> %{}
      team ->
        %{
          pvp_team: team,
          pvp_active: info[:pvp_active] == true,
          faction: Rules.team_faction(team),
          warplot_permissions: Map.get(info, :warplot_permissions, 0)
        }
    end
  end

  # The Vital that Nano-Paks are (a cost type of the warplot abilities), and the FloatingSpellBar, where the bar of a
  # battle is shown.
  @nano_paks 23
  @warplot_bar 7

  @doc """
  A player of a warplot battle has these Nano-Paks (`nano_paks:`, their team's: a cast that costs more is refused as any
  cast is that its caster cannot pay), these permissions (`permissions:`) and this bar (`bar:`, `[{type, id}]`, sent when
  it changes). A script's `{:pvp, :warplot, who, fields}`.
  """
  def set_warplot(state, guid, fields) do
    case state.player_info[guid] do
      %{} = info ->
        vitals = Map.get(info, :vitals) || %{}
        vitals = if fields[:nano_paks], do: Map.put(vitals, @nano_paks, fields.nano_paks / 1), else: vitals
        info = Map.put(info, :vitals, vitals)
        info = if fields[:permissions], do: Map.put(info, :warplot_permissions, fields.permissions), else: info

        info =
          if fields[:bar] && fields.bar != info[:warplot_bar] do
            packet = %W.Warplot.ServerActionBarSetDynamic{shortcut_set: @warplot_bar, unit_id: guid, buttons: fields.bar}
            if info[:connection], do: Connection.send_packet(info.connection, packet.__struct__.opcode(), encode(packet))
            Map.put(info, :warplot_bar, fields.bar)
          else
            info
          end

        put_in(state.player_info[guid], info)

      _ ->
        state
    end
  end

  @doc "The spell of button `index` of the battle bar a player is shown in `slot`, or nil."
  def bar_spell(info, slot, index) when slot in [@warplot_bar, 0] do
    case Enum.at(info[:warplot_bar] || [], index) do
      {6, spell4_id} -> spell4_id
      _ -> nil
    end
  end

  def bar_spell(_info, _slot, _index), do: nil

  @doc """
  A player asks the warplot battle for something without a cast (`/c warplot ...`): the map script's
  `on_signal(:warplot, {guid, request}, ctx)`. `{:ok | {:error, reason}, state}`, the `reply` the script leaves.
  """
  def warplot_request(state, guid, request, effect) do
    case {get(state), ScriptHooks.map_script(state, BezgelorWorld.Scripts.WarplotBattle)} do
      {%{}, key} when key != nil ->
        state = ScriptHooks.signal(state, key, :warplot, {guid, request}, effect)
        {Map.get(ScriptHooks.run_state(state, key) || %{}, :reply, :ok), state}

      _ ->
        {{:error, :no_battle}, state}
    end
  end

  @doc """
  A player summoned a boss with a token of their warparty: it is taken from the bank, in their connection's process.
  """
  def warplot_token(state, guid, item_id) do
    with %{warplots: %{} = sides} <- get(state),
         %{pvp_team: team, character: %{id: cid}, connection: connection} when is_pid(connection) <- state.player_info[guid],
         %{guild_id: guild_id} when is_integer(guild_id) <- sides[team] do
      send(connection, {:run, self(), make_ref(), &{Warplots.Tokens.spend(guild_id, item_id, cid), [], &1}})
    end

    state
  end

  @doc """
  A warplot battle is over (`winner` 0, 1 or `:draw`; `destroyed` the plugs each team destroyed): the warparties get
  their War Coins (`Warplots.Rules.spoils/2`), and every member the figures of both sides.
  """
  def warplot_result(state, winner, destroyed) do
    coins = Warplots.Rules.spoils(winner, destroyed)

    for {team, %{guild_id: id}} when is_integer(id) <- get(state)[:warplots] || %{} do
      result = Warplots.add_war_coins(id, coins[team])
      Logger.info("[Warplot] warparty #{id} gets #{coins[team]} War Coins for a battle: #{inspect(result)}", zone_id: state.zone_id)
    end

    # (No ratings and no repair costs: neither is part of a battle here.)
    broadcast_members(state, %W.ServerWarPartyMatchResults{entries: for(team <- [0, 1], do: [0, 0, destroyed[team], coins[team]])})
    state
  end

  # Members may hurt each other only while the match is in progress.
  defp set_active(state, active?) do
    players =
      Map.new(state.player_info, fn
        {guid, %{pvp_team: t} = info} when t != nil ->
          info = if active?, do: info, else: Map.delete(info, :last_pvp_hit_at)
          {guid, Map.put(info, :pvp_active, active?)}

        other ->
          other
      end)

    %{state | player_info: players}
  end

  @doc "Can `attacker` hurt `victim` (both player guids)? Only members of opposite teams in a running match."
  def hit_allowed?(state, victim, attacker) do
    active?(state) and is_integer(attacker) and
      (case {team_of(state, victim), team_of(state, attacker)} do
         {a, b} when a != nil and b != nil -> a != b
         _ -> false
       end)
  end

  @doc """
  The team start for `team`: `%{position, yaw}`, the map script's override
  (`set_start/3`: Halls of the Bloodsworn swaps the ends every round) or else
  the map's instance data.
  """
  def start_of(state, team) do
    case get_in(state, [:pvp, :starts, team]) do
      %{} = start ->
        start

      _ ->
        world = get(state)[:world_id] || state.zone_id
        BezgelorData.Instances.team_start(BezgelorData.Instances.for_world(world), team)
    end
  end

  @doc "The map script moves a team's start (respawn waves and `regroup/2` use it): `%{position: {x, y, z}, yaw: radians}`."
  def set_start(%{pvp: %{} = pvp} = state, team, %{position: _} = start),
    do: Map.put(state, :pvp, Map.update(pvp, :starts, %{team => start}, &Map.put(&1, team, start)))

  def set_start(state, _team, _start), do: state

  @doc """
  A truce between rounds (the map script): nobody can hurt anybody while it
  lasts, as in the preparation. `false` ends it.
  """
  def set_truce(%{pvp: %{state: pvp_state} = pvp} = state, on?) do
    state = Map.put(state, :pvp, Map.put(pvp, :truce, on?))
    Logger.info("[Pvp] match #{pvp.match_id}: truce #{if on?, do: "on", else: "off"}", zone_id: state.zone_id)
    set_active(state, pvp_state == :in_progress and not on?)
  end

  def set_truce(state, _on?), do: state

  @doc """
  Everybody on a team goes to its start (the sides have swapped): the dead come back
  with full health, the living are moved. Both teleport within the instance, so the
  client reloads the map, as it does for a respawn wave.
  """
  def regroup(%{pvp: %{}} = state, effect) do
    Enum.reduce(members(state), state, fn {guid, team, ghost?}, s ->
      if ghost? do
        effect.(s, {:pvp_respawn, guid, team})
      else
        with %{connection: connection} <- s.player_info[guid],
             %{position: position, yaw: yaw} <- start_of(s, team) do
          send(connection, {:teleport_to, %{world_id: s.zone_id, position: position, rotation: {yaw, 0.0, 0.0}, source: :pvp}})
        end

        s
      end
    end)
  end

  def regroup(state, _effect), do: state

  defp members(state), do: for({guid, %{pvp_team: team} = info} <- state.player_info, team != nil, do: {guid, team, Map.get(info, :ghost) != nil})

  # -- messages from the Matching.Manager -------------------------------------------------------

  @doc "A message from the match (see the moduledoc)."
  def message(state, {:setup, setup}, effect) do
    Logger.info("[Pvp] match #{setup.match_id} set up in zone #{state.zone_id}/#{state.instance_id}: #{map_size(setup.teams)} players",
      zone_id: state.zone_id
    )

    pvp = %{
      match_id: setup.match_id,
      map_id: setup.map_id,
      world_id: setup.world_id,
      teams: setup.teams,
      names: setup.names,
      state: :initialized,
      prep_ms: setup.prep_ms,
      match_ms: setup.match_ms,
      wave_ms: setup.wave_ms,
      wave_ref: nil,
      finished: nil,
      started_at: nil,
      event_id: event_id(setup.world_id),
      stats: Map.new(setup.teams, fn {cid, _} -> {cid, @stat_defaults} end),
      damaged_by: %{},
      truce: false,
      starts: %{},
      # An arena (rules :pool) keeps the respawn pool and the dead (`Pvp.Deathmatch`).
      rules: Map.get(setup, :rules, :wave),
      dm: if(Map.get(setup, :rules) == :pool, do: Deathmatch.new(setup.pool || 0, setup.teams)),
      respawn_ms: Map.get(setup, :respawn_ms) || 5_000,
      team_size: Map.get(setup, :team_size),
      respawns: %{},
      # The warplots of a warplot battle (`BezgelorWorld.Warplots.Field`), by team.
      warplots: if(Map.has_key?(setup, :warparties), do: Warplots.Field.sides(setup.warparties, setup.warplot_opts)),
      warplot_opts: Map.get(setup, :warplot_opts, %{}),
      # The result an arena reported to the group finder, `{winner, reason}` (once).
      ending: nil,
      # The match ended without a reward for anybody (`{:finish, winner, reason, :unpaid}`).
      unpaid: false
    }

    state = state |> Map.put(:pvp, pvp) |> set_active(false)
    # Players already inside (a GM test) join their teams now.
    state = Enum.reduce(Map.keys(state.player_info), state, &entered(&2, &1, effect))
    ScriptHooks.pvp_state(state, :initialized, effect)
  end

  def message(%{pvp: %{} = pvp} = state, {:state, new_state}, effect) do
    Logger.info("[Pvp] match #{pvp.match_id}: #{new_state}", zone_id: state.zone_id)
    pvp = %{pvp | state: new_state}
    pvp =
      cond do
        new_state != :in_progress -> pvp
        pvp.rules == :pool -> %{pvp | started_at: now()}
        true -> schedule_wave(%{pvp | started_at: now()})
      end

    state = state |> Map.put(:pvp, pvp) |> set_active(new_state == :in_progress and not Map.get(pvp, :truce, false))
    ScriptHooks.pvp_state(state, new_state, effect)
  end

  # Time is up. An arena decides itself (more respawns and living players left wins); a battleground's
  # map script names the winner.
  def message(%{pvp: %{rules: :pool, dm: dm} = pvp} = state, {:time_expired}, effect) do
    {winner, why} =
      case Deathmatch.expire(dm) do
        {:win, team} -> {team, "team #{team} has more respawns and players left"}
        :draw -> {:draw, "level"}
      end

    Logger.info("[Pvp] match #{pvp.match_id}: time expired, #{why}", zone_id: state.zone_id)
    state = end_match(state, winner, :time_expired)
    ScriptHooks.pvp_state(state, :time_expired, effect)
  end

  def message(%{pvp: %{}} = state, {:time_expired}, effect), do: ScriptHooks.pvp_state(state, :time_expired, effect)

  # The pool figures to one member (right after its state message, or on entering).
  def message(%{pvp: %{rules: :pool}} = state, {:send_pool, cid}, _effect) do
    case guid_of(state, cid) do
      nil -> state
      guid -> send_pool(state, guid)
    end
  end

  # A member left the match for good (the group finder says so): not counted any more.
  # Before the fight nobody can have won: the finder sees to a side that is empty.
  def message(%{pvp: %{rules: :pool, dm: dm, state: phase} = pvp} = state, {:left, cid}, _effect)
      when phase != :finished do
    team = Map.get(dm.teams, cid)
    state = Map.put(state, :pvp, %{pvp | dm: Deathmatch.left(dm, cid)})
    if team == nil or phase != :in_progress, do: state, else: check_elimination(state)
  end

  # The match pays nobody (`Pvp.Rules.pays?/3`): the map script must not count it as done.
  def message(%{pvp: %{} = pvp} = state, {:finish, winner, reason, :unpaid}, effect),
    do: message(Map.put(state, :pvp, %{pvp | unpaid: true}), {:finish, winner, reason}, effect)

  def message(%{pvp: %{} = pvp} = state, {:finish, winner, reason}, effect) do
    cancel_wave(pvp)
    cancel_respawns(pvp)
    pvp = %{pvp | state: :finished, finished: {winner, reason}, wave_ref: nil, respawns: %{}}
    state = state |> Map.put(:pvp, pvp) |> set_active(false)
    state = ScriptHooks.pvp_finish(state, winner, reason, effect)

    # Nobody stays dead for the rest of the close timer: the dead come back where they fell. (Not at their
    # start: the teleport reloads the map and the rewards the finder pays a moment later would find the player
    # in transit.)
    state =
      Enum.reduce(dead_members(state), state, fn {guid, _team}, s -> effect.(s, {:pvp_revive, guid}) end)

    # The scoreboard's numbers go to the Matching.Manager for the rewards.
    BezgelorWorld.Matching.Manager.pvp_report({state.zone_id, state.instance_id}, report(state))
    state
  end

  def message(state, message, _effect) do
    Logger.debug("[Pvp] message #{inspect(message, limit: 4)} with no match in zone #{state.zone_id}")
    state
  end

  # The map's public event that carries the scoreboard: the first of the instance data's `public_event_ids`.
  defp event_id(world_id) do
    with %{} = instance <- BezgelorData.Instances.for_world(world_id),
         [id | _] <- instance["public_event_ids"] do
      id
    else
      _ -> nil
    end
  end

  # -- players ---------------------------------------------------------------------------------

  @doc """
  A player entered the zone instance: if it is a member of the match it joins
  its team (`:pvp_team`, the temporary faction announced to everyone).
  """
  def entered(state, guid, _effect) do
    with %{teams: teams} <- get(state),
         %{character: %{id: cid}} <- state.player_info[guid],
         team when team in [0, 1] <- Map.get(teams, cid) do
      state = update_in(state.player_info[guid], &Map.delete(&1, :last_pvp_hit_at))
      state = put_in(state.player_info[guid][:pvp_team], team)
      state = put_in(state.player_info[guid][:pvp_active], active?(state))
      Logger.debug("[Pvp] #{inspect(guid)} joined team #{team}", zone_id: state.zone_id, character_id: cid)
      announce_factions(state)
      # An arena: coming in (or back in) means alive; a dead member who logged out and in takes a respawn
      # if the pool has one (a free comeback when it has not, logged as a warning).
      state = arena_entered(state, cid)
      if pool_rules?(state), do: send_pool(state, guid)
      state
    else
      _ -> state
    end
  end

  # Every member's temporary faction, to everyone (idempotent; a newcomer learns them all).
  defp announce_factions(state) do
    for {guid, %{pvp_team: team}} <- state.player_info, team != nil do
      broadcast(state, %W.ServerEntityFaction{unit_id: guid, faction: Rules.team_faction(team)})
    end

    :ok
  end

  @doc "A player left (logout, teleport out): back to its own faction for the others still here."
  def left(state, guid) do
    case team_of(state, guid) do
      nil ->
        state

      _team ->
        faction = get_in(state, [:player_info, guid, :character, Access.key(:faction_id)]) || 166
        broadcast(state, %W.ServerEntityFaction{unit_id: guid, faction: faction}, guid)
        state
    end
  end

  # -- combat ----------------------------------------------------------------------------------

  @doc "Living players who dealt or took a landed hit in the current PvP fight."
  def in_combat(state, now) do
    if active?(state) do
      cutoff = now - CreatureCombat.threat_timeout_ms()

      for {guid, %{last_pvp_hit_at: at}} <- state.player_info,
          at >= cutoff,
          living?(state, guid),
          into: MapSet.new(),
          do: guid
    else
      MapSet.new()
    end
  end

  @doc "A player hit another for `dealt` health. Returns `{state, pvp_hit?}`."
  def damaged(state, victim, attacker, dealt) when dealt > 0 do
    if hit_allowed?(state, victim, attacker) do
      state =
        state
        |> add_stat(attacker, :damage, dealt)
        |> add_stat(victim, :damage_received, dealt)
        |> note_damage(victim, attacker)

      {state, true}
    else
      {state, false}
    end
  end

  def damaged(state, _victim, _attacker, _dealt), do: {state, false}

  @doc "A landed hit depleted `spent` from a player's shield or absorb pool, without adding score."
  def absorbed(state, victim, attacker, spent) when spent > 0 do
    if hit_allowed?(state, victim, attacker) and living?(state, victim) do
      {mark_contact(state, victim, attacker, now()), true}
    else
      {state, false}
    end
  end

  def absorbed(state, _victim, _attacker, _spent), do: {state, false}

  defp note_damage(state, victim, attacker) do
    pvp = get(state)
    at = now()
    by = Map.update(pvp.damaged_by, victim, %{attacker => at}, &Map.put(&1, attacker, at))

    state
    |> Map.put(:pvp, %{pvp | damaged_by: by})
    |> mark_contact(victim, attacker, at)
  end

  defp mark_contact(state, victim, attacker, at) do
    state
    |> mark_combat(victim, at)
    |> mark_combat(attacker, at)
  end

  defp mark_combat(state, guid, at) do
    if living?(state, guid),
      do: put_in(state.player_info[guid][:last_pvp_hit_at], at),
      else: state
  end

  defp living?(state, guid),
    do: match?(%{health: health} when is_integer(health) and health > 0, state.entities[guid])

  @doc "A player healed another for `amount` health (what was actually restored)."
  def healed(state, healer, target, amount) when amount > 0 do
    cond do
      not pvp?(state) -> state
      team_of(state, healer) == nil -> state
      true -> state |> add_stat(healer, :healed, amount) |> add_stat(target, :healing_received, amount)
    end
  end

  def healed(state, _healer, _target, _amount), do: state

  @doc """
  A player died: deaths and kills and assists, the kill streak, the death notice
  to the whole match and the event stream. The dead come back with the next wave.
  """
  def died(state, guid, attacker, _effect) do
    with %{state: :in_progress} <- get(state),
         victim_team when victim_team != nil <- team_of(state, guid) do
      killer_ok? = is_integer(attacker) and team_of(state, attacker) not in [nil, victim_team]
      state =
        state
        |> add_stat(guid, :deaths, 1)
        |> reset_streak(guid)
        |> update_in([:player_info, guid], &Map.delete(&1, :last_pvp_hit_at))

      assists =
        if killer_ok?,
          do: assisters(state, guid, attacker),
          else: []

      state =
        if killer_ok? do
          state
          |> add_stat(attacker, :kills, 1)
          |> bump_streak(attacker)
          |> then(fn s -> Enum.reduce(assists, s, &add_stat(&2, &1, :assists, 1)) end)
        else
          state
        end

      notify_kill(state, guid, if(killer_ok?, do: attacker), victim_team)
      emit_kill(state, guid, attacker, killer_ok?, assists)
      pvp = get(state)
      state = Map.put(state, :pvp, %{pvp | damaged_by: Map.delete(pvp.damaged_by, guid)})
      pool_died(state, guid, victim_team)
    else
      _ -> state
    end
  end

  # Players who damaged the victim in the assist window (not the killer).
  defp assisters(state, victim, killer) do
    cutoff = now() - Rules.assist_window_ms()

    state
    |> get()
    |> Map.fetch!(:damaged_by)
    |> Map.get(victim, %{})
    |> Enum.filter(fn {guid, at} -> guid != killer and at >= cutoff and team_of(state, guid) == team_of(state, killer) end)
    |> Enum.map(&elem(&1, 0))
  end

  # PvpDeathReason: 0 KilledByPlayer, 2 Falling. A death with no killing player, a fall
  # (Zone.FallDamage, attacker :falling) among them, is shown as Falling.
  defp notify_kill(state, victim, killer, victim_team) do
    packet = %W.ServerMatchingPvpKillNotification{
      killer: identity(state, killer),
      victim: identity(state, victim),
      victim_team: victim_team,
      death_reason: if(killer, do: 0, else: 2)
    }

    broadcast_members(state, packet)
  end

  defp identity(_state, nil), do: {:other, 0}

  defp identity(state, guid) do
    case get_in(state, [:player_info, guid, :character]) do
      %{id: id} = c -> {:player, 1, id, Map.get(c, :class, 0)}
      _ -> {:other, 0}
    end
  end

  defp emit_kill(state, victim, killer, killer_ok?, assists) do
    pvp = get(state)

    if killer_ok? do
      Bezgelor.Events.emit(:pvp_kill, %{
        character_id: cid(state, killer),
        victim_character_id: cid(state, victim),
        match_id: pvp.match_id,
        killer_team: team_of(state, killer),
        assists: Enum.map(assists, &cid(state, &1)),
        world_id: state.zone_id,
        instance_id: state.instance_id
      })
    end

    :telemetry.execute([:bezgelor, :pvp, :death], %{count: 1}, %{match_id: pvp.match_id, killed_by_player: killer_ok?})
  end

  # -- respawn waves -----------------------------------------------------------------------------

  defp schedule_wave(%{wave_ms: ms} = pvp) do
    ref = Process.send_after(self(), {:pvp, :wave}, ms)
    %{pvp | wave_ref: ref}
  end

  defp cancel_wave(%{wave_ref: ref}) when is_reference(ref), do: Process.cancel_timer(ref)
  defp cancel_wave(_), do: :ok

  @doc "The wave timer fired: everyone dead on a team comes back at its start."
  def wave(%{pvp: %{state: :in_progress} = pvp} = state, effect) do
    state = Map.put(state, :pvp, schedule_wave(%{pvp | wave_ref: nil}))

    dead = dead_members(state)

    if dead != [], do: Logger.info("[Pvp] match #{pvp.match_id}: respawn wave for #{length(dead)}", zone_id: state.zone_id)
    :telemetry.execute([:bezgelor, :pvp, :wave], %{count: length(dead)}, %{match_id: pvp.match_id})

    Enum.reduce(dead, state, fn {guid, team}, s -> effect.(s, {:pvp_respawn, guid, team}) end)
  end

  def wave(state, _effect), do: state

  # Members of a team who are dead (ghosts), as `{guid, team}`.
  defp dead_members(state) do
    for {guid, %{pvp_team: team, ghost: ghost}} <- state.player_info, team != nil and ghost != nil, do: {guid, team}
  end

  # -- the respawn pool (arenas) -----------------------------------------------------------------

  defp pool_rules?(state), do: match?(%{rules: :pool}, get(state))

  # A player died in an arena: it is dead until a respawn. The team that has respawns left schedules
  # the automatic one; the team with none stays dead, and the match may be over.
  defp pool_died(state, guid, team) do
    with %{rules: :pool, dm: dm} = pvp <- get(state), cid when is_integer(cid) <- cid(state, guid) do
      dm = Deathmatch.died(dm, cid)
      state = Map.put(state, :pvp, %{pvp | dm: dm})

      Logger.info(
        "[Pvp] match #{pvp.match_id}: #{name(state, guid)} died; team #{team} has #{Deathmatch.lives(dm, team)} respawns and #{length(Deathmatch.alive(dm, team))} alive",
        zone_id: state.zone_id,
        character_id: cid
      )

      cond do
        Deathmatch.winner(dm) != :none -> check_elimination(state)
        Deathmatch.lives(dm, team) > 0 -> schedule_respawn(state, cid)
        true -> state
      end
    else
      _ -> state
    end
  end

  # The match ends when a team is out of respawns and out of living players.
  defp check_elimination(%{pvp: %{dm: dm}} = state) do
    case Deathmatch.winner(dm) do
      {:win, team} -> end_match(state, team, :completed)
      :draw -> end_match(state, :draw, :completed)
      :none -> state
    end
  end

  defp check_elimination(state), do: state

  # Tell the group finder once; it tells us back (`{:finish, ...}`) and the map script closes the events.
  defp end_match(%{pvp: %{ending: {_, _}}} = state, _winner, _reason), do: state

  defp end_match(%{pvp: pvp} = state, winner, reason) do
    Logger.info("[Pvp] match #{pvp.match_id}: over, #{inspect(winner)} (#{reason})", zone_id: state.zone_id)
    BezgelorWorld.Matching.Manager.pvp_finished({state.zone_id, state.instance_id}, winner, reason)
    Map.put(state, :pvp, %{pvp | ending: {winner, reason}})
  end

  defp schedule_respawn(%{pvp: pvp} = state, cid) do
    cancel_respawns(%{respawns: Map.take(pvp.respawns, [cid])})
    ref = Process.send_after(self(), {:pvp, {:respawn, cid}}, pvp.respawn_ms)
    Map.put(state, :pvp, %{pvp | respawns: Map.put(pvp.respawns, cid, ref)})
  end

  defp cancel_respawns(%{respawns: respawns}) when is_map(respawns),
    do: for({_cid, ref} <- respawns, is_reference(ref), do: Process.cancel_timer(ref))

  defp cancel_respawns(_), do: :ok

  @doc "The automatic respawn of a dead arena player fired (`{:pvp, {:respawn, cid}}`)."
  def respawn_timer(state, cid, effect), do: respawn(state, cid, effect, :timer)

  # Bring a dead player back at its team's start, taking one respawn from the team's pool.
  defp respawn(%{pvp: %{rules: :pool, state: :in_progress, dm: dm} = pvp} = state, cid, effect, how) do
    guid = guid_of(state, cid)
    team = Map.get(dm.teams, cid)
    ghost? = guid != nil and get_in(state, [:player_info, guid, :ghost]) != nil
    cancel_respawns(%{respawns: Map.take(pvp.respawns, [cid])})
    pvp = %{pvp | respawns: Map.delete(pvp.respawns, cid)}
    state = Map.put(state, :pvp, pvp)

    with true <- ghost?,
         {:ok, dm} <- Deathmatch.respawn(dm, cid) do
      state = Map.put(state, :pvp, %{pvp | dm: dm})
      broadcast_pool(state)

      Logger.info(
        "[Pvp] match #{pvp.match_id}: #{name(state, guid)} respawns (#{how}); team #{team} has #{Deathmatch.lives(dm, team)} left",
        zone_id: state.zone_id,
        character_id: cid
      )

      Bezgelor.Events.emit(:pvp_respawn, %{
        character_id: cid,
        match_id: pvp.match_id,
        team: team,
        lives: Deathmatch.lives(dm, team),
        how: how,
        world_id: state.zone_id,
        instance_id: state.instance_id
      })

      :telemetry.execute([:bezgelor, :pvp, :respawn], %{count: 1}, %{match_id: pvp.match_id, team: team, how: how})
      effect.(state, {:pvp_respawn, guid, team})
    else
      {:error, :no_lives} ->
        Logger.warning("[Pvp] match #{pvp.match_id}: #{name(state, guid)} cannot respawn: team #{team} has no respawns left",
          zone_id: state.zone_id,
          character_id: cid
        )

        state

      _ ->
        state
    end
  end

  defp respawn(state, _cid, _effect, _how), do: state

  @doc """
  The client asked to resurrect (Wake Here). In an arena under way it is the respawn
  (immediately, and only with a respawn left): `{:handled, state}`. Elsewhere `:pass`.
  """
  def resurrect(%{pvp: %{rules: :pool, state: :in_progress}} = state, guid, _rez_type, effect) do
    case cid(state, guid) do
      nil -> :pass
      cid -> {:handled, respawn(state, cid, effect, :wake_here)}
    end
  end

  def resurrect(_state, _guid, _rez_type, _effect), do: :pass

  # An arena member came into the zone (first time, after a respawn teleport, after a relog): alive.
  defp arena_entered(%{pvp: %{rules: :pool, dm: dm} = pvp} = state, cid) do
    if MapSet.member?(dm.dead, cid) and pvp.state == :in_progress do
      cancel_respawns(%{respawns: Map.take(pvp.respawns, [cid])})
      pvp = %{pvp | respawns: Map.delete(pvp.respawns, cid)}

      dm =
        case Deathmatch.respawn(dm, cid) do
          {:ok, dm} ->
            dm

          {:error, :no_lives} ->
            Logger.warning("[Pvp] match #{pvp.match_id}: a dead member (character #{cid}) came back in with no respawns left; alive again", zone_id: state.zone_id)
            %{dm | dead: MapSet.delete(dm.dead, cid)}

          _ ->
            dm
        end

      Map.put(state, :pvp, %{pvp | dm: dm})
    else
      state
    end
  end

  defp arena_entered(state, _cid), do: state

  defp send_pool(%{pvp: %{dm: dm}} = state, guid) do
    case get_in(state, [:player_info, guid, :connection]) do
      nil ->
        state

      conn ->
        {a, b} = Deathmatch.figures(dm)
        packet = %W.ServerMatchingMatchPvpPoolUpdated{lives_team1: a, lives_team2: b}
        Connection.send_packet(conn, packet.__struct__.opcode(), encode(packet))
        state
    end
  end

  defp broadcast_pool(%{pvp: %{dm: dm}} = state) do
    {a, b} = Deathmatch.figures(dm)
    broadcast_members(state, %W.ServerMatchingMatchPvpPoolUpdated{lives_team1: a, lives_team2: b})
  end

  defp guid_of(state, cid) do
    Enum.find_value(state.player_info, fn
      {guid, %{character: %{id: ^cid}}} -> guid
      _ -> nil
    end)
  end

  defp name(state, guid), do: get_in(state, [:player_info, guid, :character, Access.key(:name)]) || inspect(guid)

  # -- stats -------------------------------------------------------------------------------------

  @doc "Add `amount` to a stat of the player (and mirror it into the public event)."
  def add_stat(state, guid, stat, amount) do
    with %{} = pvp <- get(state),
         cid when is_integer(cid) <- cid(state, guid),
         true <- Map.has_key?(pvp.stats, cid) do
      stats = Map.update!(pvp.stats, cid, fn s -> Map.update(s, stat, amount, &(&1 + amount)) end)
      state = Map.put(state, :pvp, %{pvp | stats: stats})
      PublicEvents.stat(state, pvp_event(pvp), guid, event_stat(stat), amount)
    else
      _ -> state
    end
  end

  # The public event that carries the scoreboard (Walatiki: event 217).
  defp pvp_event(%{event_id: id}), do: id

  defp event_stat(:objectives), do: :custom_0
  defp event_stat(stat), do: stat

  defp bump_streak(state, guid) do
    with %{} = pvp <- get(state), cid when is_integer(cid) <- cid(state, guid) do
      streaks = Map.get(pvp, :streaks, %{})
      n = Map.get(streaks, cid, 0) + 1
      pvp = Map.put(pvp, :streaks, Map.put(streaks, cid, n))
      best = pvp.stats[cid][:kill_streak] || 0
      state = Map.put(state, :pvp, pvp)
      if n > best, do: add_stat(state, guid, :kill_streak, n - best), else: state
    else
      _ -> state
    end
  end

  defp reset_streak(state, guid) do
    with %{} = pvp <- get(state), cid when is_integer(cid) <- cid(state, guid) do
      Map.put(state, :pvp, Map.put(pvp, :streaks, Map.put(Map.get(pvp, :streaks, %{}), cid, 0)))
    else
      _ -> state
    end
  end

  @doc "The final numbers per character, for the rewards."
  def report(state) do
    pvp = get(state)
    Map.new(pvp.stats, fn {cid, s} -> {cid, s} end)
  end

  @doc "A summary for the portal and the tests."
  def info(state) do
    case get(state) do
      nil ->
        nil

      pvp ->
        %{
          match_id: pvp.match_id,
          state: pvp.state,
          truce: Map.get(pvp, :truce, false),
          finished: pvp.finished,
          teams: pvp.teams,
          members: for({guid, %{pvp_team: t, character: c}} <- state.player_info, t != nil, do: %{guid: guid, character_id: c.id, name: c.name, team: t}),
          stats: pvp.stats,
          # The scoreboard's objectives (Walatiki: the masks each team has placed).
          objectives: objectives(state, pvp),
          # An arena: the respawns left of each team and the dead (nil elsewhere).
          rules: Map.get(pvp, :rules),
          ending: Map.get(pvp, :ending),
          pool: if(Map.get(pvp, :dm), do: %{0 => pvp.dm.pool[0], 1 => pvp.dm.pool[1]}),
          dead: if(Map.get(pvp, :dm), do: MapSet.to_list(pvp.dm.dead))
        }
    end
  end

  defp objectives(state, %{event_id: id}) when is_integer(id) do
    case PublicEvents.summaries(state)[id] do
      %{objective_states: states} -> for o <- states, do: %{id: o.id, count: o.count, required: o.required, owner: Map.get(o, :owner)}
      _ -> []
    end
  end

  defp objectives(_state, _pvp), do: []

  # -- helpers -----------------------------------------------------------------------------------

  defp cid(state, guid) do
    case get_in(state, [:player_info, guid, :character]) do
      %{id: id} -> id
      _ -> nil
    end
  end

  defp broadcast(state, %module{} = packet, except \\ nil) do
    data = encode(packet)

    for {guid, %{connection: conn}} <- state.player_info, guid != except,
        do: Connection.send_packet(conn, module.opcode(), data)

    :ok
  end

  # To the members of the match only (death notices).
  defp broadcast_members(state, %module{} = packet) do
    data = encode(packet)

    for {_guid, %{connection: conn, pvp_team: t}} <- state.player_info, t != nil,
        do: Connection.send_packet(conn, module.opcode(), data)

    :ok
  end

  defp encode(%module{} = packet) do
    {:ok, writer} = module.write(packet, PacketWriter.new())
    PacketWriter.to_binary(writer)
  end

  defp now, do: System.monotonic_time(:millisecond)
end
