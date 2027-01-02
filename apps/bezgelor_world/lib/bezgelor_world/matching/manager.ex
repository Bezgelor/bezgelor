defmodule BezgelorWorld.Matching.Manager do
  @moduledoc """
  The realm's group finder: one process, like `Group.Manager` and
  `Instances.Manager`, because queues and matches span every world and group
  (NexusForever keeps the same shape: one `MatchingManager`, one
  `MatchManager`). It holds `BezgelorWorld.Matching.Core`'s state and carries
  out the effects Core returns:

    * packets go to the players' connections (encoded here, one per player);
    * the group of a match is made by `Group.Manager`, its instance by
      `Instances.Manager` (a fresh one bound to the group), and each member is
      then sent in by their own connection process (`Matching.Hooks`, as a
      `{:run, ...}` message: a dead or loading player is retried by the
      match's clock);
    * a finished match's reward goes to the player's zone instance
      (`Zone.Instance.grant_reward/3`, and the group finder's bonus of the
      reward rotation, `Zone.Instance.grant_rotation/4`);
    * logs and `[:bezgelor, :matching, ...]` telemetry (the game event stream's
      source for the group finder).

  It never calls a zone or a connection. Zones tell it who entered and left
  (`Group.ZoneHooks`), the expedition scripts when a match is over
  (`{:match, :finish, result}`), connections what the client asked for.

  The queue lives in memory: a restart empties queues and matches (the
  instances they ran in are gone as well). A queue is not persisted on purpose
  (a restart disconnects every player, and a request holds the live
  connection, roles and group of a player who has to be online to be matched),
  so a restart is **announced** instead: `announce_restart/0`, called when the
  world application is asked to stop (`BezgelorWorld.Application.prep_stop/1`)
  and from the admin portal, takes every queued player out of the queue and
  tells them (and the players in matches) to queue again when the server is
  back.
  """

  use GenServer

  alias BezgelorProtocol.{Connection, PacketWriter}
  alias BezgelorWorld.Group
  alias BezgelorWorld.Instances
  alias BezgelorWorld.LevelScaling
  alias BezgelorWorld.Matching.{Board, Core, Match, Rewards, Rules}

  require Logger

  @tick_ms 1_000

  # -- client API -------------------------------------------------------------------------

  def start_link(opts \\ []), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Cast a request; never raises (a missing manager drops it)."
  def cast(msg) do
    GenServer.cast(__MODULE__, msg)
  catch
    :exit, _ -> :ok
  end

  @doc "Call the manager; `{:error, :unavailable}` when it doesn't answer."
  def call(msg, timeout \\ 10_000) do
    GenServer.call(__MODULE__, msg, timeout)
  catch
    :exit, reason ->
      Logger.warning("[Matching] manager unavailable: #{inspect(reason, limit: 5)}")
      {:error, :unavailable}
  end

  @doc "A queue request (see `Core.queue/3`); `req.conn` is the player's connection."
  def queue(req), do: cast({:queue, req})

  @doc "Run `Core.<fun>(core, args..., now)` or `Match.<fun>(...)` for a client request."
  def request(module, fun, args) when module in [:core, :match] and is_atom(fun) and is_list(args),
    do: cast({:request, module, fun, args})

  @doc "A player entered a zone instance (`Group.ZoneHooks.entered/4`)."
  def zone_entered(cid, key, conn), do: cast({:zone_entered, cid, key, conn})

  @doc "A player left the world (logout or disconnect)."
  def player_left(cid), do: cast({:player_left, cid})

  @doc "The map script of instance `key` reports the match over (`result` `:success` or `:failure`)."
  def match_finished(key, result), do: cast({:match_finished, key, result})

  @doc """
  The map script of a battleground's instance names the winner (`0` Red, `1`
  Blue, `:draw`) and why (`:completed`, `:time_expired`, `:forfeit`, `:cancelled`).
  """
  def pvp_finished(key, winner, reason), do: cast({:pvp_finished, key, winner, reason})

  @doc "The zone's final stats of a battleground: `cid => %{kills, deaths, assists, damage, healed, objectives}`."
  def pvp_report(key, stats), do: cast({:pvp_report, key, stats})

  @doc "Everything the portal shows (see `snapshot/1`)."
  def snapshot, do: call(:snapshot)

  @doc """
  The queue's counts for an addon (`Board.shared/3`: one answer for everybody for 5 seconds). Asked from a
  player's connection, so it waits 2 seconds at most.
  """
  def board, do: call(:board, 2_000)

  @doc """
  Does this character wait for a match: in a queue, in a role check, or with an offered match on screen? Asked from a
  player's connection, so it waits 2 seconds at most.
  """
  def waiting?(cid), do: call({:waiting?, cid}, 2_000)

  @doc "GM and portal: put these online players into a match for `map_id` now."
  def force_match(cids, map_id, opts \\ []), do: call({:force_match, cids, map_id, opts})

  @doc "GM and portal: take a character out of every queue, role check and proposal."
  def force_remove(cid), do: call({:force_remove, cid})

  @doc "GM and portal: close a match (everyone leaves, the instance resets)."
  def force_close(match_id), do: call({:force_close, match_id})

  @doc """
  The server is going to restart: tell every queued player (and every player in
  a match) and empty the queues (`Core.restart_notice/2`). Returns the counts.
  Never raises (a missing manager is a restart with nothing queued).
  """
  def announce_restart, do: call(:announce_restart, announce_restart_timeout_ms())

  @doc "How long `announce_restart/0` waits for the manager (part of the server's stop budget)."
  def announce_restart_timeout_ms, do: 5_000

  @doc "Wait until every earlier cast has been handled (tests)."
  def sync, do: call(:sync)

  @doc "The Core state (tests and diagnostics)."
  def state, do: call(:state)

  @doc "Run the clocks now with a given monotonic time (tests)."
  def tick(now), do: call({:tick, now})

  # -- server -----------------------------------------------------------------------------

  @impl true
  def init(opts) do
    Logger.metadata(service: :matching)
    Process.send_after(self(), :tick, @tick_ms)
    {:ok, %{core: Core.new(Keyword.get(opts, :core, [])), conns: %{}, pending: %{}, board: nil}}
  end

  @impl true
  def handle_cast({:queue, req}, state) do
    state = track(state, req.player.cid, req[:conn])

    # A party's other members are looked up by the role check; track them too.
    state = Enum.reduce(req[:members] || [], state, fn m, s -> track(s, m.cid, nil) end)

    {:noreply, run(state, &Core.queue(&1, req, &2))}
  end

  def handle_cast({:request, module, fun, args}, state) do
    mod = if module == :core, do: Core, else: Match
    {:noreply, run(state, fn core, now -> apply(mod, fun, [core | args] ++ [now]) end)}
  rescue
    error ->
      Logger.error("[Matching] #{module}.#{fun} #{inspect(args, limit: 5)} failed: #{Exception.message(error)}")
      {:noreply, state}
  end

  def handle_cast({:zone_entered, cid, key, conn}, state) do
    if tracked?(state.core, cid) do
      state = track(state, cid, conn)

      state =
        run(state, fn core, now ->
          {core, a} = Core.login(core, cid, now)

          {core, b} =
            case Core.match_of(core, cid) do
              %{instance: ^key} -> Match.member_entered(core, cid, key, now)
              %{instance: instance} when instance != nil -> exited_if_inside(core, cid, instance, now)
              _ -> {core, []}
            end

          {core, a ++ b}
        end)

      {:noreply, state}
    else
      {:noreply, state}
    end
  end

  def handle_cast({:player_left, cid}, state) do
    {:noreply, state |> run(&Core.player_offline(&1, cid, &2)) |> untrack_if_idle(cid)}
  end

  def handle_cast({:match_finished, key, result}, state) do
    {:noreply, run(state, &Match.finished(&1, key, result, &2))}
  end

  def handle_cast({:pvp_finished, key, winner, reason}, state) do
    {:noreply, run(state, &Match.pvp_finished(&1, key, winner, reason, &2))}
  end

  def handle_cast({:pvp_report, key, stats}, state) do
    {:noreply, run(state, &Match.pvp_report(&1, key, stats, &2))}
  end

  @impl true
  def handle_call(:snapshot, _from, state), do: {:reply, snapshot(state), state}

  def handle_call(:board, _from, state) do
    {_at, board} = shared = Board.shared(state[:board], state.core, now())
    {:reply, board, Map.put(state, :board, shared)}
  end

  def handle_call({:waiting?, cid}, _from, %{core: core} = state) do
    waiting =
      map_size(Map.get(core.char_entries, cid, %{})) > 0 or Map.has_key?(core.char_role_check, cid) or
        Map.has_key?(core.char_proposal, cid)

    {:reply, waiting, state}
  end

  def handle_call(:sync, _from, state), do: {:reply, :ok, state}
  def handle_call(:state, _from, state), do: {:reply, state.core, state}

  def handle_call({:tick, now}, _from, state), do: {:reply, :ok, run_at(state, now, &Core.tick(&1, &2))}

  def handle_call(:announce_restart, _from, state) do
    {queued, in_match} = Core.restart_audience(state.core)
    state = run(state, &Core.restart_notice(&1, &2))
    counts = %{queued: length(queued), in_matches: length(in_match)}

    :telemetry.execute([:bezgelor, :matching, :restart_notice], counts, %{})
    {:reply, counts, state}
  end

  def handle_call({:force_match, cids, map_id, opts}, _from, state) do
    players = for cid <- cids, p = player_facts(cid), do: p

    if players == [] do
      {:reply, {:error, :no_players}, state}
    else
      before = map_size(state.core.matches)
      state = run(state, &Core.force_match(&1, players, map_id, &2, opts))
      result = if map_size(state.core.matches) > before, do: :ok, else: {:error, :refused}
      {:reply, result, state}
    end
  end

  def handle_call({:force_remove, cid}, _from, state), do: {:reply, :ok, run(state, &Core.force_remove(&1, cid, &2))}

  def handle_call({:force_close, match_id}, _from, state) do
    case state.core.matches[match_id] do
      nil -> {:reply, {:error, :not_found}, state}
      _ -> {:reply, :ok, run(state, &Match.force_close(&1, match_id, &2))}
    end
  end

  @impl true
  def handle_info(:tick, state) do
    Process.send_after(self(), :tick, @tick_ms)

    {:noreply,
     run(state, fn core, now ->
       {core, a} = Match.group_check(core, &Group.Manager.group_id/1, now)
       {core, b} = Core.tick(core, now)
       {core, a ++ b}
     end)}
  end

  def handle_info({:DOWN, ref, :process, _pid, _reason}, state) do
    case Enum.find(state.conns, fn {_cid, {_pid, r}} -> r == ref end) do
      {cid, _} ->
        state = %{state | conns: Map.delete(state.conns, cid)}
        {:noreply, run(state, &Core.player_offline(&1, cid, &2))}

      nil ->
        {:noreply, state}
    end
  end

  # The reply of a {:run, ...} sent to a connection.
  def handle_info({ref, result}, state) when is_reference(ref) do
    case Map.pop(state.pending, ref) do
      {{:teleport_in, cid, match_id}, pending} ->
        state = %{state | pending: pending}

        case result do
          :ok -> {:noreply, state}
          {:error, reason} -> {:noreply, run(state, &Match.teleport_failed(&1, cid, match_id, reason, &2))}
          _ -> {:noreply, state}
        end

      {_other, pending} ->
        {:noreply, %{state | pending: pending}}
    end
  end

  def handle_info(_msg, state), do: {:noreply, state}

  # -- running core functions ---------------------------------------------------------------

  defp run(state, fun), do: run_at(state, now(), fun)

  defp run_at(state, now, fun) do
    {core, effects} = fun.(state.core, now)
    execute(%{state | core: core}, effects, now)
  end

  defp exited_if_inside(core, cid, instance, now) do
    case core.matches |> Map.values() |> Enum.find(&(&1.members[cid] != nil)) do
      %{members: %{^cid => %{in_instance: true}}} -> Match.member_exited(core, cid, instance, :teleport, now)
      _ -> {core, []}
    end
  end

  defp tracked?(core, cid) do
    Map.has_key?(core.char_entries, cid) or Map.has_key?(core.char_match, cid) or
      Map.has_key?(core.char_role_check, cid) or Map.has_key?(core.char_proposal, cid)
  end

  # -- effects ------------------------------------------------------------------------------

  defp execute(state, effects, now), do: Enum.reduce(effects, state, &effect(&2, &1, now))

  defp effect(state, {:send, cid, packet}, _now) do
    send_to(state, cid, packet)
    state
  end

  defp effect(state, {:form_match, match_id}, now), do: form_match(state, match_id, now)

  defp effect(state, {:backfill, match_id, cids}, _now) do
    with %{group_id: gid} = match when is_integer(gid) <- state.core.matches[match_id] do
      roles = group_roles(match)
      for cid <- cids, do: Group.Manager.add_to_group(gid, cid, Map.get(roles, cid, 0))
    end

    state
  end

  defp effect(state, {:teleport_in, cid, match_id}, _now) do
    case state.core.matches[match_id] do
      %{instance: {world_id, instance_id}} = match ->
        key = {world_id, instance_id}
        # A battleground sends each team to its own start.
        team = get_in(match, [:members, cid, :team])
        run_in(state, cid, {:teleport_in, cid, match_id}, &BezgelorWorld.Matching.Hooks.teleport_in(&1, key, team))

      _ ->
        state
    end
  end

  defp effect(state, {:exit_player, cid, match_id, reason}, _now) do
    case state.core.matches[match_id] do
      %{instance: {_, _} = key} -> run_in(state, cid, {:exit, cid}, &BezgelorWorld.Matching.Hooks.exit_instance(&1, key, reason))
      _ -> state
    end
  end

  defp effect(state, {:close_instance, key, reason}, _now) do
    # The players were sent out above; this stops the zone. A miss (already gone) is fine.
    _ = Instances.force_reset(key)
    Logger.debug("[Matching] instance #{inspect(key)} reset (#{reason})")
    state
  end

  defp effect(state, {:group_leave, group_id, cid}, _now) do
    Group.Manager.leave_group(cid, group_id)
    state
  end

  # The zone is told about a battleground: its teams, the state changes, the end.
  defp effect(state, {:zone_pvp, key, message}, _now) do
    BezgelorWorld.Zone.Instance.pvp(key, message)
    state
  end

  # A battleground's reward: Prestige and experience, paid in the match's zone.
  defp effect(state, {:pvp_reward, match_id, cid, reward}, _now) do
    with %{instance: key} = match when key != nil <- state.core.matches[match_id],
         %{} = m <- match.members[cid] do
      # (and, now and then, housing decor of the retail reward bags)
      actions =
        BezgelorWorld.Pvp.Rewards.actions(reward, m.level) ++ BezgelorWorld.Loot.DecorFinds.match()

      Logger.info("[Matching] #{m.name} #{reward.result} match #{match.id}: #{inspect(actions)}")
      BezgelorWorld.Zone.Instance.grant_reward(key, cid, actions)

      Bezgelor.Events.emit(:pvp_reward, %{
        character_id: cid,
        match_id: match.id,
        map_id: match.map_id,
        result: reward.result,
        prestige: reward.prestige
      })
    end

    state
  end

  defp effect(state, {:reward, match_id, cids}, _now) do
    with %{instance: key} = match when key != nil <- state.core.matches[match_id] do
      for cid <- cids, m = match.members[cid] do
        actions = Rewards.random_bonus(match, Map.get(m, :random?, false), m.level)

        if actions != [] do
          Logger.info("[Matching] reward for #{m.name} (match #{match.id}): #{inspect(actions)}")
          BezgelorWorld.Zone.Instance.grant_reward(key, cid, actions)
        end

        rotation(key, cid, Rewards.rotation_content(match, Map.get(m, :random?, false)), m.level)
      end
    end

    state
  end

  # The core's events go onto the game event stream (F12, Bezgelor.Events.Taxonomy:
  # `matching.*`), which fires the same [:bezgelor, :matching, ...] telemetry.
  defp effect(state, {:telemetry, [:bezgelor, :matching, name], measurements, metadata}, _now) do
    {characters, attrs} = Map.pop(metadata, :characters, [])

    attrs =
      attrs
      |> Map.merge(Map.drop(measurements, [:count]))
      |> Map.put(:participant_character_ids, characters)
      |> then(&if(match?([_], characters), do: Map.put(&1, :character_id, hd(characters)), else: &1))

    Bezgelor.Events.emit(:"matching_#{name}", attrs)
    state
  end

  # A battleground's events: `pvp.*` on the stream.
  defp effect(state, {:telemetry, [:bezgelor, :pvp, name], measurements, metadata}, _now) do
    {characters, attrs} = Map.pop(metadata, :characters, [])
    attrs = attrs |> Map.merge(Map.drop(measurements, [:count])) |> Map.put(:participant_character_ids, characters)
    attrs = if match?([_], characters), do: Map.put(attrs, :character_id, hd(characters)), else: attrs
    Bezgelor.Events.emit(:"pvp_#{name}", attrs)
    state
  end

  defp effect(state, {:log, level, message}, _now) do
    Logger.log(level, "[Matching] #{message}")
    state
  end

  defp effect(state, other, _now) do
    Logger.warning("[Matching] unknown effect #{inspect(other, limit: 5)}")
    state
  end

  # The bonus of the reward rotation (`BezgelorWorld.Rewards.Rotations`) for content the group finder ends itself.
  defp rotation(_key, _cid, nil, _level), do: :ok
  defp rotation(key, cid, content, level), do: BezgelorWorld.Zone.Instance.grant_rotation(key, cid, content, level)

  # The proposal was accepted: one group, one fresh instance bound to it.
  defp form_match(state, match_id, now) do
    match = state.core.matches[match_id]
    cids = [match.leader | Map.keys(match.members) -- [match.leader]] |> Enum.filter(&Map.has_key?(match.members, &1))

    # A battleground has two teams and no group: its instance belongs to the match.
    with {:ok, group_id} <- match_group(match, cids),
         {:ok, instance} <- make_instance(match, group_id) do
      run_at(state, now, &Match.ready(&1, match_id, group_id, instance.key, &2))
    else
      error ->
        Logger.error("[Matching] match #{match_id}: could not make its group or instance: #{inspect(error, limit: 5)}")
        run_at(state, now, &Match.form_failed(&1, match_id, error, &2))
    end
  catch
    :exit, reason ->
      Logger.error("[Matching] match #{match_id}: #{inspect(reason, limit: 5)}")
      run_at(state, now, &Match.form_failed(&1, match_id, reason, &2))
  end

  defp match_group(%{match_type: mt} = match, cids) do
    if Rules.pvp?(mt), do: {:ok, nil}, else: Group.Manager.form_group(cids, match.leader, group_roles(match))
  end

  # The roles the group frame shows: the ones the finder assigned where the match
  # type has a tank/healer/DPS composition (dungeons, adventures). Elsewhere a
  # member's role is only the first it queued as, so the group gets none.
  defp group_roles(match) do
    if Rules.composition_enforced?(match.match_type),
      do: Map.new(match.members, fn {cid, m} -> {cid, Map.get(m, :role, 0)} end),
      else: %{}
  end

  defp make_instance(match, group_id) do
    pvp? = Rules.pvp?(match.match_type)

    kind = Instances.Rules.kind(match.world_id)

    req = %{
      character_id: match.leader,
      group_id: group_id,
      world_id: match.world_id,
      kind: kind,
      difficulty: match.difficulty,
      prime_level: match.prime_level,
      # Normal dungeons, adventures and expeditions from the Group Finder are rallied (retail).
      rally:
        LevelScaling.group_finder_rally?(kind, match.difficulty) or
          LevelScaling.expedition_rally?(kind, match.difficulty, match.world_id),
      max_players: if(pvp?, do: 2 * match.team_size, else: max(Instances.Rules.max_players(match.world_id), match.team_size)),
      owner: if(pvp?, do: {:match, match.id}),
      lockout: Instances.Rules.lockout_period(match.world_id),
      bypass_limit: true,
      fresh: true,
      saved: nil
    }

    case Instances.Manager.call({:resolve, req}) do
      {:ok, instance} -> {:ok, instance}
      {:error, reason} -> {:error, {:instance, reason}}
    end
  end

  # -- connections --------------------------------------------------------------------------

  defp track(state, _cid, nil), do: state

  defp track(state, cid, pid) when is_pid(pid) do
    case state.conns[cid] do
      {^pid, _ref} ->
        state

      previous ->
        if previous, do: Process.demonitor(elem(previous, 1), [:flush])
        %{state | conns: Map.put(state.conns, cid, {pid, Process.monitor(pid)})}
    end
  end

  defp untrack_if_idle(state, cid) do
    if tracked?(state.core, cid) do
      state
    else
      case Map.pop(state.conns, cid) do
        {{_pid, ref}, conns} ->
          Process.demonitor(ref, [:flush])
          %{state | conns: conns}

        {nil, _} ->
          state
      end
    end
  end

  defp conn_pid(state, cid) do
    case state.conns[cid] do
      {pid, _} -> pid
      nil -> session_pid(cid)
    end
  end

  defp session_pid(cid) do
    case BezgelorWorld.WorldManager.get_session_by_character(cid) do
      %{connection_pid: pid} when is_pid(pid) -> pid
      _ -> nil
    end
  end

  defp send_to(state, cid, %module{} = packet) do
    case conn_pid(state, cid) do
      pid when is_pid(pid) ->
        {:ok, writer} = module.write(packet, PacketWriter.new())
        Connection.send_packet(pid, module.opcode(), PacketWriter.to_binary(writer))

      _ ->
        Logger.debug("[Matching] no connection for character #{cid}; dropped #{inspect(module)}")
    end
  end

  defp run_in(state, cid, label, fun) do
    case conn_pid(state, cid) do
      pid when is_pid(pid) ->
        ref = make_ref()
        send(pid, {:run, self(), ref, fun})
        %{state | pending: Map.put(state.pending, ref, label)}

      _ ->
        state
    end
  end

  defp player_facts(cid) do
    with %{connection_pid: pid} = session <- BezgelorWorld.WorldManager.get_session_by_character(cid) do
      character = Map.get(session, :character) || %{}

      %{
        cid: cid,
        name: session[:character_name] || Map.get(character, :name) || "Character #{cid}",
        level: Map.get(character, :level) || 1,
        class: Map.get(character, :class) || 0,
        faction: Map.get(character, :faction_id) || 0,
        conn: pid
      }
    else
      _ -> nil
    end
  end

  # -- the portal's view ----------------------------------------------------------------------

  defp snapshot(state) do
    core = state.core
    now = now()

    entries =
      core.entries
      |> Map.values()
      |> Enum.sort_by(&{&1.queued_at, &1.id})
      |> Enum.map(fn e ->
        Map.merge(e, %{
          waited_ms: max(now - e.queued_at, 0),
          roles: Enum.map(e.members, &{&1.name, &1.roles})
        })
      end)

    %{
      stats: Core.stats(core),
      entries: entries,
      role_checks:
        for rc <- Map.values(core.role_checks) do
          %{id: rc.id, match_type: rc.req.match_type, expires_in_ms: max(rc.expires_at - now, 0), answers: rc.answers, names: Map.new(rc.players, fn {c, p} -> {c, p.name} end)}
        end,
      proposals:
        for p <- Map.values(core.proposals) do
          %{id: p.id, kind: p.kind, match_type: p.match_type, map_id: p.map_id, how: p.how, expires_in_ms: max(p.expires_at - now, 0), responses: p.responses, names: proposal_names(core, p)}
        end,
      matches:
        for m <- core.matches |> Map.values() |> Enum.sort_by(& &1.id) do
          Map.merge(Map.drop(m, [:kick, :disband]), %{
            age_ms: now - m.created_at,
            closes_in_ms: m.close_at && max(m.close_at - now, 0),
            vote: (m.kick && :kick) || (m.disband && :disband)
          })
        end,
      average_waits: Map.new(Rules.match_types(), &{&1, Core.average_wait(core, &1)}),
      penalties: core.penalties
    }
  end

  defp proposal_names(core, p) do
    for id <- p.entry_ids, e = core.entries[id], m <- e.members, into: %{}, do: {m.cid, m.name}
  end

  defp now, do: System.monotonic_time(:millisecond)
end
