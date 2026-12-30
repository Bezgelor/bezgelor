defmodule BezgelorWorld.Matching.Match do
  @moduledoc """
  Matches: the teams the group finder has made and sent into an instance,
  as pure transitions on `BezgelorWorld.Matching.Core`'s state.

  A match goes `:forming` (the proposal was accepted; the Manager makes the
  group and the instance) -> `:in_progress` (everyone is told MatchJoined and
  teleported) -> `:finished` (the map's script reported the public event done;
  the instance stays open for `Rules.close_after_finish_ms/0`, NexusForever
  GameFormula 656) -> gone (every member out of it with MatchLeft, the instance
  reset). It also ends when its last member leaves, or when nobody has been
  in it for a long time.

  From NexusForever `Match`, `MatchTeam`, `MatchTeamMember`: MatchJoined when
  the team is formed, MatchEntered / MatchExited as members enter and leave
  the instance's map, MatchLeft when they leave the match, the return
  position (here the instance's return location), leaving the match when
  leaving the group. NexusForever's PvE matches have no votes, replacements or
  rewards; those are **designed** here (`Matching.Rules`).

  ## Replacements (backfill)

  A member who sees the match short-handed asks the finder for replacements
  (ClientMatchingMatchInitiateLookingForReplacements, the roles wanted). The
  group is told (ServerMatchingGroupIsQueued); the sweep then offers the
  vacancy to waiting solo requests for the map that fit (ServerMatchingMatchInProgressReady);
  a candidate who accepts joins the group and is sent in. It stops when asked
  (ClientMatchingStopLookingForReplacements) or when the team is full.

  ## Votes

  *Kick* (ClientMatchingMatchInitiateVoteToKick / CastVoteKick): any member
  of a match with at least `Rules.kick_min_members/0` members may start a vote
  against another; more than half of the other members must say yes within
  `Rules.vote_ms/0`. The kicked member is sent out of the match and the group
  and can't queue for `Rules.kick_penalty_ms/0`. *Disband*
  (InitiateVoteToSurrender / CastVoteSurrender; the client's PvP surrender
  messages double as the PvE disband): more than half of the members must say
  yes and the run ends. PvP surrender waits for the PvP matches.
  """

  alias BezgelorWorld.Matching.{Core, Data, Messages, Pvp, Result, Roles, Rules}

  @idle_close_ms 660_000

  # -- creation ---------------------------------------------------------------------------

  @doc """
  A match from an accepted proposal `p` and its `entries` (not yet stored:
  see `put/2`). Roles are assigned where the match type enforces them.
  """
  def new(state, p, entries, now) do
    map = state.opts.map.(p.map_id)
    members = Enum.flat_map(entries, fn e -> Enum.map(e.members, &Map.put(&1, :random?, e.random?)) end)

    assigned =
      case Rules.composition_enforced?(map.match_type) &&
             Roles.enforce(for m <- members, do: {m.cid, m.roles}) do
        {:ok, a} -> a
        _ -> %{}
      end

    first = hd(entries)

    # A PvP match puts each member on a team: the one given (a GM match), the one the
    # proposal recorded (an arena's teams are built by the matcher), else by faction
    # (Dominion Red, Exile Blue; Pvp.Rules).
    sides = Map.get(p, :sides, %{})

    members =
      if Rules.pvp?(map.match_type),
        do: Enum.map(members, fn m -> Map.put(m, :team, Map.get(m, :team) || Map.get(sides, m.cid) || Pvp.team_of_faction(m.faction)) end),
        else: members

    %{
      id: state.seq + 1,
      map_id: map.id,
      map_name: map.name,
      match_type: map.match_type,
      world_id: map.world_id,
      team_size: map.team_size,
      difficulty: Data.difficulty(map),
      prime_level: Enum.max(Enum.map(entries, &(&1.prime_level || 0))),
      status: :forming,
      members:
        Map.new(members, fn m ->
          {m.cid,
           Map.merge(m, %{
             role: Map.get(assigned, m.cid, first_role(m.roles)),
             in_instance: false,
             tele_attempts: 0,
             tele_next_at: nil,
             tele_deadline: nil,
             joined_at: now
           })}
        end),
      leader: first.leader,
      group_id: nil,
      instance: nil,
      created_at: now,
      started_at: nil,
      finished_at: nil,
      close_at: nil,
      result: nil,
      looking: nil,
      kick: nil,
      disband: nil,
      kick_cooldowns: %{},
      kick_global_until: nil,
      disband_cooldowns: %{},
      empty_since: nil,
      # The PvP half (Matching.Pvp), made when the instance is.
      pvp: nil,
      # A GM match's overrides (`prep_ms`, `match_ms`, `wave_ms`, `no_forfeit`, `warplot`) for the PvP half.
      pvp_opts: Map.get(p, :opts, %{}),
      # The guild ids of a warplot match's two warparties, by team.
      warparties: Map.get(p, :warparties) || Map.get(Map.get(p, :opts, %{}), :warparties)
    }
  end

  defp first_role(0), do: 0
  defp first_role(mask), do: Enum.find([1, 2, 4], 0, fn bit -> Bitwise.band(mask, bit) != 0 end)

  @doc "Store a new match: its members are now 'in game'."
  def put(state, match) do
    %{
      state
      | seq: max(state.seq, match.id),
        matches: Map.put(state.matches, match.id, match),
        char_match: Enum.reduce(Map.keys(match.members), state.char_match, &Map.put(&2, &1, match.id))
    }
  end

  defp update(state, match), do: %{state | matches: Map.put(state.matches, match.id, match)}

  defp by_instance(state, key),
    do: state.matches |> Map.values() |> Enum.find(&(&1.instance == key and &1.status in [:in_progress, :finished]))

  @doc "The match whose instance is `key` (a zone key), or nil."
  def of_instance(state, key), do: by_instance(state, key)

  @doc "The members still in the match (not left)."
  def members(match), do: Map.values(match.members)

  @doc "Free places in a match."
  def vacancies(match), do: max(match.team_size - map_size(match.members), 0)

  # -- forming ----------------------------------------------------------------------------

  @doc """
  The Manager made the group and the instance: the match is on. Every member
  is told MatchJoined and sent in (NexusForever `MatchTeam.MatchJoin`: join
  message, then teleport).
  """
  def ready(state, match_id, group_id, instance_key, now) do
    case state.matches[match_id] do
      nil ->
        {state, []}

      match ->
        match = %{match | status: :in_progress, group_id: group_id, instance: instance_key, started_at: now, empty_since: now}

        match = %{
          match
          | members:
              Map.new(match.members, fn {cid, m} ->
                {cid, %{m | tele_next_at: now + Rules.teleport_retry_ms(), tele_deadline: now + Rules.teleport_give_up_ms(), tele_attempts: 1}}
              end)
        }

        # A PvP match: the zone is told the teams before anyone is sent in.
        {match, setup} =
          if Rules.pvp?(match.match_type) do
            match = %{match | pvp: Pvp.init(match, state.opts.map.(match.map_id), now)}
            {match, [{:zone_pvp, instance_key, {:setup, Pvp.setup(match)}}]}
          else
            {match, []}
          end

        state = update(state, match)

        effects =
          setup ++
            Enum.flat_map(Map.keys(match.members), fn cid ->
              [
                {:send, cid, Messages.joined(match.map_id)},
                {:send, cid, Messages.queue_status(:match_joined, Core.queued_types(state, cid), match.match_type)},
                {:teleport_in, cid, match.id}
              ]
            end) ++
            [
              {:log, :info, "match #{match.id} (#{match.map_name}) started with #{map_size(match.members)} players in group #{group_id}, instance #{inspect(instance_key)}"},
              {:telemetry, [:bezgelor, :matching, :match_started], %{count: map_size(match.members)},
               %{match_type: match.match_type, map_id: match.map_id, world_id: match.world_id, match_id: match.id, characters: Map.keys(match.members)}}
            ]

        {state, effects}
    end
  end

  @doc "The group or instance couldn't be made: the proposal's players are told and the match is dropped."
  def form_failed(state, match_id, reason, _now) do
    case state.matches[match_id] do
      nil ->
        {state, []}

      match ->
        state = drop(state, match)

        effects =
          Enum.flat_map(Map.keys(match.members), fn cid ->
            [
              {:send, cid, Messages.result(Result.code(:unable_to_queue), 0)},
              {:send, cid, Messages.queue_status(:not_in_queue, Core.queued_types(state, cid))}
            ]
          end) ++ [{:log, :warning, "match #{match.id} could not be formed: #{inspect(reason)}"}]

        {state, effects}
    end
  end

  defp drop(state, match) do
    %{
      state
      | matches: Map.delete(state.matches, match.id),
        char_match: Enum.reduce(Map.keys(match.members), state.char_match, fn cid, acc ->
          if acc[cid] == match.id, do: Map.delete(acc, cid), else: acc
        end)
    }
  end

  # -- members entering and leaving ---------------------------------------------------------

  @doc """
  A member is now in the instance `key` (the zone reported it). Sends
  MatchEntered (NexusForever `ContentMapInstance.AddEntity` -> `MatchEnter`).
  """
  def member_entered(state, cid, key, now) do
    with %{} = match <- Core.match_of(state, cid),
         true <- match.instance == key,
         %{in_instance: false} = m <- match.members[cid] do
      m = %{m | in_instance: true, tele_next_at: nil, tele_deadline: nil}
      match = %{match | members: Map.put(match.members, cid, m), empty_since: nil}
      state = update(state, match)

      entered = [
        {:send, cid, Messages.entered(match.map_id)},
        {:log, :info, "#{m.name} entered match #{match.id}"},
        {:telemetry, [:bezgelor, :matching, :member_entered], %{count: 1}, %{match_type: match.match_type, map_id: match.map_id, match_id: match.id, characters: [cid]}}
      ]

      if match.pvp != nil do
        {state, pvp} = Pvp.entered(state, match, cid, now)
        {state, entered ++ pvp}
      else
        {state, entered}
      end
    else
      _ -> {state, []}
    end
  end

  @doc """
  A member left the instance (teleport out, exit portal, logout, disconnect).
  Leaving by teleport sends MatchExited and, for match types that don't allow
  coming back or once the match is finished, leaves the match (NexusForever
  `Match.MatchExit`). A logout or crash keeps the place for a relog.
  """
  def member_exited(state, cid, key, reason, now) do
    with %{} = match <- Core.match_of(state, cid),
         true <- match.instance == key,
         %{in_instance: true} = m <- match.members[cid] do
      m = %{m | in_instance: false}
      match = %{match | members: Map.put(match.members, cid, m)}
      match = if Enum.any?(match.members, fn {_c, mm} -> mm.in_instance end), do: match, else: %{match | empty_since: now}
      state = update(state, match)

      if reason in [:logout, :disconnect] do
        {state, [{:log, :info, "#{m.name} left match #{match.id}'s instance (#{reason}); the place is kept"}]}
      else
        exited = [{:send, cid, Messages.exited()}, {:log, :info, "#{m.name} exited match #{match.id} (#{reason})"}]

        if match.status == :finished or not Rules.can_reenter?(match.match_type) do
          {state, more} = leave_member(state, match, cid, :exited, now, teleport: false)
          {state, exited ++ more}
        else
          {state, exited}
        end
      end
    else
      _ -> {state, []}
    end
  end

  @doc "A member went offline: it is not in the instance any more but keeps its place (see `member_exited/5`)."
  def member_left_world(state, cid, now) do
    case Core.match_of(state, cid) do
      nil ->
        {state, []}

      match ->
        {state, cancelled} = cancel_votes_of(state, match, cid)
        match = state.matches[match.id] || match

        case match.members[cid] do
          %{in_instance: true} = m ->
            m = %{m | in_instance: false}
            match = %{match | members: Map.put(match.members, cid, m)}
            match = if Enum.any?(match.members, fn {_c, mm} -> mm.in_instance end), do: match, else: %{match | empty_since: now}
            {update(state, match), cancelled}

          _ ->
            {state, cancelled}
        end
    end
  end

  @doc "A member came online again: it learns about its match."
  def member_online(state, cid, _now) do
    case Core.match_of(state, cid) do
      %{status: status} = match when status in [:in_progress, :finished] ->
        {state, [{:send, cid, Messages.joined(match.map_id)}]}

      _ ->
        {state, []}
    end
  end

  @doc "ClientMatchingMatchLeave: leave the match (out of the instance, MatchLeft)."
  def leave(state, cid, now) do
    case Core.match_of(state, cid) do
      nil -> {state, [{:send, cid, Messages.result(Result.code(:not_queued), 0)}]}
      match -> leave_member(state, match, cid, :left, now, [])
    end
  end

  @doc """
  Take a member out of a match: MatchLeft, out of the instance (unless
  `teleport: false`), out of the group when `group: true` (kicks). A match
  with nobody left closes.
  """
  def leave_member(state, match, cid, reason, now, opts) do
    case match.members[cid] do
      nil ->
        {state, []}

      m ->
        {state, cancelled} = cancel_votes_of(state, match, cid)
        match = state.matches[match.id] || match
        before = match

        match = %{match | members: Map.delete(match.members, cid)}
        state = update(state, match)
        state = %{state | char_match: Map.delete(state.char_match, cid)}

        exit =
          if m.in_instance and Keyword.get(opts, :teleport, true),
            do: [{:exit_player, cid, match.id, reason}],
            else: []

        group =
          if Keyword.get(opts, :group, false) and match.group_id, do: [{:group_leave, match.group_id, cid}], else: []

        effects =
          cancelled ++
            exit ++
            group ++
            [
              {:send, cid, Messages.left(match.match_type)},
              {:send, cid, Messages.queue_status(:not_in_queue, Core.queued_types(state, cid))},
              {:log, :info, "#{m.name} left match #{match.id} (#{reason})"},
              {:telemetry, [:bezgelor, :matching, :member_left], %{count: 1}, %{match_type: match.match_type, reason: reason, match_id: match.id, characters: [cid]}}
            ]

        if map_size(match.members) == 0 do
          {state, close} = close(state, match, :empty, now)
          {state, effects ++ close}
        else
          {state, vac} = after_vacancy(state, match)
          # A battleground: deserters, and a side with nobody left forfeits.
          {state, pvp} = if before.pvp != nil, do: Pvp.left(state, before, cid, reason, now), else: {state, []}
          {state, effects ++ vac ++ pvp}
        end
    end
  end

  # A member went: a vote it was part of ends; a match looking for replacements keeps looking.
  defp after_vacancy(state, _match), do: {state, []}

  @doc """
  Members who are no longer in the match's group leave the match (NexusForever
  `GroupMemberLeftHandler`: leaving the group exits the match and sends the
  player back). `group_of` gives a character's current group id.
  """
  def group_check(state, group_of, now) do
    for match <- Map.values(state.matches),
        match.group_id != nil and match.status in [:in_progress, :finished],
        {cid, _m} <- match.members,
        group_of.(cid) != match.group_id,
        reduce: {state, []} do
      {s, ef} ->
        case s.matches[match.id] do
          nil ->
            {s, ef}

          current ->
            {s, more} = leave_member(s, current, cid, :left_group, now, [])
            {s, ef ++ more}
        end
    end
  end

  @doc "ClientMatchingTransferIntoMatch: teleport (back) into the match's instance."
  def transfer_into(state, cid, now) do
    case Core.match_of(state, cid) do
      %{status: status} = match when status in [:in_progress, :finished] ->
        case match.members[cid] do
          %{in_instance: false} = m ->
            m = %{m | tele_attempts: m.tele_attempts + 1, tele_next_at: nil}
            match = %{match | members: Map.put(match.members, cid, m)}
            {update(state, match), [{:teleport_in, cid, match.id}]}

          _ ->
            {state, []}
        end

      _ ->
        _ = now
        {state, [{:send, cid, Messages.result(Result.code(:not_queued), 0)}]}
    end
  end

  @doc "The Manager couldn't teleport a member now (dead, loading): it is retried by `tick/2`."
  def teleport_failed(state, cid, match_id, reason, now) do
    with %{} = match <- state.matches[match_id],
         %{in_instance: false} = m <- match.members[cid] do
      m = %{m | tele_next_at: now + Rules.teleport_retry_ms(), tele_attempts: m.tele_attempts + 1, tele_deadline: m.tele_deadline || now + Rules.teleport_give_up_ms()}
      match = %{match | members: Map.put(match.members, cid, m)}
      {update(state, match), [{:log, :info, "#{m.name} can't enter match #{match.id} yet (#{inspect(reason)}); retrying"}]}
    else
      _ -> {state, []}
    end
  end

  # -- finishing and closing -----------------------------------------------------------------

  @doc """
  The map's script reported the match over (`result`: `:success` when the
  public event succeeded). Members get MatchFinished; the instance stays open
  for the close timer. A success earns the completion reward.
  """
  def finished(state, key, result, now) do
    case by_instance(state, key) do
      %{status: :in_progress} = match ->
        match = %{match | status: :finished, finished_at: now, close_at: now + Rules.close_after_finish_ms(), result: result}
        state = update(state, match)
        cids = Map.keys(match.members)

        effects =
          Enum.map(cids, &{:send, &1, Messages.finished()}) ++
            if(result == :success, do: [{:reward, match.id, cids}], else: []) ++
            [
              {:log, :info, "match #{match.id} (#{match.map_name}) finished: #{result}; closing in #{div(Rules.close_after_finish_ms(), 1000)} s"},
              {:telemetry, [:bezgelor, :matching, :match_finished],
               %{count: length(cids), duration_ms: now - (match.started_at || now)}, %{match_type: match.match_type, map_id: match.map_id, result: result, match_id: match.id, characters: cids}}
            ]

        {state, effects}

      _ ->
        {state, []}
    end
  end

  @doc """
  The map script of a battleground's instance names the winner (`0` Red, `1`
  Blue or `:draw`) and why (`:completed`, `:time_expired`, `:forfeit`,
  `:cancelled`). See `Matching.Pvp.finish/5`.
  """
  def pvp_finished(state, key, winner, reason, now) do
    case by_instance(state, key) do
      %{pvp: %{}} = match -> Pvp.finish(state, match, winner, reason, now)
      _ -> {state, []}
    end
  end

  @doc "The zone's final stats of a battleground (`Matching.Pvp.report/4`): pays the rewards."
  def pvp_report(state, key, stats, now) do
    case by_instance(state, key) do
      %{pvp: %{state: :finished}} = match -> Pvp.report(state, match, stats, now)
      _ -> {state, []}
    end
  end

  @doc """
  Close a match: every member leaves it (MatchLeft, out of the instance), the
  instance is reset. `reason`: `:closed` (the timer), `:empty`, `:idle`,
  `:disbanded`, `:gm`.
  """
  def close(state, match, reason, _now) do
    match = state.matches[match.id] || match

    effects =
      Enum.flat_map(match.members, fn {cid, m} ->
        (if m.in_instance, do: [{:exit_player, cid, match.id, reason}], else: []) ++
          [
            {:send, cid, Messages.left(match.match_type)},
            {:send, cid, Messages.queue_status(:not_in_queue, [])}
          ]
      end) ++
        (if match.instance, do: [{:close_instance, match.instance, reason}], else: []) ++
        [
          {:log, :info, "match #{match.id} (#{match.map_name}) closed (#{reason})"},
          {:telemetry, [:bezgelor, :matching, :match_closed], %{count: map_size(match.members)}, %{match_type: match.match_type, reason: reason, match_id: match.id, characters: Map.keys(match.members)}}
        ]

    {drop(state, match), effects}
  end

  @doc "A GM or the portal closes a match."
  def force_close(state, match_id, now) do
    case state.matches[match_id] do
      nil -> {state, []}
      match -> close(state, match, :gm, now)
    end
  end

  # -- clocks --------------------------------------------------------------------------------

  @doc "Once a second: close timers, teleport retries, vote deadlines, idle matches."
  def tick(state, now) do
    state.matches
    |> Map.values()
    |> Enum.reduce({state, []}, fn match, {s, ef} ->
      case s.matches[match.id] do
        nil ->
          {s, ef}

        match ->
          {s, more} = tick_match(s, match, now)
          {s, ef ++ more}
      end
    end)
  end

  defp tick_match(state, %{status: :forming} = match, now) do
    # A forming match the Manager never finished (it crashed in between).
    if now - match.created_at > 60_000, do: form_failed(state, match.id, :timeout, now), else: {state, []}
  end

  defp tick_match(state, match, now) do
    cond do
      match.status == :finished and match.close_at != nil and now >= match.close_at ->
        close(state, match, :closed, now)

      match.empty_since != nil and now - match.empty_since >= @idle_close_ms ->
        close(state, match, :idle, now)

      true ->
        {state, pvp} = if match.pvp != nil, do: Pvp.tick(state, match, now), else: {state, []}
        match = state.matches[match.id] || match
        {state, retries} = retry_teleports(state, match, now)
        match = state.matches[match.id] || match
        {state, votes} = tick_votes(state, match, now)
        {state, pvp ++ retries ++ votes}
    end
  end

  defp retry_teleports(state, match, now) do
    {members, effects} =
      Enum.reduce(match.members, {match.members, []}, fn
        {cid, %{in_instance: false, tele_next_at: at, tele_deadline: deadline} = m}, {ms, ef}
        when is_integer(at) and at <= now ->
          if is_integer(deadline) and now > deadline do
            {Map.put(ms, cid, %{m | tele_next_at: nil}), ef ++ [{:log, :info, "#{m.name}: giving up sending them into match #{match.id}"}]}
          else
            {Map.put(ms, cid, %{m | tele_next_at: now + Rules.teleport_retry_ms()}), ef ++ [{:teleport_in, cid, match.id}]}
          end

        _, acc ->
          acc
      end)

    {update(state, %{match | members: members}), effects}
  end

  # -- replacements --------------------------------------------------------------------------

  @doc """
  ClientMatchingMatchInitiateLookingForReplacements: the match asks for
  `roles` (a mask; 0 = any). Refused (a Result to the asker) when the match is
  not running, the asker is not in it or it is full.
  """
  def look_for_replacements(state, cid, roles, now) do
    case Core.match_of(state, cid) do
      %{status: :in_progress} = match ->
        cond do
          # No replacements in a battleground (a deserter's place stays empty).
          Rules.pvp?(match.match_type) ->
            {state, [{:send, cid, Messages.result(Result.code(:requires_full_group), 0)}]}

          vacancies(match) == 0 ->
            {state, [{:send, cid, Messages.result(Result.code(:requires_full_group), 0)}]}

          true ->
            match = %{match | looking: %{roles: roles, since: now, by: cid}}
            state = update(state, match)

            effects =
              Enum.map(Map.keys(match.members), &{:send, &1, Messages.looking_for_replacements()}) ++
                [{:log, :info, "match #{match.id} is looking for replacements (roles #{inspect(Roles.names(roles))})"}]

            {state2, more} = Core.sweep(state, now)
            {state2, effects ++ more}
        end

      _ ->
        {state, [{:send, cid, Messages.result(Result.code(:not_queued), 0)}]}
    end
  end

  @doc "ClientMatchingStopLookingForReplacements."
  def stop_looking(state, cid, _now) do
    case Core.match_of(state, cid) do
      %{looking: %{}} = match ->
        state = update(state, %{match | looking: nil})
        {state, Enum.map(Map.keys(match.members), &{:send, &1, Messages.stopped_looking()})}

      _ ->
        {state, []}
    end
  end

  @doc """
  Offer the vacancies of matches looking for replacements to waiting
  requests (called by `Core.sweep/2`). `effects` is passed through.
  """
  def fill_vacancies(state, now, effects) do
    looking =
      state.matches
      |> Map.values()
      |> Enum.filter(&(&1.status == :in_progress and &1.looking != nil and vacancies(&1) > 0 and not backfilling?(state, &1)))
      |> Enum.sort_by(& &1.looking.since)

    Enum.reduce(looking, {state, effects}, fn match, {s, ef} ->
      case find_replacement(s, match) do
        nil ->
          {s, ef}

        entry ->
          {s, more} = backfill_proposal(s, match, entry, now)
          {s, ef ++ more}
      end
    end)
  end

  defp backfilling?(state, match), do: Enum.any?(state.proposals, fn {_id, p} -> p.kind == :backfill and p.match_id == match.id end)

  defp find_replacement(state, match) do
    map = state.opts.map.(match.map_id)
    members = Map.values(match.members)
    free = vacancies(match)

    state.entries
    |> Map.values()
    |> Enum.filter(&(&1.status == :waiting and not &1.solo_match? and match.map_id in &1.map_ids and length(&1.members) <= free))
    |> Enum.sort_by(&{&1.queued_at, &1.id})
    |> Enum.find(fn e ->
      faction_ok?(map, members, e) and not ignoring?(state, members, e) and roles_fit?(match, map, members, e)
    end)
  end

  defp faction_ok?(map, members, e),
    do: not Rules.single_faction?(map.match_type) or Enum.all?(members, &(&1.faction == e.faction))

  defp ignoring?(state, members, e) do
    Enum.any?(members, fn a ->
      Enum.any?(e.members, fn b -> state.opts.ignores?.(a.cid, b.cid) or state.opts.ignores?.(b.cid, a.cid) end)
    end)
  end

  defp roles_fit?(match, map, members, e) do
    wanted = match.looking.roles

    offers_wanted? = wanted == 0 or Enum.any?(e.members, fn m -> Bitwise.band(m.roles, wanted) != 0 end)

    offers_wanted? and
      (not Rules.composition_enforced?(map.match_type) or
         Roles.feasible?(for m <- members ++ e.members, do: {m.cid, m.roles}))
  end

  defp backfill_proposal(state, match, entry, now) do
    id = state.seq + 1
    cids = Enum.map(entry.members, & &1.cid)

    p = %{
      id: id,
      kind: :backfill,
      map_id: match.map_id,
      match_type: match.match_type,
      how: :backfill,
      match_id: match.id,
      entry_ids: [entry.id],
      responses: Map.new(cids, &{&1, nil}),
      created_at: now,
      expires_at: now + Rules.proposal_ms()
    }

    state = Core.put_proposal(state, p, [entry])

    effects =
      Enum.flat_map(cids, fn cid ->
        [
          {:send, cid, Messages.match_in_progress_ready(match.match_type, length(cids), map_size(match.members))},
          {:send, cid, Messages.queue_status(:waiting_accept, Core.queued_types(state, cid), Messages.none(), match.match_type)}
        ]
      end) ++ [{:log, :info, "proposal #{id}: #{Enum.map_join(entry.members, ", ", & &1.name)} to replace members of match #{match.id}"}]

    {state, effects}
  end

  @doc "A replacement proposal was accepted: the new members join the match (called by `Core.proposal_response/4`)."
  def backfill_accepted(state, p, entries, cids, effects, now) do
    case state.matches[p.match_id] do
      %{status: :in_progress} = match ->
        new_members =
          Enum.flat_map(entries, fn e -> Enum.map(e.members, &Map.put(&1, :random?, e.random?)) end)

        existing = Map.values(match.members)

        assigned =
          case Rules.composition_enforced?(match.match_type) &&
                 Roles.enforce(for m <- existing ++ new_members, do: {m.cid, m.roles}) do
            {:ok, a} -> a
            _ -> %{}
          end

        members =
          Enum.reduce(new_members, match.members, fn m, acc ->
            Map.put(
              acc,
              m.cid,
              Map.merge(m, %{
                role: Map.get(assigned, m.cid, first_role(m.roles)),
                in_instance: false,
                tele_attempts: 1,
                tele_next_at: now + Rules.teleport_retry_ms(),
                tele_deadline: now + Rules.teleport_give_up_ms(),
                joined_at: now
              })
            )
          end)

        match = %{match | members: members}
        match = if vacancies(match) == 0, do: %{match | looking: nil}, else: match
        state = update(state, match)
        state = %{state | char_match: Enum.reduce(cids, state.char_match, &Map.put(&2, &1, match.id))}

        full = if vacancies(match) == 0, do: Enum.map(Map.keys(match.members), &{:send, &1, Messages.stopped_looking()}), else: []

        joins =
          Enum.flat_map(cids, fn cid ->
            [
              {:send, cid, Messages.joined(match.map_id)},
              {:send, cid, Messages.queue_status(:match_joined, Core.queued_types(state, cid), match.match_type)},
              {:teleport_in, cid, match.id}
            ]
          end)

        {state,
         effects ++
           [{:backfill, match.id, cids}] ++
           joins ++
           full ++
           [
             {:log, :info, "#{length(cids)} replacements joined match #{match.id}"},
             {:telemetry, [:bezgelor, :matching, :backfilled], %{count: length(cids)}, %{match_type: match.match_type, map_id: match.map_id, match_id: match.id, characters: cids}}
           ]}

      _ ->
        # The match ended while the candidate was deciding.
        {state, effects ++ Enum.map(cids, &{:send, &1, Messages.ready_cancel()})}
    end
  end

  # -- votes ---------------------------------------------------------------------------------

  @doc """
  ClientMatchingMatchInitiateVoteToKick. Refusals answer with
  ServerMatchingMatchOperationResult (a Result code and the wait left).
  """
  def initiate_kick(state, cid, target, now) do
    match = Core.match_of(state, cid)
    own_wait = match && Core.left(match.kick_cooldowns[cid], now)
    global_wait = match && Core.left(match.kick_global_until, now)

    result =
      cond do
        match == nil -> {:refuse, :not_queued, 0}
        match.status != :in_progress -> {:refuse, :vote_kick_disabled, 0}
        Rules.pvp?(match.match_type) -> {:refuse, :vote_kick_disabled, 0}
        cid == target -> {:refuse, :cannot_kick_yourself, 0}
        not Map.has_key?(match.members, target) -> {:refuse, :invalid_team_member, 0}
        map_size(match.members) < Rules.kick_min_members() -> {:refuse, :vote_kick_disabled, 0}
        match.kick != nil -> {:refuse, :kick_already_active, 0}
        not match.members[cid].in_instance -> {:refuse, :vote_kick_must_be_on_world, 0}
        own_wait > 0 -> {:refuse, :personal_kick_cooldown, own_wait}
        global_wait > 0 -> {:refuse, :global_kick_cooldown, global_wait}
        true -> {:ok, match}
      end

    case result do
      {:refuse, code, wait} ->
        {state, [{:send, cid, Messages.operation_result(Result.code(code), wait)}, {:log, :info, "kick vote refused for #{cid}: #{code}"}]}

      {:ok, match} ->
        voters = match.members |> Map.keys() |> Enum.reject(&(&1 == target))
        vote = %{initiator: cid, target: target, votes: %{cid => true}, voters: voters, deadline: now + Rules.vote_ms()}
        match = %{match | kick: vote}
        state = update(state, match)

        effects =
          Enum.map(voters, &{:send, &1, Messages.vote_kick_begin(cid, target)}) ++
            [
              {:log, :info, "match #{match.id}: #{match.members[cid].name} started a vote to kick #{match.members[target].name}"},
              {:telemetry, [:bezgelor, :matching, :vote_kick], %{count: 1}, %{match_type: match.match_type, result: :started, match_id: match.id, characters: [cid, target]}}
            ]

        resolve_kick(state, match, effects, now)
    end
  end

  @doc "ClientMatchingMatchCastVoteKick."
  def cast_kick(state, cid, target, yes?, now) do
    with %{kick: %{target: ^target} = vote} = match <- Core.match_of(state, cid),
         true <- cid in vote.voters,
         false <- Map.has_key?(vote.votes, cid) do
      match = %{match | kick: %{vote | votes: Map.put(vote.votes, cid, yes?)}}
      resolve_kick(update(state, match), match, [], now)
    else
      _ -> {state, []}
    end
  end

  # Decide when the outcome is certain or everybody has voted.
  defp resolve_kick(state, %{kick: vote} = match, effects, now) do
    voters = length(vote.voters)
    yes = Enum.count(vote.votes, fn {_c, v} -> v end)
    no = Enum.count(vote.votes, fn {_c, v} -> not v end)
    need = div(voters, 2) + 1

    cond do
      yes >= need -> kick_succeeded(state, match, effects, now)
      no > voters - need or map_size(vote.votes) >= voters -> kick_failed(state, match, effects, now)
      true -> {state, effects}
    end
  end

  defp kick_succeeded(state, %{kick: vote} = match, effects, now) do
    match = %{match | kick: nil, kick_cooldowns: Map.put(match.kick_cooldowns, vote.initiator, now + Rules.kick_personal_cooldown_ms()), kick_global_until: now + Rules.kick_global_cooldown_ms()}
    state = update(state, match)
    others = match.members |> Map.keys() |> Enum.reject(&(&1 == vote.target))
    {state, left} = leave_member(state, match, vote.target, :kicked, now, group: true)

    penalty = Rules.kick_penalty_ms()

    {state, pen} =
      if penalty > 0 do
        state = Core.put_penalty(state, vote.target, :all, now + penalty)
        {state, [{:send, vote.target, Messages.penalties(Core.penalty_times(state, vote.target, now))}]}
      else
        {state, []}
      end

    {state,
     effects ++
       Enum.map(others, &{:send, &1, Messages.vote_kick_succeeded()}) ++
       left ++
       pen ++
       [{:telemetry, [:bezgelor, :matching, :vote_kick], %{count: 1}, %{match_type: match.match_type, result: :kicked, match_id: match.id, characters: [vote.initiator, vote.target]}}]}
  end

  defp kick_failed(state, %{kick: vote} = match, effects, now) do
    match = %{match | kick: nil, kick_cooldowns: Map.put(match.kick_cooldowns, vote.initiator, now + Rules.kick_personal_cooldown_ms()), kick_global_until: now + Rules.kick_global_cooldown_ms()}

    {update(state, match),
     effects ++
       Enum.map(vote.voters, &{:send, &1, Messages.vote_kick_failed()}) ++
       [
         {:send, vote.initiator, Messages.kick_cooldown(Result.code(:personal_kick_cooldown), Rules.kick_personal_cooldown_ms())},
         {:telemetry, [:bezgelor, :matching, :vote_kick], %{count: 1}, %{match_type: match.match_type, result: :failed, match_id: match.id, characters: [vote.initiator, vote.target]}}
       ]}
  end

  @doc """
  ClientMatchingMatchInitiateVoteToSurrender: a vote to end the run (PvE) - PvP surrender is not built.
  Refusals answer as a kick vote's do: a Result code and the wait left.
  """
  def initiate_disband(state, cid, now) do
    match = Core.match_of(state, cid)
    wait = match && Core.left(match.disband_cooldowns[cid], now)

    result =
      cond do
        match == nil -> {:refuse, :not_queued, 0}
        Rules.pvp?(match.match_type) -> {:refuse, :surrender_permission_denied, 0}
        match.status != :in_progress -> {:refuse, :surrender_permission_denied, 0}
        match.disband != nil -> {:refuse, :surrender_already_active, 0}
        not match.members[cid].in_instance -> {:refuse, :surrender_must_be_on_world, 0}
        wait > 0 -> {:refuse, :personal_surrender_cooldown, wait}
        true -> {:ok, match}
      end

    case result do
      {:refuse, code, wait} ->
        {state, [{:send, cid, Messages.operation_result(Result.code(code), wait)}, {:log, :info, "disband vote refused for #{cid}: #{code}"}]}

      {:ok, match} ->
        voters = Map.keys(match.members)
        vote = %{initiator: cid, votes: %{cid => true}, voters: voters, deadline: now + Rules.vote_ms()}
        match = %{match | disband: vote}

        effects =
          Enum.map(voters, &{:send, &1, Messages.vote_surrender_begin()}) ++
            [{:log, :info, "match #{match.id}: #{match.members[cid].name} started a vote to disband"}]

        resolve_disband(update(state, match), match, effects, now)
    end
  end

  @doc "ClientMatchingMatchCastVoteSurrender."
  def cast_disband(state, cid, yes?, now) do
    with %{disband: %{} = vote} = match <- Core.match_of(state, cid),
         true <- cid in vote.voters,
         false <- Map.has_key?(vote.votes, cid) do
      match = %{match | disband: %{vote | votes: Map.put(vote.votes, cid, yes?)}}
      resolve_disband(update(state, match), match, [], now)
    else
      _ -> {state, []}
    end
  end

  defp resolve_disband(state, %{disband: vote} = match, effects, now) do
    voters = length(vote.voters)
    yes = Enum.count(vote.votes, fn {_c, v} -> v end)
    no = Enum.count(vote.votes, fn {_c, v} -> not v end)
    need = div(voters, 2) + 1

    cond do
      yes >= need ->
        close(update(state, %{match | disband: nil}), match, :disbanded, now)
        |> then(fn {s, ef} -> {s, effects ++ ef} end)

      no > voters - need or map_size(vote.votes) >= voters ->
        match = %{match | disband: nil, disband_cooldowns: Map.put(match.disband_cooldowns, vote.initiator, now + Rules.kick_personal_cooldown_ms())}
        {update(state, match), effects ++ Enum.map(vote.voters, &{:send, &1, Messages.vote_surrender_failed()})}

      true ->
        {state, effects}
    end
  end

  defp tick_votes(state, match, now) do
    {state, ef1} =
      case match.kick do
        %{deadline: d} when d <= now -> kick_failed(state, match, [], now)
        _ -> {state, []}
      end

    match = state.matches[match.id] || match

    {state, ef2} =
      case match.disband do
        %{deadline: d, voters: voters} when d <= now ->
          match = %{match | disband: nil}
          {update(state, match), Enum.map(voters, &{:send, &1, Messages.vote_surrender_failed()})}

        _ ->
          {state, []}
      end

    {state, ef1 ++ ef2}
  end

  # A voter or the target left: their vote ends (the others are told).
  defp cancel_votes_of(state, match, cid) do
    match = state.matches[match.id] || match

    case match.kick do
      %{initiator: i, target: t, voters: voters} when i == cid or t == cid ->
        {update(state, %{match | kick: nil}), Enum.map(voters, &{:send, &1, Messages.vote_kick_cancelled()})}

      _ ->
        {state, []}
    end
  end
end
